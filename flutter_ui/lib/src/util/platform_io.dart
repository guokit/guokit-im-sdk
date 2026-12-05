import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:video_player/video_player.dart';

/// 本设备发出、还没上传完的图，用本地文件占位。
Widget? localImage(String path, {BoxFit fit = BoxFit.cover}) {
  final f = File(path);
  return f.existsSync() ? Image.file(f, fit: fit) : null;
}

VideoPlayerController localVideo(String path) => VideoPlayerController.file(File(path));

const bool canRecordVoice = true;
