/// 按平台分开的少量能力：io 端用本地文件，Web 端没有文件路径。
library;

export 'platform_stub.dart' if (dart.library.io) 'platform_io.dart';
