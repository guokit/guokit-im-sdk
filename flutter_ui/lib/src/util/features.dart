import 'package:guokit_im/guokit_im.dart';

final _cache = Expando<Future<ImFeatures>>('imFeatures');

/// 站点开关，按 SDK 实例缓存（`features()` 每次都请求 `/me`）。失败时不缓存，下次再取。
/// 换账号会 new 新的 `GuokitIm`，缓存随实例走。
Future<ImFeatures> cachedFeatures(GuokitIm im) {
  final hit = _cache[im];
  if (hit != null) return hit;
  final f = Future.sync(im.features);
  _cache[im] = f;
  f.catchError((Object _) {
    if (identical(_cache[im], f)) _cache[im] = null;
    return const ImFeatures(recallMinutes: 0, readReceipt: false);
  });
  return f;
}
