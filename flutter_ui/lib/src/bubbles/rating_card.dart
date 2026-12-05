import 'package:flutter/material.dart';
import 'package:guokit_im/guokit_im.dart';

import '../scope.dart';
import '../widgets/page_kit.dart';

/// 已评价的接待：以 `GuokitIm` 实例为键，存 sessionId → 评的星级（服务端回「无法评价」时为 0，不知道评了几星）。
///
/// 只记内存：换页面回来仍是已评价，App 重启后丢失，再提交时靠服务端「无法评价」置回已评价。
final _rated = Expando<Map<int, int>>('imcs_rated');

const _starLight = Color(0xFFF59E0B);
const _starDark = Color(0xFFFBBF24);

/// 客服评价邀请（`custom`，`content.data.kind == 'imcs_rating'`）的接待 id；不是评价邀请返回 null。
int? ratingSessionId(ImMessage m) {
  if (m.type != 'custom') return null;
  final d = m.content['data'];
  if (d is! Map || d['kind'] != 'imcs_rating') return null;
  final id = d['session_id'];
  return id is num ? id.toInt() : null;
}

/// 评价卡片：5 颗星 + 选填评语 + 提交；提交成功或服务端回「无法评价」后变成已评价。
class ImRatingCard extends StatefulWidget {
  const ImRatingCard({super.key, required this.message, required this.sessionId});

  final ImMessage message;
  final int sessionId;

  @override
  State<ImRatingCard> createState() => _ImRatingCardState();
}

class _ImRatingCardState extends State<ImRatingCard> {
  final _comment = TextEditingController();
  int _stars = 0;
  bool _busy = false;

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  Map<int, int> _ratedOf(GuokitIm im) => _rated[im] ??= {};

  Future<void> _submit() async {
    if (_busy || _stars == 0) return;
    final scope = GuokitImUi.of(context);
    final im = scope.im;
    final stars = _stars;
    final text = _comment.text.trim();
    setState(() => _busy = true);
    try {
      // rateCs 的参数校验是同步抛 ArgumentError，放进 try 里一并接住。
      await im.rateCs(widget.sessionId, stars, comment: text.isEmpty ? null : text);
      _ratedOf(im)[widget.sessionId] = stars;
    } on ImApiException catch (e) {
      if (e.code == 'VALIDATION') {
        // 重复评价、已过期等：服务端不再接受，同样按已评价显示。
        _ratedOf(im)[widget.sessionId] = 0;
      } else if (mounted) {
        imTip(context, imErrorText(e, scope.strings));
      }
    } on ArgumentError catch (e) {
      if (mounted) imTip(context, '${e.message}');
    } catch (e) {
      if (mounted) imTip(context, imErrorText(e, scope.strings));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = GuokitImUi.of(context);
    final s = scope.strings;
    final theme = GuokitImUi.themeOf(context);
    final cs = Theme.of(context).colorScheme;
    final star = Theme.of(context).brightness == Brightness.dark ? _starDark : _starLight;
    final done = _rated[scope.im]?[widget.sessionId];
    final shown = done ?? _stars;
    final desc = widget.message.content['desc'];
    final title = desc is String && desc.trim().isNotEmpty ? desc.trim() : s.ratingTitle;

    Widget stars = Row(
      children: [
        for (var i = 1; i <= 5; i++)
          InkWell(
            key: Key('im-rating-star-$i'),
            customBorder: const CircleBorder(),
            onTap: done != null || _busy ? null : () => setState(() => _stars = i),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(0, 4, 12, 4),
              child: Icon(
                i <= shown ? Icons.star_rounded : Icons.star_outline_rounded,
                size: 28,
                color: i <= shown ? star : theme.secondaryText,
              ),
            ),
          ),
      ],
    );

    return Material(
      key: const Key('im-rating-card'),
      color: cs.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(theme.bubbleRadius),
        side: BorderSide(color: theme.divider, width: 0.5),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: SizedBox(
          width: 240,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              if (done == null || done > 0) stars,
              if (shown > 0 && shown <= s.ratingLevels.length) ...[
                const SizedBox(height: 4),
                Text(
                  s.ratingScore.replaceAll('{n}', '$shown').replaceAll('{label}', s.ratingLevels[shown - 1]),
                  style: TextStyle(fontSize: 13, color: theme.secondaryText),
                ),
              ],
              if (done != null) ...[
                const SizedBox(height: 8),
                Text(
                  s.ratingDone,
                  key: const Key('im-rating-done'),
                  style: TextStyle(fontSize: 14, color: theme.secondaryText),
                ),
              ] else ...[
                const SizedBox(height: 12),
                Text(s.ratingComment, style: const TextStyle(fontSize: 13)),
                const SizedBox(height: 6),
                TextField(
                  key: const Key('im-rating-comment'),
                  controller: _comment,
                  maxLength: 200,
                  minLines: 2,
                  maxLines: 4,
                  enabled: !_busy,
                  style: const TextStyle(fontSize: 14),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: s.ratingCommentHint,
                    hintStyle: TextStyle(color: theme.secondaryText),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                ),
                const SizedBox(height: 4),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    key: const Key('im-rating-submit'),
                    onPressed: _stars == 0 || _busy ? null : _submit,
                    style: FilledButton.styleFrom(
                      backgroundColor: theme.accent,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    child: _busy
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : Text(s.ratingSubmit),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
