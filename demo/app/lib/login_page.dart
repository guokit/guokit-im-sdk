import 'package:flutter/material.dart';
import 'package:guokit_im_ui/guokit_im_ui.dart';

import 'demo_api.dart';
import 'epoch.dart';

/// 登录页：从演示后端取账号，点选一个登录。
class LoginPage extends StatefulWidget {
  const LoginPage({super.key, required this.api, required this.onLogin});

  final DemoApi api;
  final Future<void> Function(DemoAccount account, String imBaseUrl) onLogin;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  late Future<({List<DemoAccount> accounts, String imBaseUrl, String epoch})> _future = _load();

  /// 取账号；演示数据清空重灌过就先清本机缓存，清完再给选账号。
  Future<({List<DemoAccount> accounts, String imBaseUrl, String epoch})> _load() async {
    final d = await widget.api.accounts();
    await syncEpoch(d.epoch, d.imBaseUrl);
    return d;
  }
  String? _loggingIn;

  Future<void> _tap(DemoAccount a, String imBaseUrl) async {
    setState(() => _loggingIn = a.userId);
    try {
      await widget.onLogin(a, imBaseUrl);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('登录失败：$e')));
    } finally {
      if (mounted) setState(() => _loggingIn = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: FutureBuilder(
              future: _future,
              builder: (context, snap) {
                if (snap.hasError) {
                  return Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text('连不上演示后端：${snap.error}', textAlign: TextAlign.center),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: () => setState(() => _future = _load()),
                        child: const Text('重试'),
                      ),
                    ]),
                  );
                }
                if (!snap.hasData) return const CircularProgressIndicator();
                final d = snap.data!;
                return ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.all(24),
                  children: [
                    Text('guokit IM 演示', style: t.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 8),
                    Text('选一个演示账号登录。换台设备或开个无痕窗口登录另一个账号，就能互相发消息。',
                        style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant)),
                    const SizedBox(height: 24),
                    for (final a in d.accounts)
                      ListTile(
                        contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                        leading: ImAvatar(id: a.userId, name: a.nickname, url: a.avatarUrl, size: 44),
                        title: Text(a.nickname),
                        subtitle: Text(a.userId),
                        trailing: _loggingIn == a.userId
                            ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.chevron_right),
                        onTap: _loggingIn == null ? () => _tap(a, d.imBaseUrl) : null,
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
