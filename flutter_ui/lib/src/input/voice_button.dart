import 'dart:async';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../scope.dart';

/// 按住说话：按下开始录，上滑超过 60 px 进入取消态，松开发送或取消；不足 1 秒提示太短，满 60 秒自动发。
///
/// AAC 编码存 `.m4a`（服务端只收 audio/mp4 与 audio/mpeg），时长截到 60 秒。只在 iOS / Android 用。
class ImVoiceButton extends StatefulWidget {
  const ImVoiceButton({super.key, required this.onRecorded});

  final Future<void> Function(String path, Duration duration) onRecorded;

  @override
  State<ImVoiceButton> createState() => _ImVoiceButtonState();
}

class _ImVoiceButtonState extends State<ImVoiceButton> {
  static const _max = Duration(seconds: 60);
  static const _cancelDistance = 60.0;

  final _recorder = AudioRecorder();
  DateTime? _since;
  Offset? _down;
  bool _cancel = false;
  bool _starting = false;
  bool _released = false;
  Timer? _tick;
  OverlayEntry? _overlay;

  @override
  void dispose() {
    _tick?.cancel();
    _overlay?.remove();
    _recorder.dispose();
    super.dispose();
  }

  void _tip(String text) => ScaffoldMessenger.maybeOf(
    context,
  )?.showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 1)));

  Future<void> _start(Offset pos) async {
    if (_starting || _since != null) return;
    _starting = true;
    _released = false;
    _down = pos;
    _cancel = false;
    final s = GuokitImUi.of(context).strings;
    try {
      if (!await _recorder.hasPermission()) {
        _tip(s.noMicPermission);
        return;
      }
      // 申请权限的弹窗期间手指可能已经松开了。
      if (_released || !mounted) return;
      final dir = await getTemporaryDirectory();
      await _recorder.start(
        const RecordConfig(encoder: AudioEncoder.aacLc, numChannels: 1, bitRate: 64000),
        path: '${dir.path}/im_voice_${DateTime.now().millisecondsSinceEpoch}.m4a',
      );
      if (!mounted) return;
      if (_released) {
        // 启动录音期间就松手了：丢弃。
        await _recorder.stop();
        return;
      }
      _since = DateTime.now();
      _showOverlay();
      _tick = Timer.periodic(const Duration(milliseconds: 200), (_) {
        final since = _since;
        if (since == null) return;
        if (DateTime.now().difference(since) >= _max) {
          _finish(send: true);
        } else {
          _overlay?.markNeedsBuild();
        }
      });
      setState(() {});
    } catch (_) {
      _tip(s.noMicPermission);
    } finally {
      _starting = false;
    }
  }

  void _move(Offset pos) {
    final down = _down;
    if (down == null || _since == null) return;
    final cancel = down.dy - pos.dy > _cancelDistance;
    if (cancel != _cancel) {
      setState(() => _cancel = cancel);
      _overlay?.markNeedsBuild();
    }
  }

  Future<void> _finish({required bool send}) async {
    _released = true;
    final since = _since;
    if (since == null) return;
    _since = null;
    _tick?.cancel();
    _overlay?.remove();
    _overlay = null;
    final s = GuokitImUi.of(context).strings;
    final path = await _recorder.stop();
    if (mounted) setState(() {});
    if (!send || _cancel || path == null) return;
    var used = DateTime.now().difference(since);
    if (used < const Duration(seconds: 1)) {
      _tip(s.tooShort);
      return;
    }
    if (used > _max) used = _max;
    await widget.onRecorded(path, used);
  }

  void _showOverlay() {
    final s = GuokitImUi.of(context).strings;
    final theme = GuokitImUi.themeOf(context);
    _overlay = OverlayEntry(
      builder: (_) {
        final since = _since;
        final secs = since == null ? 0 : DateTime.now().difference(since).inSeconds;
        return IgnorePointer(
          child: Center(
            child: Container(
              width: 168,
              padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 12),
              decoration: BoxDecoration(
                color: _cancel ? theme.danger.withValues(alpha: 0.9) : const Color(0xCC000000),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(_cancel ? Icons.undo : Icons.mic, color: Colors.white, size: 40),
                  const SizedBox(height: 8),
                  Text(
                    '$secs″',
                    style: const TextStyle(color: Colors.white, fontSize: 16, decoration: TextDecoration.none),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _cancel ? s.releaseToCancel : s.slideUpToCancel,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 13, decoration: TextDecoration.none),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    Overlay.of(context).insert(_overlay!);
  }

  @override
  Widget build(BuildContext context) {
    final s = GuokitImUi.of(context).strings;
    final scheme = Theme.of(context).colorScheme;
    final recording = _since != null;
    return Listener(
      onPointerDown: (e) => _start(e.position),
      onPointerMove: (e) => _move(e.position),
      onPointerUp: (_) => _finish(send: true),
      onPointerCancel: (_) => _finish(send: false),
      child: Container(
        key: const Key('im-hold-to-talk'),
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: recording ? scheme.surfaceContainerHighest : scheme.surface,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          recording ? s.releaseToSend : s.holdToTalk,
          style: TextStyle(fontWeight: FontWeight.w600, color: scheme.onSurface),
        ),
      ),
    );
  }
}
