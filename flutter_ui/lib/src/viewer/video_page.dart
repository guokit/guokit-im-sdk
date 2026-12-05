import 'package:flutter/material.dart';
import 'package:guokit_im/guokit_im.dart';
import 'package:video_player/video_player.dart';

/// 全屏放视频：点画面暂停 / 继续，底部进度条可拖。
class ImVideoPage extends StatefulWidget {
  const ImVideoPage({super.key, required this.im, required this.message});

  final GuokitIm im;
  final ImMessage message;

  @override
  State<ImVideoPage> createState() => _ImVideoPageState();
}

class _ImVideoPageState extends State<ImVideoPage> {
  VideoPlayerController? _player;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    try {
      final url = await widget.im.videoUrl(widget.message);
      if (url == null || url.isEmpty) throw StateError('no url');
      final p = VideoPlayerController.networkUrl(Uri.parse(url));
      await p.initialize();
      if (!mounted) {
        await p.dispose();
        return;
      }
      p.addListener(() {
        if (mounted) setState(() {});
      });
      await p.play();
      setState(() => _player = p);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _player?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = _player;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white),
      body: Center(
        child: _failed
            ? const Icon(Icons.error_outline, color: Colors.white54, size: 48)
            : p == null
            ? const CircularProgressIndicator(color: Colors.white54)
            : GestureDetector(
                onTap: () => p.value.isPlaying ? p.pause() : p.play(),
                child: AspectRatio(
                  aspectRatio: p.value.aspectRatio,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      VideoPlayer(p),
                      if (!p.value.isPlaying) const Icon(Icons.play_circle_fill, color: Colors.white70, size: 64),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: VideoProgressIndicator(p, allowScrubbing: true, padding: const EdgeInsets.all(12)),
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}
