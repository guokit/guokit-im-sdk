import 'package:flutter/widgets.dart';
import 'package:video_player/video_player.dart';

/// Web：没有本地路径，返回 null 由调用方用字节占位。
Widget? localImage(String path, {BoxFit fit = BoxFit.cover}) => null;

/// Web：image_picker 给的 path 是 blob 地址。
VideoPlayerController localVideo(String path) => VideoPlayerController.networkUrl(Uri.parse(path));

/// Web 上录出来多是 Opus，服务端不收，隐藏按住说话。
const bool canRecordVoice = false;
