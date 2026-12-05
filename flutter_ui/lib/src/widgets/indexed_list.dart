import 'package:flutter/material.dart';
import 'package:pinyin/pinyin.dart';

import '../scope.dart';

/// 按首字母分好的一节。
class ImIndexSection<T> {
  const ImIndexSection(this.letter, this.items);

  /// `A`–`Z` 或 `#`。
  final String letter;
  final List<T> items;
}

/// 索引条上的字母，`#` 排最后。
const imIndexLetters = [
  'A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J', 'K', 'L', 'M', //
  'N', 'O', 'P', 'Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z', '#',
];

/// 名字的全拼（小写、无分隔、无声调）；非汉字原样保留。
String imPinyinOf(String name) {
  final s = name.trim();
  if (s.isEmpty) return '';
  try {
    return PinyinHelper.getPinyin(s, separator: '').toLowerCase();
  } catch (_) {
    return s.toLowerCase();
  }
}

/// 名字所在的节：第一个字拼音的首字母，不是英文字母的归 `#`。
String imIndexLetterOf(String name) => _letterOf(imPinyinOf(name));

String _letterOf(String pinyin) {
  final c = pinyin.isEmpty ? 0 : pinyin.codeUnitAt(0);
  return c >= 0x61 && c <= 0x7a ? String.fromCharCode(c - 0x20) : '#';
}

/// 按首字母分节：节按 A–Z、# 排；节内按拼音全拼、再按 [idOf] 排。
List<ImIndexSection<T>> imIndexSections<T>(
  Iterable<T> items, {
  required String Function(T item) nameOf,
  required String Function(T item) idOf,
}) {
  final keyed = [
    for (final it in items)
      (item: it, py: imPinyinOf(nameOf(it)), id: idOf(it)),
  ];
  final byLetter = <String, List<({T item, String py, String id})>>{};
  for (final k in keyed) {
    (byLetter[_letterOf(k.py)] ??= []).add(k);
  }
  return [
    for (final letter in imIndexLetters)
      if (byLetter[letter] case final list?)
        ImIndexSection(letter, [
          for (final k in list..sort((a, b) {
            final p = a.py.compareTo(b.py);
            return p != 0 ? p : a.id.compareTo(b.id);
          }))
            k.item,
        ]),
  ];
}

/// 首字母分节列表 + 右侧 A–Z、# 索引条（可点可拖）。通讯录与选择好友共用。
///
/// 每行固定高 [itemExtent]、节头固定高 [sectionExtent]，点索引直接算出偏移跳过去。
/// [header] 跟着列表一起滚（搜索框、入口、分组）。
class ImIndexedList<T> extends StatefulWidget {
  const ImIndexedList({
    super.key,
    required this.sections,
    required this.itemBuilder,
    this.header,
    this.footer,
    this.itemExtent = 56,
    this.sectionExtent = 26,
  });

  final List<ImIndexSection<T>> sections;
  final Widget Function(BuildContext context, T item) itemBuilder;
  final Widget? header;

  /// 列表末尾（如「共 N 位联系人」、空态）。
  final Widget? footer;
  final double itemExtent;
  final double sectionExtent;

  @override
  State<ImIndexedList<T>> createState() => _ImIndexedListState<T>();
}

class _ImIndexedListState<T> extends State<ImIndexedList<T>> {
  final _controller = ScrollController();
  final _headerKey = GlobalKey();
  double _headerHeight = 0;
  String? _touching;

  static const _toTop = '↑';
  static const _barLetters = [_toTop, ...imIndexLetters];

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// 跳到 [letter] 那一节；没有这一节就跳到它后面最近的一节，后面没有就跳最后一节。
  void _jump(String letter) {
    if (!_controller.hasClients) return;
    final box = _headerKey.currentContext?.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize) _headerHeight = box.size.height;
    var offset = 0.0;
    if (letter != _toTop && widget.sections.isNotEmpty) {
      final want = imIndexLetters.indexOf(letter);
      var target = widget.sections.length - 1;
      for (var i = 0; i < widget.sections.length; i++) {
        if (imIndexLetters.indexOf(widget.sections[i].letter) >= want) {
          target = i;
          break;
        }
      }
      offset = _headerHeight;
      for (var i = 0; i < target; i++) {
        offset += widget.sectionExtent + widget.sections[i].items.length * widget.itemExtent;
      }
    }
    final max = _controller.position.maxScrollExtent;
    _controller.jumpTo(offset > max ? max : offset);
  }

  void _touch(double dy, double extent) {
    final i = (dy / extent).floor().clamp(0, _barLetters.length - 1);
    final letter = _barLetters[i];
    if (letter == _touching) return;
    setState(() => _touching = letter);
    _jump(letter);
  }

  void _release() {
    if (_touching != null) setState(() => _touching = null);
  }

  @override
  Widget build(BuildContext context) {
    final scope = GuokitImUi.of(context);
    final theme = GuokitImUi.themeOf(context);
    final cs = Theme.of(context).colorScheme;
    final present = {for (final s in widget.sections) s.letter};

    final slivers = <Widget>[
      if (widget.header != null) SliverToBoxAdapter(child: KeyedSubtree(key: _headerKey, child: widget.header!)),
      for (final s in widget.sections) ...[
        SliverToBoxAdapter(
          child: Container(
            key: Key('im-index-section-${s.letter}'),
            height: widget.sectionExtent,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            alignment: Alignment.centerLeft,
            color: cs.surfaceContainerLow,
            child: Text(
              s.letter,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: theme.secondaryText),
            ),
          ),
        ),
        SliverFixedExtentList(
          itemExtent: widget.itemExtent,
          delegate: SliverChildBuilderDelegate(
            (context, i) => widget.itemBuilder(context, s.items[i]),
            childCount: s.items.length,
          ),
        ),
      ],
      if (widget.footer != null) SliverToBoxAdapter(child: widget.footer!),
    ];

    return Stack(children: [
      CustomScrollView(controller: _controller, slivers: slivers),
      if (widget.sections.isNotEmpty)
        Positioned(
          right: 2,
          top: 0,
          bottom: 0,
          width: 20,
          child: Center(
            child: LayoutBuilder(builder: (context, box) {
              final extent = (box.maxHeight / _barLetters.length).clamp(0.0, 15.0);
              return Semantics(
                label: scope.strings.indexBar,
                // 用原始指针事件：按下立刻跳、立刻出气泡，不进手势竞技场等判定。
                child: Listener(
                  key: const Key('im-index-bar'),
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (e) => _touch(e.localPosition.dy, extent),
                  onPointerMove: (e) => _touch(e.localPosition.dy, extent),
                  onPointerUp: (_) => _release(),
                  onPointerCancel: (_) => _release(),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    for (final l in _barLetters)
                      SizedBox(
                        height: extent,
                        width: 20,
                        child: Center(
                          child: Text(
                            l,
                            style: TextStyle(
                              fontSize: 10,
                              height: 1,
                              color: present.contains(l) ? theme.accent : theme.secondaryText,
                              fontWeight: present.contains(l) ? FontWeight.w600 : FontWeight.w400,
                            ),
                          ),
                        ),
                      ),
                  ]),
                ),
              );
            }),
          ),
        ),
      if (_touching != null && _touching != _toTop)
        IgnorePointer(
          child: Center(
            child: Container(
              key: const Key('im-index-bubble'),
              width: 64,
              height: 64,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(12)),
              child: Text(_touching!, style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w600)),
            ),
          ),
        ),
    ]);
  }
}
