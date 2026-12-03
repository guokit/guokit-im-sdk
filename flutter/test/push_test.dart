// 离线推送：设备登记与解绑、登出补发、切后台断开、通知参数解析。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:guokit_im/guokit_im.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fakes.dart';

http.Response _res(Object data, {int status = 200, Object code = 0}) =>
    http.Response(
      jsonEncode({'code': code, 'message': 'ok', 'data': data}),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

void main() {
  late GuokitIm im;
  late List<FakeRealtime> rts;
  late List<String> calls; // "方法 路径 令牌"
  late Future<http.Response?> Function(http.Request) devices;
  var user = 'A';
  var providerCalls = 0;

  setUp(() {
    user = 'A';
    rts = [];
    calls = [];
    providerCalls = 0;
    devices = (_) async => null;
    im = GuokitIm(
      ImConfig(
        baseUrl: 'https://x',
        store: MemoryImStore(),
        tokenProvider: () async {
          providerCalls++;
          return ImToken('tok-$user', DateTime.utc(2099));
        },
        realtimeFactory: (u, t) {
          final rt = FakeRealtime(t);
          rts.add(rt);
          return rt;
        },
        httpClient: MockClient((r) async {
          if (r.url.path.contains('/devices')) {
            final tok = r.headers['Authorization']!.substring(7);
            calls.add('${r.method} ${r.url.path.split('/v1').last} $tok');
            return await devices(r) ?? _res({});
          }
          return _res({'items': <Object>[], 'next_cursor': '', 'has_more': false});
        }),
      ),
    );
  });
  tearDown(() => im.dispose());

  Future<void> login(String u) async {
    user = u;
    await im.login(u);
    await pumpEventQueue();
  }

  test('ImPushPayload：Map 与 JSON 字符串都能解，不是 IM 的返回 null', () {
    final p = ImPushPayload.tryParse({
      'im': '1',
      'conversation_id': '12',
      'conv_type': 'group',
      'group_id': 'g1',
    })!;
    expect([p.conversationId, p.type, p.groupId, p.peer], [12, 'group', 'g1', null]);
    final q = ImPushPayload.tryParse(
      '{"im":"1","conversation_id":"7","conv_type":"service","peer":"@cs"}',
    )!;
    expect([q.conversationId, q.type, q.peer], [7, 'service', '@cs']);
    final r = ImPushPayload.tryParse({
      'title': '张三',
      'extras': '{"im":"1","conversation_id":"9","conv_type":"c2c","peer":"u2"}',
    })!;
    expect([r.conversationId, r.peer], [9, 'u2']);
    expect(ImPushPayload.tryParse({'conversation_id': '7'}), isNull);
    expect(ImPushPayload.tryParse({'im': '1'}), isNull);
    expect(ImPushPayload.tryParse('不是 JSON'), isNull);
  });

  test('登录前交给 SDK，连上后自动登记；登出用缓存令牌解绑、不调 provider', () async {
    expect(
      () => im.registerPushDevice(deviceId: 'd1', platform: 'web'),
      throwsArgumentError,
    );
    await im.registerPushDevice(deviceId: 'd1', platform: 'android');
    expect(calls, isEmpty, reason: '没登录只记不发');
    await login('A');
    expect(calls, ['POST /devices tok-A']);
    final before = providerCalls;
    await im.logout();
    await pumpEventQueue();
    expect(calls.last, 'DELETE /devices/d1 tok-A');
    expect(providerCalls, before);
  });

  test('A 登出的解绑还没回来时 B 登入不受影响，B 照常登记', () async {
    await im.registerPushDevice(deviceId: 'd1', platform: 'ios');
    await login('A');
    final gate = Completer<void>();
    devices = (r) async {
      if (r.method == 'DELETE') await gate.future;
      return null;
    };
    await im.logout();
    await login('B');
    expect(im.currentUserId, 'B');
    expect(im.connectionState, ImConnectionState.connected);
    expect(calls.where((c) => c.startsWith('POST')).length, 1,
        reason: 'B 的登记要等 A 的解绑回来');
    gate.complete();
    await pumpEventQueue();
    expect(calls.sublist(1), ['DELETE /devices/d1 tok-A', 'POST /devices tok-B']);
  });

  test('解绑没发出去：下次登记前先用旧令牌补发；旧令牌 401 就丢弃', () async {
    await im.registerPushDevice(deviceId: 'd1', platform: 'android');
    await login('A');
    devices = (r) async {
      if (r.method == 'DELETE') throw http.ClientException('断网');
      return null;
    };
    await im.logout();
    await pumpEventQueue();
    devices = (r) async => r.method == 'DELETE'
        ? _res({}, status: 401, code: 'IM_TOKEN_INVALID')
        : null;
    calls.clear();
    await login('A');
    expect(calls, ['DELETE /devices/d1 tok-A', 'POST /devices tok-A']);
    // 401 已丢弃：再登出、登入不会重复补发同一条
    devices = (_) async => null;
    await im.logout();
    await pumpEventQueue();
    calls.clear();
    await login('A');
    expect(calls, ['POST /devices tok-A']);
  });

  test('被踢的会话登出不解绑；unregisterPushDevice 解绑后不再自动登记', () async {
    await im.registerPushDevice(deviceId: 'd1', platform: 'android');
    await login('A');
    rts.last.emit(const ImRealtimeDisconnected(3503, 'kicked'));
    await pumpEventQueue();
    await im.logout();
    await pumpEventQueue();
    expect(calls, ['POST /devices tok-A']);

    await login('A');
    await im.unregisterPushDevice();
    expect(calls.last, 'DELETE /devices/d1 tok-A');
    calls.clear();
    await im.logout();
    await login('A');
    expect(calls, isEmpty);
  });

  test('切后台断开、回前台重连；后台时调 login 不连', () async {
    await login('A');
    final rt = rts.single;
    final connects = rt.connects;
    im.debugLifecycle(AppLifecycleState.paused);
    await pumpEventQueue();
    expect(rt.disconnects, 1);
    expect(im.connectionState, ImConnectionState.disconnected);
    await im.login('A');
    expect(rt.connects, connects, reason: '在后台不重连');
    im.debugLifecycle(AppLifecycleState.resumed);
    await pumpEventQueue();
    expect(rt.connects, connects + 1);
    expect(im.connectionState, ImConnectionState.connected);
  });
}
