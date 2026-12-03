/// Web 等没有文件系统的平台：不落盘，只靠内存里那份。
library;

Future<String?> read() async => null;

Future<void> write(String? value) async {}
