import 'dart:async';

import 'package:flutter/material.dart';
import 'package:guokit_im/guokit_im.dart';

import '../scope.dart';
import '../widgets/page_kit.dart';
import 'cs_leave_sheet.dart';

/// 状态圆点与排队底色。绿、橙不用主题 accent（那是宿主主色，可能本身就是橙或青），亮暗各一套。
const _greenLight = Color(0xFF16A34A);
const _greenDark = Color(0xFF4ADE80);
const _orangeLight = Color(0xFFEA580C);
const _orangeDark = Color(0xFFFB923C);

/// 客服会话顶部的接待状态条：进页面取一次，之后每来一条对方新消息（500ms 内合并）、转人工、留言后各取一次。
///
/// 服务端不推送状态；取不到（站点没装客服、网络）或没有进行中的咨询时不显示。
class ImCsStatusBar extends StatefulWidget {
  const ImCsStatusBar({super.key, required this.serviceId, required this.incoming});

  /// 客服主体标识，平台客服为空串。
  final String serviceId;

  /// 会话里新到的消息；对方发的触发刷新。
  final Stream<ImMessage> incoming;

  @override
  State<ImCsStatusBar> createState() => _ImCsStatusBarState();
}

class _ImCsStatusBarState extends State<ImCsStatusBar> {
  ImCsState? _state;
  StreamSubscription<ImMessage>? _sub;
  Timer? _pending;
  GuokitIm? _im;
  int _round = 0;
  bool _handing = false;

  bool get _platform => widget.serviceId.isEmpty;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final im = GuokitImUi.of(context).im;
    if (identical(im, _im)) return;
    _im = im;
    _sub?.cancel();
    _sub = widget.incoming.listen((m) {
      if (m.isSelf || _pending != null) return;
      _pending = Timer(const Duration(milliseconds: 500), () {
        _pending = null;
        _refresh();
      });
    });
    _refresh();
  }

  @override
  void dispose() {
    _sub?.cancel();
    _pending?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    final round = ++_round;
    try {
      final st = await _im!.csState(serviceId: _platform ? null : widget.serviceId);
      if (mounted && round == _round) setState(() => _state = st);
    } catch (_) {
      if (mounted && round == _round) setState(() => _state = null);
    }
  }

  Future<void> _handoff() async {
    if (_handing) return;
    final s = GuokitImUi.of(context).strings;
    setState(() => _handing = true);
    try {
      final st = await _im!.handoffCs();
      _round++;
      if (mounted) setState(() => _state = st);
    } catch (_) {
      if (mounted) imTip(context, s.operationFailed);
    } finally {
      if (mounted) setState(() => _handing = false);
    }
  }

  Future<void> _leave() async {
    final ok = await showImCsLeaveSheet(context);
    if (ok == true && mounted) {
      imTip(context, GuokitImUi.of(context).strings.leaveDone);
      _refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = _state;
    if (st == null || st.status == ImCsStatus.none) return const SizedBox.shrink();
    final s = GuokitImUi.of(context).strings;
    final theme = GuokitImUi.themeOf(context);
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final green = dark ? _greenDark : _greenLight;
    final orange = dark ? _orangeDark : _orangeLight;

    late final String text;
    late final Color dot;
    var bg = cs.surface;
    Widget? action;
    switch (st.status) {
      case ImCsStatus.bot:
        text = s.csBot;
        dot = green;
        if (_platform) {
          action = OutlinedButton(
            key: const Key('im-cs-handoff'),
            onPressed: _handing ? null : _handoff,
            style: OutlinedButton.styleFrom(
              foregroundColor: theme.accent,
              side: BorderSide(color: theme.accent),
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              shape: const StadiumBorder(),
            ),
            child: _handing
                ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                : Text(s.csHandoff),
          );
        }
      case ImCsStatus.queued when st.agentsOnline:
        final ahead = st.queuePosition - 1;
        text = ahead > 0 ? s.csQueued.replaceAll('{n}', '$ahead') : s.csQueuedNext;
        dot = orange;
        bg = Color.alphaBlend(orange.withValues(alpha: dark ? 0.14 : 0.08), cs.surface);
      case ImCsStatus.queued:
        dot = theme.secondaryText;
        if (st.canLeave && _platform) {
          text = s.csOffline;
          action = FilledButton(
            key: const Key('im-cs-leave'),
            onPressed: _leave,
            style: FilledButton.styleFrom(
              backgroundColor: theme.accent,
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              shape: const StadiumBorder(),
            ),
            child: Text(s.csLeave),
          );
        } else {
          text = s.csOfflineWait;
        }
      case ImCsStatus.active:
        text = s.csActive;
        dot = green;
      case ImCsStatus.none:
        return const SizedBox.shrink();
    }

    return Container(
      key: const Key('im-cs-status'),
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: bg,
        border: Border(bottom: BorderSide(color: theme.divider, width: 0.5)),
      ),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14, color: cs.onSurface),
            ),
          ),
          ?action,
        ],
      ),
    );
  }
}
