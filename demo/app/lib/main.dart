// guokit IM UI 组件演示客户端：选一个演示账号登录，体验会话列表、聊天页与输入框。
//
// 本机跑：先起演示后端（demo/server），再
//   flutter run -d chrome --dart-define=DEMO_SERVER=http://127.0.0.1:8090
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:guokit_im/guokit_im.dart';
import 'package:guokit_im_ui/guokit_im_ui.dart';

import 'demo_api.dart';
import 'epoch.dart';
import 'home_page.dart';
import 'login_page.dart';
import 'product_item.dart';

void main() => runApp(const DemoApp());

String _demoServer() {
  if (demoServerFromEnv.isNotEmpty) return demoServerFromEnv;
  if (kIsWeb) return Uri.base.origin; // 演示后端同进程托管 Web 版
  return 'http://127.0.0.1:8090';
}

/// 一次登录：SDK 实例与当前账号。
class DemoSession {
  DemoSession(this.im, this.account);
  final GuokitIm im;
  final DemoAccount account;
}

class DemoApp extends StatefulWidget {
  const DemoApp({super.key});

  @override
  State<DemoApp> createState() => _DemoAppState();
}

class _DemoAppState extends State<DemoApp> {
  final _api = DemoApi(_demoServer());
  final _messenger = GlobalKey<ScaffoldMessengerState>();
  DemoSession? _session;

  /// 主色，「我」页可切换，演示换皮。
  Color _seed = const Color(0xFF2563EB);

  Future<void> _login(DemoAccount account, String imBaseUrl) async {
    final im = GuokitIm(ImConfig(baseUrl: imBaseUrl, tokenProvider: () => _api.token(account.userId)));
    try {
      await im.login(account.userId);
    } catch (_) {
      await im.dispose();
      rethrow;
    }
    await rememberLogin(account.userId);
    setState(() => _session = DemoSession(im, account));
  }

  Future<void> _logout({String? notice}) async {
    final s = _session;
    if (s == null) return;
    setState(() => _session = null);
    if (notice != null) _messenger.currentState?.showSnackBar(SnackBar(content: Text(notice)));
    await s.im.logout();
    await s.im.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = _session;
    final app = MaterialApp(
      title: 'guokit IM 演示',
      scaffoldMessengerKey: _messenger,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: _seed), useMaterial3: true),
      home: s == null
          ? LoginPage(api: _api, onLogin: _login)
          : HomePage(
              key: ValueKey(s.account.userId),
              account: s.account,
              seed: _seed,
              onSeedChanged: (c) => setState(() => _seed = c),
              onLogout: _logout,
            ),
    );
    if (s == null) return app;
    return GuokitImUi(
      im: s.im,
      myNickname: s.account.nickname,
      myAvatarUrl: s.account.avatarUrl,
      morePanelItems: [productItem(s.im)],
      callbacks: ImUiCallbacks(onKickedOut: () => _logout(notice: '账号已在别处登录或被停用')),
      child: app,
    );
  }
}
