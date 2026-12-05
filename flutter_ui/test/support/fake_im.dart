import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:guokit_im/guokit_im.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// 不连服务端的长连接：connect 即报已连上。
class FakeRealtime implements ImRealtime {
  final _ctrl = StreamController<ImRealtimeEvent>.broadcast();

  void emit(ImRealtimeEvent e) => _ctrl.add(e);

  @override
  Stream<ImRealtimeEvent> get events => _ctrl.stream;
  @override
  void setToken(String token) {}
  @override
  Future<void> connect() async => emit(const ImRealtimeConnected());
  @override
  Future<void> disconnect() async => emit(const ImRealtimeDisconnected(0, 'disconnect'));
  @override
  Future<void> close() async {}
}

/// 按「方法 路径」应答的假服务端；没配的 GET 返回空分页，其余返回空对象。
typedef Route = Object? Function(http.Request req);

class FakeServer {
  FakeServer(Map<String, Route> routes)
    : routes = {
        'GET /me': (_) => {'user_id': 'me', 'nickname': '我', 'avatar_url': '', 'add_policy': 0},
        ...routes,
      };

  final Map<String, Route> routes;
  final requests = <String>[];

  http.Client get client => MockClient((req) async {
    final path = req.url.path.replaceFirst('/api/im/v1', '');
    final key = '${req.method} $path';
    requests.add(req.url.query.isEmpty ? key : '$key?${req.url.query}');
    final route = routes[key];
    Object? data;
    if (route != null) {
      data = route(req);
      if (data is Future) data = await data;
      if (data is http.Response) return data;
    } else {
      data = req.method == 'GET' ? {'items': [], 'next_cursor': ''} : <String, Object>{};
    }
    return http.Response(
      jsonEncode({'code': 0, 'message': 'ok', 'data': data}),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  });
}

/// 业务错误响应（HTTP 200 + code）。
http.Response imError(String code, String message) => http.Response(
  jsonEncode({'code': code, 'message': message}),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

/// 已登录为 `me` 的 SDK 实例；测试结束时退出，免得留下计时器。
///
/// 要模拟推送就传 [realtime]，之后用它 `emit`。
Future<GuokitIm> loggedInIm(WidgetTester tester, FakeServer server, {FakeRealtime? realtime}) async {
  final im = GuokitIm(
    ImConfig(
      baseUrl: 'https://im.example.com',
      tokenProvider: () async => ImToken('t', DateTime.now().toUtc().add(const Duration(days: 1))),
      store: MemoryImStore(),
      disconnectInBackground: false,
      realtimeFactory: (_, _) => realtime ?? FakeRealtime(),
      httpClient: server.client,
    ),
  );
  await tester.runAsync(() async {
    await im.login('me');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  });
  addTearDown(() => tester.runAsync(im.dispose));
  return im;
}

Map<String, Object?> friendJson(String id, String nickname, {String remark = '', List<int> groups = const []}) => {
  'user_id': id,
  'nickname': nickname,
  'avatar_url': '',
  'remark': remark,
  'group_ids': groups,
  'mutual': true,
  'created_at': '2026-09-18 10:00:00',
};
