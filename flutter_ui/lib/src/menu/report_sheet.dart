import 'package:flutter/material.dart';
import 'package:guokit_im/guokit_im.dart';

import '../strings.dart';

/// 举报 [target]：选原因、可勾选同时拉黑；[messageIds] 是作证据的对方消息的服务端 id（从聊天里举报时带上）。
///
/// 返回要显示的提示：成功、已有待处理的举报，或服务端拒绝的原因；取消返回 null。
Future<String?> showReportSheet(
  BuildContext context, {
  required GuokitIm im,
  required String target,
  List<int>? messageIds,
  required ImUiStrings strings,
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _ReportSheet(im: im, target: target, messageIds: messageIds, strings: strings),
  );
}

class _ReportSheet extends StatefulWidget {
  const _ReportSheet({required this.im, required this.target, this.messageIds, required this.strings});

  final GuokitIm im;
  final String target;
  final List<int>? messageIds;
  final ImUiStrings strings;

  @override
  State<_ReportSheet> createState() => _ReportSheetState();
}

class _ReportSheetState extends State<_ReportSheet> {
  String? _reason;
  bool _block = false;
  bool _busy = false;

  Future<void> _submit() async {
    final s = widget.strings;
    setState(() => _busy = true);
    String tip;
    try {
      final ids = widget.messageIds;
      final r = await widget.im.report(
        widget.target,
        _reason!,
        messageIds: ids == null || ids.isEmpty ? null : ids,
        block: _block,
      );
      tip = r.duplicated ? s.reportDuplicated : s.reported;
    } on ImApiException catch (e) {
      tip = e.message.isEmpty ? s.operationFailed : e.message;
    } catch (_) {
      tip = s.operationFailed;
    }
    if (mounted) Navigator.of(context).pop(tip);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.strings;
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(s.report, style: Theme.of(context).textTheme.titleMedium),
          ),
          for (final r in reportReasons)
            ListTile(
              key: Key('im-report-$r'),
              dense: true,
              title: Text(s.reportReasons[r] ?? r),
              trailing: _reason == r ? Icon(Icons.check, color: Theme.of(context).colorScheme.primary) : null,
              onTap: _busy ? null : () => setState(() => _reason = r),
            ),
          CheckboxListTile(
            key: const Key('im-report-block'),
            dense: true,
            value: _block,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(s.alsoBlock),
            onChanged: _busy ? null : (v) => setState(() => _block = v ?? false),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: FilledButton(
              key: const Key('im-report-submit'),
              onPressed: _reason == null || _busy ? null : _submit,
              child: _busy
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(s.submit),
            ),
          ),
        ],
      ),
    );
  }
}
