import '../strings.dart';

String _two(int n) => n.toString().padLeft(2, '0');

/// 会话列表的时间：今天「时:分」，昨天「昨天」，7 天内「星期几」，更早「月/日」，跨年「年/月/日」。
/// [time] 与 [now] 按本地时区比较（SDK 给的是 UTC）。
String formatConversationTime(DateTime time, DateTime now, ImUiStrings s) {
  final t = time.toLocal();
  final n = now.toLocal();
  final today = DateTime(n.year, n.month, n.day);
  final day = DateTime(t.year, t.month, t.day);
  final diff = today.difference(day).inDays;
  if (diff <= 0) return '${_two(t.hour)}:${_two(t.minute)}';
  if (diff == 1) return s.yesterday;
  if (diff < 7) return s.weekdays[t.weekday - 1];
  if (t.year == n.year) return '${t.month}/${t.day}';
  return '${t.year}/${t.month}/${t.day}';
}

/// 聊天页时间分隔：今天「时:分」，其余在会话列表的写法后面加「时:分」。
String formatMessageTime(DateTime time, DateTime now, ImUiStrings s) {
  final t = time.toLocal();
  final hm = '${_two(t.hour)}:${_two(t.minute)}';
  final day = formatConversationTime(time, now, s);
  return day == hm ? hm : '$day $hm';
}
