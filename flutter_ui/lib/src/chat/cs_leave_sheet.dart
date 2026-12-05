import 'package:flutter/material.dart';

import '../scope.dart';
import '../widgets/page_kit.dart';

/// 底部弹出「留下联系方式」表单；提交成功返回 true，取消返回 null。只有平台客服支持。
Future<bool?> showImCsLeaveSheet(BuildContext context) => showModalBottomSheet<bool>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  backgroundColor: Theme.of(context).colorScheme.surface,
  builder: (_) => carryImUi(context, const _LeaveSheet()),
);

class _LeaveSheet extends StatefulWidget {
  const _LeaveSheet();

  @override
  State<_LeaveSheet> createState() => _LeaveSheetState();
}

class _LeaveSheetState extends State<_LeaveSheet> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _email = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _email.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final scope = GuokitImUi.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // leaveCs 的参数校验是同步抛 ArgumentError，放进 try 里一并接住。
      await scope.im.leaveCs(name: _name.text, phone: _phone.text, email: _email.text);
      if (mounted) Navigator.of(context).pop(true);
    } on ArgumentError catch (e) {
      if (mounted) setState(() => _error = '${e.message}');
    } catch (e) {
      // 含限流：显示服务端原话，不自动重试。
      if (mounted) setState(() => _error = imErrorText(e, scope.strings));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _field(String label, TextEditingController ctrl, Key key, {String? hint, TextInputType? type}) {
    final theme = GuokitImUi.themeOf(context);
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontSize: 14)),
          const SizedBox(height: 6),
          TextField(
            key: key,
            controller: ctrl,
            keyboardType: type,
            decoration: InputDecoration(
              isDense: true,
              hintText: hint,
              hintStyle: TextStyle(color: theme.secondaryText),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = GuokitImUi.of(context).strings;
    final theme = GuokitImUi.themeOf(context);
    final err = _error;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              s.leaveTitle,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            Text(s.leaveTip, style: TextStyle(fontSize: 14, color: theme.secondaryText, height: 1.5)),
            _field(s.leaveName, _name, const Key('im-leave-name')),
            _field(s.leavePhone, _phone, const Key('im-leave-phone'), type: TextInputType.phone),
            _field(
              s.leaveEmail,
              _email,
              const Key('im-leave-email'),
              hint: s.leaveOptional,
              type: TextInputType.emailAddress,
            ),
            const SizedBox(height: 10),
            Text(
              err ?? s.leaveContactTip,
              key: const Key('im-leave-tip'),
              style: TextStyle(fontSize: 13, color: err != null ? theme.danger : theme.secondaryText),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: OutlinedButton(
                    onPressed: _busy ? null : () => Navigator.of(context).pop(),
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                    child: Text(s.cancel),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 4,
                  child: FilledButton(
                    key: const Key('im-leave-submit'),
                    onPressed: _busy ? null : _submit,
                    style: FilledButton.styleFrom(
                      backgroundColor: theme.accent,
                      minimumSize: const Size.fromHeight(44),
                    ),
                    child: _busy
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : Text(s.submit),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
