import 'package:flutter/services.dart';

/// 输入框里的一个 @：显示为「@昵称 」，发送时换成 userId（`@all` 为所有人）。
class ImMention {
  const ImMention(this.userId, this.name);

  final String userId;
  final String name;

  String get token => '@$name ';
}

/// 群 @ 的编辑规则：插入、整段删除、发送时取 at 列表。纯逻辑，便于测试。
class MentionEditing {
  final List<ImMention> mentions = [];

  /// 一条最多 @ 20 人（服务端限制）。
  static const maxAt = 20;

  void clear() => mentions.clear();

  /// 把 [value] 里 [atIndex] 处那个「@」换成 `@昵称 `，光标放到它后面。
  TextEditingValue insert(TextEditingValue value, int atIndex, ImMention m) {
    final text = value.text;
    final hasAt = atIndex >= 0 && atIndex < text.length && text[atIndex] == '@';
    final start = hasAt ? atIndex : value.selection.baseOffset.clamp(0, text.length);
    final end = hasAt ? atIndex + 1 : start;
    final next = text.replaceRange(start, end, m.token);
    mentions.add(m);
    return TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + m.token.length),
    );
  }

  /// 输入变化时调：删除碰到某个 `@昵称 ` 时把整段删掉。返回应当显示的值（没变就原样返回 [next]）。
  TextEditingValue onChanged(String old, TextEditingValue next) {
    final now = next.text;
    if (now.length >= old.length || mentions.isEmpty) return next;
    // 公共前缀、后缀定位被删的区间 [a, old.length - b)。
    var a = 0;
    while (a < now.length && old[a] == now[a]) {
      a++;
    }
    var b = 0;
    while (b < now.length - a && old[old.length - 1 - b] == now[now.length - 1 - b]) {
      b++;
    }
    final delStart = a, delEnd = old.length - b;
    if (now.length - a - b != 0) return next; // 删除同时有插入（替换选区），不处理
    for (final m in mentions) {
      final token = m.token;
      var from = 0;
      while (true) {
        final i = old.indexOf(token, from);
        if (i < 0) break;
        final j = i + token.length;
        if (delStart < j && delEnd > i) {
          final s = delStart < i ? delStart : i;
          final e = delEnd > j ? delEnd : j;
          return TextEditingValue(
            text: old.replaceRange(s, e, ''),
            selection: TextSelection.collapsed(offset: s),
          );
        }
        from = j;
      }
    }
    return next;
  }

  /// 发送时的 at 列表：文字里还完整留着的 @，去重，最多 [maxAt] 个。
  List<String> atIds(String text) {
    final out = <String>[];
    for (final m in mentions) {
      if (text.contains(m.token) && !out.contains(m.userId)) out.add(m.userId);
      if (out.length >= maxAt) break;
    }
    return out;
  }
}
