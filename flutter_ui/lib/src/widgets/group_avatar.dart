import 'dart:async';

import 'package:flutter/material.dart';
import 'package:guokit_im/guokit_im.dart';

import '../scope.dart';
import '../theme.dart';
import 'avatar.dart';

/// 九宫格群头像：群设了头像直接用；没设时取前 9 名成员拼格子（1–4 人两列、5–9 人三列）。
///
/// 成员在挂上时才拉（列表滚到才请求），同一个 [GuokitIm] 共用一份内存缓存，同时最多 3 个请求；
/// 进群、退群、移出、建群、解散，或改了群头像时重拉该群（拉到前先显示旧的）。拉不到时退回单色块。
class ImGroupAvatar extends StatefulWidget {
  const ImGroupAvatar({super.key, required this.groupId, this.name = '', this.url = '', this.size = 48});

  final String groupId;

  /// 群名，单色块兜底时取首字。
  final String name;

  /// 群头像；非空时不拉成员。
  final String url;
  final double size;

  @override
  State<ImGroupAvatar> createState() => _ImGroupAvatarState();
}

class _ImGroupAvatarState extends State<ImGroupAvatar> {
  GroupAvatarCache? _cache;
  String? _wanted;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final cache = GroupAvatarCache.of(GuokitImUi.of(context).im);
    if (cache != _cache) {
      _release();
      _cache?.removeListener(_changed);
      _cache = cache..addListener(_changed);
    }
    _sync();
  }

  @override
  void didUpdateWidget(ImGroupAvatar old) {
    super.didUpdateWidget(old);
    if (old.groupId != widget.groupId || old.url != widget.url) _sync();
  }

  /// 要不要九宫格变了就登记 / 撤销对该群成员的需要。
  void _sync() {
    final want = widget.url.isEmpty ? widget.groupId : null;
    if (want == _wanted) return;
    _release();
    _wanted = want;
    if (want != null) _cache!.attach(want);
  }

  void _release() {
    if (_wanted != null) _cache?.detach(_wanted!);
    _wanted = null;
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _release();
    _cache?.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = GuokitImUi.themeOf(context);
    final shape = theme.groupAvatarShape;
    final single = ImAvatar(id: widget.groupId, name: widget.name, url: widget.url, size: widget.size, shape: shape);
    if (widget.url.isNotEmpty) return single;
    final members = _cache!.membersOf(widget.groupId);
    if (members == null || members.isEmpty) return single;
    return Semantics(
      label: widget.name.isEmpty ? widget.groupId : widget.name,
      image: true,
      child: ExcludeSemantics(
        child: ImGroupGrid(members: members, size: widget.size, shape: shape, background: theme.divider),
      ),
    );
  }
}

/// 九宫格本体：边长 [size]，内边距与格间距 2，最多画前 9 人。
class ImGroupGrid extends StatelessWidget {
  const ImGroupGrid({
    super.key,
    required this.members,
    required this.size,
    this.shape = ImAvatarShape.rounded,
    this.background = const Color(0xFFE5E7EB),
  });

  final List<ImGroupMember> members;
  final double size;
  final ImAvatarShape shape;
  final Color background;

  static const _gap = 2.0;

  /// 人数对应的列数：1–4 人两列，5–9 人三列。
  static int columnsFor(int n) => n <= 4 ? 2 : 3;

  @override
  Widget build(BuildContext context) {
    final list = members.length > 9 ? members.sublist(0, 9) : members;
    final cols = columnsFor(list.length);
    final tile = ((size - _gap * 2 - (cols - 1) * _gap) / cols).floorToDouble();
    final rows = <Widget>[];
    for (var i = 0; i < list.length; i += cols) {
      final row = list.sublist(i, i + cols > list.length ? list.length : i + cols);
      rows.add(Row(mainAxisSize: MainAxisSize.min, children: [
        for (var j = 0; j < cols; j++) ...[
          if (j > 0) const SizedBox(width: _gap),
          j < row.length ? _Tile(member: row[j], size: tile) : SizedBox(width: tile, height: tile),
        ],
      ]));
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(shape == ImAvatarShape.circle ? size / 2 : size / 4),
      child: Container(
        key: Key('im-group-grid-$cols'),
        width: size,
        height: size,
        color: background,
        alignment: Alignment.center,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (var r = 0; r < rows.length; r++) ...[
            if (r > 0) const SizedBox(height: _gap),
            rows[r],
          ],
        ]),
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({required this.member, required this.size});

  final ImGroupMember member;
  final double size;

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      color: ImAvatar.colorFor(member.userId),
      child: Text(
        ImAvatar.initialOf(member.nickname, member.userId),
        style: TextStyle(color: Colors.white, fontSize: (size * 0.5).floorToDouble().clamp(7, 40), height: 1),
      ),
    );
    final child = member.avatarUrl.isEmpty
        ? placeholder
        : Image.network(
            member.avatarUrl,
            webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
            width: size,
            height: size,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => placeholder,
          );
    return ClipRRect(borderRadius: BorderRadius.circular(2), child: child);
  }
}

/// 群头像用的成员缓存，按 [GuokitIm] 实例各一份。组件内部用。
class GroupAvatarCache extends ChangeNotifier {
  GroupAvatarCache._(this._fetch, Stream<ImGroupChange> changes) {
    _sub = changes.listen(_onChange);
  }

  /// 测试用：自带拉取函数与变动流。
  @visibleForTesting
  GroupAvatarCache.test(Future<List<ImGroupMember>> Function(String groupId) fetch, Stream<ImGroupChange> changes)
    : this._(fetch, changes);

  static final _byIm = Expando<GroupAvatarCache>();

  /// 测试用：给某个实例换上自带的缓存。
  @visibleForTesting
  static void debugSet(GuokitIm im, GroupAvatarCache cache) => _byIm[im] = cache;

  static GroupAvatarCache of(GuokitIm im) => _byIm[im] ??= GroupAvatarCache._(
    (id) async => (await im.groupMembers(id, limit: 9)).items,
    im.onGroupChanged,
  );

  /// 同时在途的请求上限。
  static const maxConcurrent = 3;

  /// 失败后多久才再试。
  static const retryAfter = Duration(minutes: 1);

  /// 这些群变动会改到前 9 名成员。
  static const _memberActions = {'create', 'join', 'quit', 'kick', 'dismiss'};

  final Future<List<ImGroupMember>> Function(String groupId) _fetch;
  late final StreamSubscription<ImGroupChange> _sub;
  final _members = <String, List<ImGroupMember>>{};

  /// 有变动、待重拉的群：重拉到之前先显示旧的，免得闪成单色块。
  final _stale = <String>{};
  final _failedAt = <String, DateTime>{};
  final _wanted = <String, int>{};
  final _queue = <String>[];
  final _inflight = <String>{};

  /// 每个群的代次：有变动时加一，丢弃变动前发出的请求结果。
  final _gen = <String, int>{};

  static String _key(String groupId) => groupId.toLowerCase();

  /// 已拉到的前 9 名成员；没拉过或在拉为 null。
  List<ImGroupMember>? membersOf(String groupId) => _members[_key(groupId)];

  /// 有头像挂上：登记需要，没缓存就排队拉。
  void attach(String groupId) {
    final k = _key(groupId);
    _wanted[k] = (_wanted[k] ?? 0) + 1;
    _enqueue(k);
  }

  /// 头像卸下：排队中的不再需要就不拉了。
  void detach(String groupId) {
    final k = _key(groupId);
    final n = (_wanted[k] ?? 0) - 1;
    if (n > 0) {
      _wanted[k] = n;
    } else {
      _wanted.remove(k);
      _queue.remove(k);
    }
  }

  void _enqueue(String k) {
    if ((_members.containsKey(k) && !_stale.contains(k)) || _inflight.contains(k) || _queue.contains(k)) return;
    final failed = _failedAt[k];
    if (failed != null && DateTime.now().difference(failed) < retryAfter) return;
    _queue.add(k);
    _pump();
  }

  void _pump() {
    while (_inflight.length < maxConcurrent && _queue.isNotEmpty) {
      final k = _queue.removeAt(0);
      if (!_wanted.containsKey(k)) continue;
      _inflight.add(k);
      final gen = _gen[k] ?? 0;
      _fetch(k).then((items) {
        if ((_gen[k] ?? 0) != gen) return;
        _members[k] = items;
        _stale.remove(k);
        _failedAt.remove(k);
        notifyListeners();
      }, onError: (Object _) {
        if ((_gen[k] ?? 0) != gen) return;
        _failedAt[k] = DateTime.now();
      }).whenComplete(() {
        _inflight.remove(k);
        // 拉的途中被清掉的，还有人要就重拉。
        if ((_gen[k] ?? 0) != gen && _wanted.containsKey(k)) _enqueue(k);
        _pump();
      });
    }
  }

  void _onChange(ImGroupChange c) {
    final fields = c.message.content['fields'];
    final avatarChanged = c.action == 'update' && fields is Map && fields.containsKey('avatar_url');
    if (!_memberActions.contains(c.action) && !avatarChanged) return;
    final k = _key(c.groupId);
    _gen[k] = (_gen[k] ?? 0) + 1;
    _failedAt.remove(k);
    if (!_wanted.containsKey(k)) {
      _members.remove(k);
      _stale.remove(k);
      return;
    }
    if (_members.containsKey(k)) _stale.add(k);
    if (!_inflight.contains(k)) _enqueue(k);
  }

  @override
  void dispose() {
    _sub.cancel();
    super.dispose();
  }
}
