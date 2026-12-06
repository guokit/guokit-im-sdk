import 'dart:convert';

import 'package:guokit_im/guokit_im.dart';
import 'package:http/http.dart' as http;

/// 演示后端地址：`flutter run --dart-define=DEMO_SERVER=https://demo.example.com`。
/// 不传时，Web 版用当前页面的源（演示后端同进程托管 Web 版），其余用本机。
const demoServerFromEnv = String.fromEnvironment('DEMO_SERVER');

/// 一个演示账号。
class DemoAccount {
  const DemoAccount(this.userId, this.nickname, this.avatarUrl);

  factory DemoAccount.fromJson(Map<String, dynamic> j) => DemoAccount(
    j['user_id'] as String,
    j['nickname'] as String? ?? '',
    j['avatar_url'] as String? ?? '',
  );

  final String userId;
  final String nickname;
  final String avatarUrl;
}

/// 演示后端的业务错误。
class DemoApiException implements Exception {
  const DemoApiException(this.code, this.message);
  final String code;
  final String message;

  @override
  String toString() => message;
}

/// 调演示后端：取账号列表、替账号签 IM 令牌。真实 App 里这一层是自家后端。
class DemoApi {
  DemoApi(this.baseUrl, {http.Client? client}) : _http = client ?? http.Client();

  final String baseUrl;
  final http.Client _http;

  Future<Map<String, dynamic>> _call(String method, String path, [Object? body]) async {
    final uri = Uri.parse('${baseUrl.replaceAll(RegExp(r'/+$'), '')}$path');
    final resp = method == 'GET'
        ? await _http.get(uri)
        : await _http.post(uri, headers: {'Content-Type': 'application/json'}, body: jsonEncode(body));
    final Map<String, dynamic> env;
    try {
      env = jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    } catch (_) {
      throw DemoApiException('BAD_RESPONSE', '演示后端返回异常（HTTP ${resp.statusCode}）');
    }
    final code = '${env['code']}';
    if (code != '0') throw DemoApiException(code, env['message'] as String? ?? code);
    return Map<String, dynamic>.from(env['data'] as Map? ?? const {});
  }

  /// 预置账号、客户端访问 IM 用的地址与演示数据纪元（每天清空重灌后变化；没配或老版本演示后端为空串）。
  Future<({List<DemoAccount> accounts, String imBaseUrl, String epoch})> accounts() async {
    final d = await _call('GET', '/demo/accounts');
    final items = (d['items'] as List).map((e) => DemoAccount.fromJson(Map<String, dynamic>.from(e as Map)));
    return (accounts: items.toList(), imBaseUrl: d['im_base_url'] as String, epoch: d['epoch'] as String? ?? '');
  }

  /// 给 [userId] 签令牌。账号被封禁时抛 [ImKickedOutException]，SDK 会据此登出。
  Future<ImToken> token(String userId) async {
    try {
      return ImToken.fromServer(await _call('POST', '/demo/token', {'user_id': userId}));
    } on DemoApiException catch (e) {
      if (e.code == 'IM_USER_DISABLED' || e.code == 'IM_USER_NOT_FOUND') {
        throw ImKickedOutException(e.message);
      }
      rethrow;
    }
  }
}
