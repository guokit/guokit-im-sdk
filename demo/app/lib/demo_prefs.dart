/// 演示 App 自己的一小份本地记录（JSON 字符串）。iOS / Android 存在应用支持目录的小文件里；
/// Web 上 SDK 只用内存缓存，没什么要清，不落盘。
library;

import 'demo_prefs_stub.dart' if (dart.library.io) 'demo_prefs_io.dart' as impl;

/// 读记录；没有或读失败返回 null。
Future<String?> readDemoPrefs() async {
  try {
    return await impl.read();
  } catch (_) {
    return null;
  }
}

/// 写记录，null 为删除。失败忽略：下次照常判断。
Future<void> writeDemoPrefs(String? value) async {
  try {
    await impl.write(value);
  } catch (_) {}
}
