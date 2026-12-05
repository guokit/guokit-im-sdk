import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:guokit_im/guokit_im.dart';
import 'package:image_picker/image_picker.dart';

import '../util/platform.dart';
import 'chat_controller.dart';

/// 文件消息允许的扩展名（接入文档 §5.6 的对照表）。
const imFileExtensions = [
  'pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'wps', 'et', 'dps', //
  'txt', 'csv', 'md', 'log', 'zip', 'rar',
];

const _videoExts = {'mp4', 'mov', 'm4v', 'webm', '3gp', 'mkv', 'avi'};

bool _isVideo(XFile f) {
  final mime = f.mimeType;
  if (mime != null) return mime.startsWith('video/');
  final name = f.name.toLowerCase();
  final dot = name.lastIndexOf('.');
  return dot >= 0 && _videoExts.contains(name.substring(dot + 1));
}

/// 发送媒体时的错误，页面拿 [message] 提示。
class ImMediaException implements Exception {
  ImMediaException(this.message);
  final String message;
}

/// 「+」面板三项的实际动作：选、查大小、读视频元数据、发。Web 走字节，iOS / Android 走路径。
class ImMediaActions {
  ImMediaActions(this.c, {required this.tooLarge, required this.videoUnreadable});

  final ImChatController c;

  /// 「文件过大，最大 {mb} MB」模板。
  final String tooLarge;
  final String videoUnreadable;
  final _picker = ImagePicker();

  ImFeatures? get _f => c.features;

  bool get canSendVideo => (_f?.videoMaxMb ?? 0) > 0;
  bool get canSendFile => (_f?.fileMaxMb ?? 0) > 0;

  void _checkSize(int size, int maxMb) {
    if (maxMb > 0 && size > maxMb << 20) {
      throw ImMediaException(tooLarge.replaceAll('{mb}', '$maxMb'));
    }
  }

  /// 相册：图片与视频（站点没开视频时只选图），最多 9 个，逐个发。
  Future<List<ImMessage>> album() async {
    final files = canSendVideo ? await _picker.pickMultipleMedia(limit: 9) : await _picker.pickMultiImage(limit: 9);
    final out = <ImMessage>[];
    for (final f in files) {
      out.add(_isVideo(f) ? await _video(f) : await _image(f));
    }
    return out;
  }

  Future<ImMessage?> camera() async {
    final f = await _picker.pickImage(source: ImageSource.camera);
    return f == null ? null : _image(f);
  }

  Future<ImMessage> _image(XFile f) async {
    if (kIsWeb || f.path.isEmpty) {
      return c.sendImage(bytes: await f.readAsBytes(), filename: f.name);
    }
    return c.sendImage(path: f.path);
  }

  Future<ImMessage> _video(XFile f) async {
    _checkSize(await f.length(), _f?.videoMaxMb ?? 0);
    // 时长与宽高必填，用播放器读出来。封面要 App 自己截，A 期不带。
    final player = localVideo(f.path);
    final Duration duration;
    final int width, height;
    try {
      await player.initialize();
      final v = player.value;
      duration = v.duration;
      width = v.size.width.round();
      height = v.size.height.round();
    } catch (_) {
      throw ImMediaException(videoUnreadable);
    } finally {
      await player.dispose();
    }
    if (width <= 0 || height <= 0 || duration <= Duration.zero) throw ImMediaException(videoUnreadable);
    if (kIsWeb) {
      return c.sendVideo(
        bytes: await f.readAsBytes(),
        duration: duration,
        width: width,
        height: height,
        filename: f.name,
      );
    }
    return c.sendVideo(path: f.path, duration: duration, width: width, height: height);
  }

  Future<ImMessage?> file() async {
    final f = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: imFileExtensions);
    if (f == null) return null;
    _checkSize(await f.length() ?? 0, _f?.fileMaxMb ?? 0);
    final path = f.path;
    if (path == null) return c.sendFile(bytes: await f.readAsBytes(), name: f.name);
    return c.sendFile(path: path, name: f.name);
  }
}
