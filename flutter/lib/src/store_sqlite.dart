/// SQLite 存储（iOS / Android）：每个用户一个库文件 `guokit_im_<userId>.db`，表结构见 spec §3.4。
///
/// 时间列一律存 UTC 毫秒时间戳（INTEGER）；`content`、`last_message` 存 JSON 文本；
/// `messages` 不存 is_self，读出时按 `from_id == 当前用户` 算。
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'models.dart';
import 'store.dart';

const _schema = [
  '''
CREATE TABLE conversations (
  id INTEGER PRIMARY KEY,
  type TEXT NOT NULL,
  peer_id TEXT NOT NULL,
  peer_nickname TEXT NOT NULL DEFAULT '',
  peer_avatar TEXT NOT NULL DEFAULT '',
  peer_remark TEXT NOT NULL DEFAULT '',
  last_message TEXT,
  max_seq INTEGER NOT NULL DEFAULT 0,
  read_seq INTEGER NOT NULL DEFAULT 0,
  max_cseq INTEGER,
  read_cseq INTEGER,
  last_msg_at INTEGER NOT NULL,
  synced_seq INTEGER NOT NULL DEFAULT 0,
  pinned_at INTEGER,
  muted INTEGER NOT NULL DEFAULT 0,
  clear_seq INTEGER NOT NULL DEFAULT 0,
  peer_read_seq INTEGER,
  group_id TEXT,
  group_info TEXT,
  at_me INTEGER NOT NULL DEFAULT 0
)''',
  'CREATE INDEX idx_conversations_peer ON conversations (peer_id)',
  '''
CREATE TABLE messages (
  local_id INTEGER PRIMARY KEY AUTOINCREMENT,
  id INTEGER UNIQUE,
  client_msg_id TEXT NOT NULL,
  conversation_id INTEGER,
  seq INTEGER,
  cseq INTEGER,
  from_id TEXT NOT NULL,
  to_id TEXT NOT NULL,
  type TEXT NOT NULL,
  content TEXT NOT NULL,
  status TEXT NOT NULL,
  error_code TEXT,
  error_message TEXT,
  created_at INTEGER NOT NULL,
  local_path TEXT,
  url_fetched_at INTEGER,
  sender_role TEXT,
  group_id TEXT,
  UNIQUE (from_id, client_msg_id)
)''',
  'CREATE INDEX idx_messages_conv_seq ON messages (conversation_id, seq)',
  _metaSchema,
];

/// 键值表，存会话设置与撤回增量补齐的游标。
const _metaSchema =
    'CREATE TABLE meta (name TEXT PRIMARY KEY, value TEXT NOT NULL)';
const _changesCursorName = 'conversation_changes_cursor';
const _recallsCursorName = 'recalls_cursor';

/// v1 → v2（会话置顶、免打扰、清空）。
const _upgradeV2 = [
  'ALTER TABLE conversations ADD COLUMN pinned_at INTEGER',
  'ALTER TABLE conversations ADD COLUMN muted INTEGER NOT NULL DEFAULT 0',
  'ALTER TABLE conversations ADD COLUMN clear_seq INTEGER NOT NULL DEFAULT 0',
  _metaSchema,
];

/// v2 → v3（客服消息的发送者角色）。
const _upgradeV3 = ['ALTER TABLE messages ADD COLUMN sender_role TEXT'];

/// v3 → v4（对方已读）。可空：null = 站点没开启 / 旧服务端 / 客服会话。
const _upgradeV4 = [
  'ALTER TABLE conversations ADD COLUMN peer_read_seq INTEGER',
];

/// v4 → v5（好友备注）。
const _upgradeV5 = [
  "ALTER TABLE conversations ADD COLUMN peer_remark TEXT NOT NULL DEFAULT ''",
];

/// v5 → v6（群）。`peer_id` 的 NOT NULL 去不掉，群会话写空串；`group_id` 存小写方便按群查，原样写法在 `group_info` 里。
const _upgradeV6 = [
  'ALTER TABLE conversations ADD COLUMN group_id TEXT',
  'ALTER TABLE conversations ADD COLUMN group_info TEXT',
  'ALTER TABLE conversations ADD COLUMN at_me INTEGER NOT NULL DEFAULT 0',
  'ALTER TABLE messages ADD COLUMN group_id TEXT',
];

/// v6 → v7（群变动消息不计未读）。可空、无默认：旧行 NULL 即按 seq 差算未读。
const _upgradeV7 = [
  'ALTER TABLE conversations ADD COLUMN max_cseq INTEGER',
  'ALTER TABLE conversations ADD COLUMN read_cseq INTEGER',
  'ALTER TABLE messages ADD COLUMN cseq INTEGER',
];

/// 库文件名：userId 里 `[A-Za-z0-9_-]` 以外的字符换成 `_`。
String sqliteFileName(String userId) =>
    'guokit_im_${userId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')}.db';

class SqliteImStore implements ImStore {
  /// [factory] 默认 sqflite 的全局 `databaseFactory`（测试传 `databaseFactoryFfi`）；
  /// [directory] 默认 `getApplicationSupportDirectory()`。
  SqliteImStore({
    DatabaseFactory? factory,
    Future<String> Function()? directory,
  }) : _factory = factory ?? databaseFactory,
       _directory = directory ?? _defaultDirectory;

  static Future<String> _defaultDirectory() async =>
      (await getApplicationSupportDirectory()).path;

  final DatabaseFactory _factory;
  final Future<String> Function() _directory;

  Database? _db;
  String? _userId;

  @override
  String? get userId => _userId;

  Database get _conn {
    final db = _db;
    if (db == null) throw StateError('ImStore 未打开');
    return db;
  }

  Future<String> _pathOf(String userId) async =>
      p.join(await _directory(), sqliteFileName(userId));

  @override
  Future<void> open(String userId) async {
    if (_db != null && _userId == userId) return;
    await close();
    final path = await _pathOf(userId);
    await Directory(p.dirname(path)).create(recursive: true);
    _db = await _factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 7,
        onCreate: (db, _) async {
          for (final sql in _schema) {
            await db.execute(sql);
          }
        },
        onUpgrade: (db, from, _) async {
          if (from < 2) {
            for (final sql in _upgradeV2) {
              await db.execute(sql);
            }
          }
          if (from < 3) {
            for (final sql in _upgradeV3) {
              await db.execute(sql);
            }
          }
          if (from < 4) {
            for (final sql in _upgradeV4) {
              await db.execute(sql);
            }
          }
          if (from < 5) {
            for (final sql in _upgradeV5) {
              await db.execute(sql);
            }
          }
          if (from < 6) {
            for (final sql in _upgradeV6) {
              await db.execute(sql);
            }
          }
          if (from < 7) {
            for (final sql in _upgradeV7) {
              await db.execute(sql);
            }
          }
        },
      ),
    );
    // 先改再记已打开：改失败时 open 抛错，下次登录不会被开头的「已打开」跳过
    await _db!.update(
      'messages',
      {
        'status': ImMessageStatus.failed.name,
        'error_code': interruptedCode,
        'error_message': interruptedMessage,
      },
      where: 'status = ?',
      whereArgs: [ImMessageStatus.sending.name],
    );
    _userId = userId;
  }

  @override
  Future<void> close() async {
    final db = _db;
    _db = null;
    _userId = null;
    await db?.close();
  }

  @override
  Future<void> deleteAll(String userId) async {
    if (_userId == userId) await close();
    await _factory.deleteDatabase(await _pathOf(userId));
  }

  // ---------------- 行映射 ----------------

  static Map<String, Object?> _convRow(ImConversation c) => {
    'id': c.id,
    'type': c.type,
    'peer_id': c.peer.userId,
    'peer_nickname': c.peer.nickname,
    'peer_avatar': c.peer.avatarUrl,
    'peer_remark': c.peer.remark,
    'last_message': c.lastMessage == null
        ? null
        : jsonEncode(c.lastMessage!.toJson()),
    'max_seq': c.maxSeq,
    'read_seq': c.readSeq,
    'max_cseq': c.maxCseq,
    'read_cseq': c.readCseq,
    'last_msg_at': c.lastMsgAt.millisecondsSinceEpoch,
    'pinned_at': c.pinnedAt?.millisecondsSinceEpoch,
    'muted': c.muted ? 1 : 0,
    'clear_seq': c.clearSeq,
    'peer_read_seq': c.peerReadSeq,
    'group_id': c.group?.groupId.toLowerCase(),
    'group_info': c.group == null ? null : jsonEncode(c.group!.toJson()),
    'at_me': c.atMe ? 1 : 0,
  };

  static ImConversation _conv(Map<String, Object?> r) {
    final last = r['last_message'] as String?;
    final pinned = r['pinned_at'] as int?;
    final group = r['group_info'] as String?;
    return ImConversation(
      id: r['id'] as int,
      type: r['type'] as String,
      peer: ImPeer(
        userId: r['peer_id'] as String,
        nickname: r['peer_nickname'] as String,
        avatarUrl: r['peer_avatar'] as String,
        remark: (r['peer_remark'] as String?) ?? '',
      ),
      lastMessage: last == null
          ? null
          : ImMessagePreview.fromJson(jsonDecode(last) as Map),
      maxSeq: r['max_seq'] as int,
      readSeq: r['read_seq'] as int,
      maxCseq: r['max_cseq'] as int?,
      readCseq: r['read_cseq'] as int?,
      lastMsgAt: DateTime.fromMillisecondsSinceEpoch(
        r['last_msg_at'] as int,
        isUtc: true,
      ),
      pinnedAt: pinned == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(pinned, isUtc: true),
      muted: r['muted'] == 1,
      clearSeq: r['clear_seq'] as int,
      peerReadSeq: r['peer_read_seq'] as int?,
      group: group == null
          ? null
          : ImConversationGroup.fromJson(jsonDecode(group) as Map),
      atMe: r['at_me'] == 1,
    );
  }

  static Map<String, Object?> _msgRow(ImMessage m) => {
    'id': m.id,
    'client_msg_id': m.clientMsgId,
    'conversation_id': m.conversationId,
    'seq': m.seq,
    'cseq': m.cseq,
    'from_id': m.from,
    'to_id': m.to,
    'type': m.type,
    'content': jsonEncode(m.content),
    'status': m.status.name,
    'error_code': m.errorCode,
    'error_message': m.errorMessage,
    'created_at': m.createdAt.millisecondsSinceEpoch,
    'local_path': m.localPath,
    'url_fetched_at': m.urlFetchedAt?.millisecondsSinceEpoch,
    'sender_role': m.senderRole,
    'group_id': m.groupId,
  };

  ImMessage _msg(Map<String, Object?> r) {
    final fetched = r['url_fetched_at'] as int?;
    return ImMessage(
      id: r['id'] as int?,
      clientMsgId: r['client_msg_id'] as String,
      conversationId: r['conversation_id'] as int?,
      seq: r['seq'] as int?,
      cseq: r['cseq'] as int?,
      from: r['from_id'] as String,
      to: r['to_id'] as String,
      isSelf: r['from_id'] == _userId,
      type: r['type'] as String,
      content: Map<String, dynamic>.from(
        jsonDecode(r['content'] as String) as Map,
      ),
      status: ImMessageStatus.values.byName(r['status'] as String),
      errorCode: r['error_code'] as String?,
      errorMessage: r['error_message'] as String?,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        r['created_at'] as int,
        isUtc: true,
      ),
      localPath: r['local_path'] as String?,
      urlFetchedAt: fetched == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(fetched, isUtc: true),
      senderRole: r['sender_role'] as String?,
      groupId: r['group_id'] as String?,
    );
  }

  static Future<ImConversation?> _getConv(DatabaseExecutor db, int id) async {
    final rows = await db.query(
      'conversations',
      where: 'id = ?',
      whereArgs: [id],
    );
    return rows.isEmpty ? null : _conv(rows.first);
  }

  /// 写会话元数据（不碰 synced_seq；新行 synced_seq 取默认 0）。
  static Future<void> _putConv(DatabaseExecutor db, ImConversation c) async {
    final row = _convRow(c);
    final n = await db.update(
      'conversations',
      row,
      where: 'id = ?',
      whereArgs: [c.id],
    );
    if (n == 0) await db.insert('conversations', row);
  }

  // ---------------- 会话 ----------------

  @override
  Future<void> upsertConversations(List<ImConversation> list) =>
      _conn.transaction((txn) async {
        for (final c in list) {
          await _putConv(txn, mergeConversation(await _getConv(txn, c.id), c));
        }
      });

  @override
  Future<ImConversation?> getConversation(int conversationId) =>
      _getConv(_conn, conversationId);

  @override
  Future<ImConversation?> conversationByPeer(String peerId) async {
    if (peerId.isEmpty) return null;
    final rows = await _conn.query(
      'conversations',
      where: 'peer_id = ?',
      whereArgs: [peerId],
      limit: 1,
    );
    return rows.isEmpty ? null : _conv(rows.first);
  }

  @override
  Future<ImConversation?> conversationByGroup(String groupId) async {
    final rows = await _conn.query(
      'conversations',
      where: 'group_id = ?',
      whereArgs: [groupId.toLowerCase()],
      limit: 1,
    );
    return rows.isEmpty ? null : _conv(rows.first);
  }

  @override
  Future<List<ImConversation>> listConversations() async {
    final rows = await _conn.query(
      'conversations',
      // SQLite 里 NULL 小于任何值，DESC 时未置顶的自然排最后。
      orderBy: 'pinned_at DESC, last_msg_at DESC, id DESC',
    );
    return rows.map(_conv).toList();
  }

  @override
  Future<ImConversation?> setReadSeq(
    int conversationId,
    int readSeq, {
    int? readCseq,
  }) async {
    final db = _conn;
    await db.update(
      'conversations',
      {'read_seq': readSeq},
      where: 'id = ? AND read_seq < ?',
      whereArgs: [conversationId, readSeq],
    );
    if (readCseq != null) {
      await db.update(
        'conversations',
        {'read_cseq': readCseq},
        where: 'id = ? AND (read_cseq IS NULL OR read_cseq < ?)',
        whereArgs: [conversationId, readCseq],
      );
    }
    return _getConv(db, conversationId);
  }

  @override
  Future<void> markAllRead() => _conn.rawUpdate(
    'UPDATE conversations SET read_seq = MAX(read_seq, max_seq), '
    'read_cseq = COALESCE(MAX(max_cseq, COALESCE(read_cseq, max_cseq)), read_cseq)',
  );

  /// 口径同 [ImConversation.unread]：两个 cseq 都有按 cseq 差，否则按 seq 差。
  @override
  Future<int> totalUnread() async {
    final rows = await _conn.rawQuery(
      'SELECT COALESCE(SUM(CASE WHEN max_cseq IS NOT NULL AND read_cseq IS NOT NULL '
      'THEN MAX(max_cseq - read_cseq, 0) ELSE MAX(max_seq - read_seq, 0) END), 0) AS n '
      'FROM conversations WHERE muted = 0',
    );
    return rows.first['n'] as int;
  }

  @override
  Future<void> clearMessages(int conversationId, int clearSeq) =>
      _conn.transaction((txn) async {
        final c = await _getConv(txn, conversationId);
        if (c == null || clearSeq <= c.clearSeq) return;
        final at = await txn.query(
          'messages',
          columns: ['cseq'],
          where: 'conversation_id = ? AND seq <= ? AND cseq IS NOT NULL',
          whereArgs: [conversationId, clearSeq],
          orderBy: 'seq DESC',
          limit: 1,
        );
        await _putConv(
          txn,
          clearedConversation(
            c,
            clearSeq,
            cseqAtClear: at.isEmpty ? null : at.first['cseq'] as int,
          ),
        );
        await txn.delete(
          'messages',
          where: 'conversation_id = ? AND seq <= ?',
          whereArgs: [conversationId, clearSeq],
        );
        final synced = await _getSynced(txn, conversationId);
        await _setSynced(txn, conversationId, math.max(synced, clearSeq));
      });

  @override
  Future<void> deleteConversation(int conversationId) => _conn.transaction((
    txn,
  ) async {
    final c = await _getConv(txn, conversationId);
    final group = c?.group;
    await txn.delete(
      'messages',
      where: group == null
          ? 'conversation_id = ? OR (seq IS NULL AND from_id = ? AND to_id = ? AND to_id <> \'\' AND group_id IS NULL)'
          : 'conversation_id = ? OR (seq IS NULL AND from_id = ? AND lower(group_id) = ?)',
      whereArgs: [
        conversationId,
        _userId,
        group == null ? (c?.peer.userId ?? '') : group.groupId.toLowerCase(),
      ],
    );
    await txn.delete(
      'conversations',
      where: 'id = ?',
      whereArgs: [conversationId],
    );
  });

  Future<String?> _meta(String name) async {
    final rows = await _conn.query(
      'meta',
      where: 'name = ?',
      whereArgs: [name],
    );
    return rows.isEmpty ? null : rows.first['value'] as String;
  }

  Future<void> _setMeta(String name, String value) => _conn.insert('meta', {
    'name': name,
    'value': value,
  }, conflictAlgorithm: ConflictAlgorithm.replace);

  @override
  Future<String?> changesCursor() => _meta(_changesCursorName);

  @override
  Future<void> setChangesCursor(String cursor) =>
      _setMeta(_changesCursorName, cursor);

  @override
  Future<String?> recallsCursor() => _meta(_recallsCursorName);

  @override
  Future<void> setRecallsCursor(String cursor) =>
      _setMeta(_recallsCursorName, cursor);

  @override
  Future<ImConversation?> setPeerReadSeq(int conversationId, int peerReadSeq) =>
      _conn.transaction((txn) async {
        await txn.rawUpdate(
          'UPDATE conversations SET peer_read_seq = ? WHERE id = ? '
          'AND (peer_read_seq IS NULL OR peer_read_seq < ?)',
          [peerReadSeq, conversationId, peerReadSeq],
        );
        return _getConv(txn, conversationId);
      });

  @override
  Future<int> syncedSeq(int conversationId) =>
      _getSynced(_conn, conversationId);

  static Future<int> _getSynced(DatabaseExecutor db, int conversationId) async {
    final rows = await db.query(
      'conversations',
      columns: ['synced_seq'],
      where: 'id = ?',
      whereArgs: [conversationId],
    );
    return rows.isEmpty ? 0 : rows.first['synced_seq'] as int;
  }

  @override
  Future<int> setSyncedSeq(int conversationId, int seq) =>
      _setSynced(_conn, conversationId, seq);

  static Future<int> _setSynced(
    DatabaseExecutor db,
    int conversationId,
    int seq,
  ) async {
    final rows = await db.rawQuery(
      'SELECT seq FROM messages WHERE conversation_id = ? AND seq > ? ORDER BY seq',
      [conversationId, seq],
    );
    final s = advanceSynced(seq, rows.map((r) => r['seq'] as int));
    final n = await db.update(
      'conversations',
      {'synced_seq': s},
      where: 'id = ?',
      whereArgs: [conversationId],
    );
    return n == 0 ? 0 : s;
  }

  // ---------------- 消息 ----------------

  Future<ImUpsertResult> _upsert(DatabaseExecutor db, ImMessage message) async {
    var rows = message.id == null
        ? const <Map<String, Object?>>[]
        : await db.query('messages', where: 'id = ?', whereArgs: [message.id]);
    if (rows.isEmpty) {
      rows = await db.query(
        'messages',
        where: 'from_id = ? AND client_msg_id = ?',
        whereArgs: [message.from, message.clientMsgId],
      );
    }
    final inserted = rows.isEmpty;
    final merged = inserted ? message : mergeMessage(_msg(rows.first), message);
    final conv = isConfirmed(merged)
        ? await _getConv(db, merged.conversationId!)
        : null;
    if (conv != null && merged.seq! <= conv.clearSeq) {
      if (!inserted) {
        await db.delete(
          'messages',
          where: 'local_id = ?',
          whereArgs: [rows.first['local_id']],
        );
      }
      return (message: merged, inserted: false);
    }
    if (inserted) {
      await db.insert('messages', _msgRow(merged));
    } else {
      await db.update(
        'messages',
        _msgRow(merged),
        where: 'local_id = ?',
        whereArgs: [rows.first['local_id']],
      );
    }

    if (isConfirmed(merged)) {
      final convId = merged.conversationId!;
      final bumped = bumpConversation(conv, merged);
      if (bumped != null && !identical(bumped, conv)) {
        await _putConv(db, bumped);
      }
      final s = await _getSynced(db, convId);
      if (s > 0 && merged.seq == s + 1) await _setSynced(db, convId, s);
    }
    return (message: merged, inserted: inserted);
  }

  @override
  Future<ImUpsertResult> upsertMessage(ImMessage message) =>
      _conn.transaction((txn) => _upsert(txn, message));

  @override
  Future<List<ImUpsertResult>> upsertMessages(List<ImMessage> messages) =>
      _conn.transaction(
        (txn) async => [for (final m in messages) await _upsert(txn, m)],
      );

  @override
  Future<ImMessage?> getMessageById(int id) async {
    final rows = await _conn.query(
      'messages',
      where: 'id = ?',
      whereArgs: [id],
    );
    return rows.isEmpty ? null : _msg(rows.first);
  }

  @override
  Future<ImMessage?> getMessageByClientMsgId(
    String from,
    String clientMsgId,
  ) async {
    final rows = await _conn.query(
      'messages',
      where: 'from_id = ? AND client_msg_id = ?',
      whereArgs: [from, clientMsgId],
    );
    return rows.isEmpty ? null : _msg(rows.first);
  }

  @override
  Future<List<ImMessage>> messages(
    int conversationId, {
    int? beforeSeq,
    int? afterSeq,
    int limit = 30,
  }) async {
    if (beforeSeq != null && afterSeq != null) {
      throw ArgumentError('beforeSeq 与 afterSeq 只能传一个');
    }
    if (afterSeq != null) {
      final rows = await _conn.query(
        'messages',
        where: 'conversation_id = ? AND seq IS NOT NULL AND seq > ?',
        whereArgs: [conversationId, afterSeq],
        orderBy: 'seq ASC',
        limit: limit,
      );
      return rows.map(_msg).toList();
    }
    final rows = await _conn.query(
      'messages',
      where: beforeSeq == null
          ? 'conversation_id = ? AND seq IS NOT NULL'
          : 'conversation_id = ? AND seq IS NOT NULL AND seq < ?',
      whereArgs: [conversationId, if (beforeSeq != null) beforeSeq],
      orderBy: 'seq DESC',
      limit: limit,
    );
    return rows.reversed.map(_msg).toList();
  }

  @override
  Future<int> maxLocalSeq(int conversationId) async {
    final rows = await _conn.rawQuery(
      'SELECT COALESCE(MAX(seq), 0) AS n FROM messages WHERE conversation_id = ?',
      [conversationId],
    );
    return rows.first['n'] as int;
  }

  @override
  Future<bool> isContiguous(int conversationId, int fromSeq, int toSeq) async {
    if (fromSeq > toSeq) return true;
    final rows = await _conn.rawQuery(
      'SELECT COUNT(DISTINCT seq) AS n FROM messages '
      'WHERE conversation_id = ? AND seq BETWEEN ? AND ?',
      [conversationId, fromSeq, toSeq],
    );
    return rows.first['n'] == toSeq - fromSeq + 1;
  }

  @override
  Future<List<ImMessage>> unconfirmedMessages(String peerId) async {
    final rows = await _conn.query(
      'messages',
      where: 'seq IS NULL AND from_id = ? AND to_id = ? AND group_id IS NULL',
      whereArgs: [_userId, peerId],
      orderBy: 'local_id',
    );
    return rows.map(_msg).toList();
  }

  @override
  Future<List<ImMessage>> unconfirmedGroupMessages(String groupId) async {
    final rows = await _conn.query(
      'messages',
      where: 'seq IS NULL AND from_id = ? AND lower(group_id) = ?',
      whereArgs: [_userId, groupId.toLowerCase()],
      orderBy: 'local_id',
    );
    return rows.map(_msg).toList();
  }
}
