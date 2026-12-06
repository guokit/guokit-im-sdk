// 演示数据每天凌晨清空重灌，演示后端在 /demo/accounts 里带回这次的纪元（epoch）。
// 清库后服务端 seq 从头开始，SDK 本地库里的消息与同步游标比它大，新消息会拉不到：
// 纪元变了就把本机登录过的演示账号的本地库删掉。
import 'dart:convert';

import 'package:guokit_im/guokit_im.dart';

import 'demo_prefs.dart';

Future<({String epoch, List<String> users})> _load() async {
  try {
    final m = jsonDecode(await readDemoPrefs() ?? '{}');
    if (m is! Map) return (epoch: '', users: <String>[]);
    return (
      epoch: m['epoch'] is String ? m['epoch'] as String : '',
      users: [
        for (final u in (m['users'] as List?) ?? const [])
          if (u is String) u,
      ],
    );
  } catch (_) {
    return (epoch: '', users: <String>[]);
  }
}

Future<void> _save(String epoch, List<String> users) => writeDemoPrefs(jsonEncode({'epoch': epoch, 'users': users}));

/// 登录成功后调：记下这个账号在本机有本地库。
Future<void> rememberLogin(String userId) async {
  final p = await _load();
  if (!p.users.contains(userId)) await _save(p.epoch, [...p.users, userId]);
}

/// 删掉 [userId] 的本地库，不取令牌、不连接。
Future<void> _clearCache(String imBaseUrl, String userId) async {
  // 令牌函数直接失败：login 只打开本地库（取令牌失败不抛），再 logout(clearCache: true) 删库
  final im = GuokitIm(ImConfig(baseUrl: imBaseUrl, tokenProvider: () async => throw StateError('只清本地缓存，不连接')));
  try {
    await im.login(userId);
    await im.logout(clearCache: true);
  } catch (_) {
    // 开库失败等：清不掉就算了，不挡选账号
  } finally {
    await im.dispose();
  }
}

/// 拿到 accounts 后调：纪元变了（且上次有记录）就清掉本机登录过的账号的本地库，再记下新纪元。
/// 演示后端没配纪元（空串）时什么也不做，也不覆盖上次的记录。
Future<void> syncEpoch(String epoch, String imBaseUrl) async {
  if (epoch.isEmpty) return;
  final p = await _load();
  var users = p.users;
  if (p.epoch.isNotEmpty && p.epoch != epoch) {
    for (final u in users) {
      await _clearCache(imBaseUrl, u);
    }
    users = const [];
  }
  await _save(epoch, users);
}
