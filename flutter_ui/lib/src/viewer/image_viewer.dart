import 'package:flutter/material.dart';
import 'package:guokit_im/guokit_im.dart';

/// 图片预览：黑底全屏，双指缩放、双击放大，左右滑看同会话已加载的图，单击或下滑关闭。
class ImImageViewer extends StatefulWidget {
  const ImImageViewer({super.key, required this.im, required this.images, required this.initial});

  final GuokitIm im;
  final List<ImMessage> images;
  final int initial;

  @override
  State<ImImageViewer> createState() => _ImImageViewerState();
}

class _ImImageViewerState extends State<ImImageViewer> {
  late final _pages = PageController(initialPage: widget.initial);
  late int _index = widget.initial;
  double _drag = 0;
  bool _zoomed = false;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fade = (1 - _drag.abs() / 400).clamp(0.3, 1.0);
    return Scaffold(
      backgroundColor: Colors.black.withValues(alpha: fade),
      body: GestureDetector(
        onTap: () => Navigator.pop(context),
        onVerticalDragUpdate: _zoomed ? null : (d) => setState(() => _drag += d.delta.dy),
        onVerticalDragEnd: _zoomed
            ? null
            : (_) {
                if (_drag > 100) {
                  Navigator.pop(context);
                } else {
                  setState(() => _drag = 0);
                }
              },
        child: Stack(
          children: [
            Transform.translate(
              offset: Offset(0, _drag),
              child: PageView.builder(
                controller: _pages,
                physics: _zoomed ? const NeverScrollableScrollPhysics() : null,
                itemCount: widget.images.length,
                onPageChanged: (i) => setState(() => _index = i),
                itemBuilder: (context, i) => _ZoomableImage(
                  key: ValueKey(widget.images[i].clientMsgId),
                  im: widget.im,
                  message: widget.images[i],
                  onZoomChanged: (z) {
                    if (z != _zoomed) setState(() => _zoomed = z);
                  },
                ),
              ),
            ),
            if (widget.images.length > 1)
              Positioned(
                left: 0,
                right: 0,
                bottom: 32 + MediaQuery.paddingOf(context).bottom,
                child: Text(
                  '${_index + 1} / ${widget.images.length}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70, fontSize: 14),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ZoomableImage extends StatefulWidget {
  const _ZoomableImage({super.key, required this.im, required this.message, required this.onZoomChanged});

  final GuokitIm im;
  final ImMessage message;
  final ValueChanged<bool> onZoomChanged;

  @override
  State<_ZoomableImage> createState() => _ZoomableImageState();
}

class _ZoomableImageState extends State<_ZoomableImage> {
  final _t = TransformationController();
  late final Future<String?> _url = Future.sync(
    () => widget.im.imageUrl(widget.message),
  ).catchError((Object _) => null);
  TapDownDetails? _tap;

  @override
  void initState() {
    super.initState();
    _t.addListener(() => widget.onZoomChanged(_t.value.getMaxScaleOnAxis() > 1.01));
  }

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  void _doubleTap() {
    if (_t.value.getMaxScaleOnAxis() > 1.01) {
      _t.value = Matrix4.identity();
      return;
    }
    final p = _tap?.localPosition ?? Offset.zero;
    _t.value = Matrix4.identity()
      ..translateByDouble(-p.dx * 1.5, -p.dy * 1.5, 0, 1)
      ..scaleByDouble(2.5, 2.5, 1, 1);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onDoubleTapDown: (d) => _tap = d,
      onDoubleTap: _doubleTap,
      child: InteractiveViewer(
        transformationController: _t,
        maxScale: 5,
        child: Center(
          child: FutureBuilder<String?>(
            future: _url,
            builder: (context, snap) {
              final url = snap.data;
              if (snap.connectionState != ConnectionState.done) {
                return const CircularProgressIndicator(color: Colors.white54);
              }
              if (url == null || url.isEmpty) {
                return const Icon(Icons.broken_image_outlined, color: Colors.white54, size: 48);
              }
              return Image.network(
                url,
                webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined, color: Colors.white54, size: 48),
              );
            },
          ),
        ),
      ),
    );
  }
}
