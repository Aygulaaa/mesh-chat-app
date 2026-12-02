import 'dart:async';
import 'dart:typed_data';

import '../../../../core/database/app_database.dart';
import '../../domain/entities/chat_message.dart';
import '../models/chat_message_model.dart';

/// An outgoing message that still waits for its ACK, with the encrypted
/// packet bytes so it can be retransmitted as-is (same id, same ciphertext).
class PendingOutgoing {
  const PendingOutgoing(this.message, this.wire);
  final ChatMessage message;
  final Uint8List wire;
}

/// An encrypted read receipt waiting for the sender's ACK.
class PendingReceipt {
  const PendingReceipt(this.id, this.contactId, this.wire, this.createdAt);
  final String id;
  final String contactId;
  final Uint8List wire;
  final DateTime createdAt;
}

/// `messages.receipt_state` values (see `AppDatabase._migrateToV3`).
abstract final class ReceiptState {
  static const int unread = 0;
  static const int pending = 1;
  static const int inFlight = 2;
  static const int done = 3;
}

class MessageLocalDataSource {
  MessageLocalDataSource(this._db, {required String mediaDir})
      : _mediaDir = mediaDir;

  final AppDatabase _db;
  final String _mediaDir;

  ChatMessage _fromRow(Map<String, Object?> r) =>
      ChatMessageModel.fromRow(r, mediaDir: _mediaDir);
  static const _table = AppDatabase.messagesTable;
  static const _att = AppDatabase.attachmentsTable;
  static const _receipts = AppDatabase.readReceiptsTable;

  static const _attachmentColumns = [
    'transfer_id', 'message_id', 'contact_id', 'outgoing', 'kind', 'mime',
    'file_name', 'size', 'chunk_size', 'chunk_count', 'sha256', 'local_path',
    'status', 'done_count', 'duration_ms', 'width', 'height', 'thumbnail',
    'waveform', 'created_at',
  ];

  /// `SELECT m.*, a.x AS a_x ...` — messages with their attachment, if any.
  static final String _select = 'SELECT m.id, m.contact_id, m.outgoing, '
      'm.body, m.timestamp, m.status, m.kind, m.sticker_pack, m.sticker_id, '
      'm.sticker_emoji, m.is_read, '
      '${_attachmentColumns.map((c) => 'a.$c AS ${ChatMessageModel.attachmentPrefix}$c').join(', ')} '
      'FROM $_table m LEFT JOIN $_att a ON a.transfer_id = m.transfer_id';

  Future<void> insertOutgoing(
    ChatMessage m,
    Uint8List wire, {
    String? transferId,
  }) async {
    await _db.db.insert(
      _table,
      ChatMessageModel.toRow(m, wire: wire, transferId: transferId),
    );
    _db.notify(_table);
  }

  /// Returns `false` if the message was already stored (duplicate delivery).
  Future<bool> insertIncomingIfAbsent(ChatMessage m, {String? transferId}) async {
    final inserted = await _db.db.transaction((txn) async {
      final existing = await txn.query(
        _table,
        columns: ['id'],
        where: 'id = ?',
        whereArgs: [m.id],
      );
      if (existing.isNotEmpty) return false;
      await txn.insert(
        _table,
        ChatMessageModel.toRow(m, transferId: transferId),
      );
      return true;
    });
    if (inserted) _db.notify(_table);
    return inserted;
  }

  Future<bool> exists(String id) async {
    final rows = await _db.db
        .query(_table, columns: ['id'], where: 'id = ?', whereArgs: [id]);
    return rows.isNotEmpty;
  }

  /// queued → sent (never downgrades a delivered message).
  Future<void> markSent(String id) => _update(
        'UPDATE $_table SET status = ? WHERE id = ? AND status = ?',
        [MessageStatus.sent.index, id, MessageStatus.queued.index],
      );

  /// Only accepts an ACK from the contact the message was sent to, and
  /// never downgrades (a late ACK must not turn "read" back into
  /// "delivered"). Returns true if a message changed.
  Future<bool> markDelivered(String id, {required String fromContactId}) =>
      _update(
        'UPDATE $_table SET status = ?, wire = NULL '
        'WHERE id = ? AND contact_id = ? AND outgoing = 1 '
        'AND status IN (?, ?, ?)',
        [
          MessageStatus.delivered.index,
          id,
          fromContactId,
          MessageStatus.queued.index,
          MessageStatus.sent.index,
          MessageStatus.failed.index,
        ],
      );

  /// The recipient read [ids]. Read implies delivered, so this also
  /// completes messages whose delivery ACK got lost.
  ///
  /// Returns the ids that were not marked delivered before (their file
  /// transfers, if any, are now finished too).
  Future<List<String>> markReadByPeer(
    List<String> ids, {
    required String fromContactId,
  }) async {
    if (ids.isEmpty) return const [];
    final marks = List.filled(ids.length, '?').join(', ');
    final upgradable = [
      MessageStatus.queued.index,
      MessageStatus.sent.index,
      MessageStatus.failed.index,
      MessageStatus.delivered.index,
    ];
    final notDelivered = await _db.db.transaction((txn) async {
      final rows = await txn.rawQuery(
        'SELECT id, status FROM $_table '
        'WHERE id IN ($marks) AND contact_id = ? AND outgoing = 1 '
        'AND status IN (?, ?, ?, ?)',
        [...ids, fromContactId, ...upgradable],
      );
      if (rows.isEmpty) return null;
      await txn.rawUpdate(
        'UPDATE $_table SET status = ?, wire = NULL '
        'WHERE id IN (${List.filled(rows.length, '?').join(', ')})',
        [MessageStatus.read.index, ...rows.map((r) => r['id'])],
      );
      return [
        for (final r in rows)
          if (r['status'] != MessageStatus.delivered.index) r['id']! as String,
      ];
    });
    if (notDelivered == null) return const [];
    _db.notify(_table);
    return notDelivered;
  }

  Future<void> markFailedOlderThan(DateTime cutoff) => _update(
        'UPDATE $_table SET status = ?, wire = NULL '
        'WHERE outgoing = 1 AND status IN (?, ?) AND timestamp < ?',
        [
          MessageStatus.failed.index,
          MessageStatus.queued.index,
          MessageStatus.sent.index,
          cutoff.millisecondsSinceEpoch,
        ],
      );

  /// The user saw the conversation: clears the unread badge and queues a
  /// read receipt for every newly read message. Returns true if anything
  /// was unread.
  Future<bool> markRead(String contactId) => _update(
        'UPDATE $_table SET is_read = 1, '
        'receipt_state = MAX(receipt_state, ${ReceiptState.pending}) '
        'WHERE contact_id = ? AND outgoing = 0 AND is_read = 0',
        [contactId],
      );

  // ------------------------------------------------------------ read receipts
  // Receipt bookkeeping never changes what the UI shows, so these writes do
  // not notify watchers (saves a re-query per receipt).

  /// Read messages from [contactId] that still need a receipt. Attachments
  /// only qualify once the whole file is here: "read" implies "delivered",
  /// and the sender stops uploading when it sees it.
  Future<List<String>> receiptCandidates(String contactId) async {
    final rows = await _db.db.rawQuery(
      'SELECT m.id FROM $_table m '
      'LEFT JOIN $_att a ON a.transfer_id = m.transfer_id '
      'WHERE m.contact_id = ? AND m.outgoing = 0 AND m.receipt_state = ? '
      'AND (m.transfer_id IS NULL OR a.status = ?) '
      'ORDER BY m.timestamp ASC',
      [contactId, ReceiptState.pending, AttachmentStatus.complete.index],
    );
    return [for (final r in rows) r['id']! as String];
  }

  /// Contacts with read messages whose receipt has not been sent yet
  /// (e.g. the app was closed before it could be sent).
  Future<List<String>> contactsAwaitingReceipts() async {
    final rows = await _db.db.rawQuery(
      'SELECT DISTINCT contact_id FROM $_table '
      'WHERE outgoing = 0 AND receipt_state = ?',
      [ReceiptState.pending],
    );
    return [for (final r in rows) r['contact_id']! as String];
  }

  Future<void> queueReceipt({
    required String receiptId,
    required String contactId,
    required Uint8List wire,
    required List<String> messageIds,
  }) =>
      _db.db.transaction((txn) async {
        await txn.insert(_receipts, {
          'id': receiptId,
          'contact_id': contactId,
          'wire': wire,
          'created_at': DateTime.now().millisecondsSinceEpoch,
        });
        await txn.rawUpdate(
          'UPDATE $_table SET receipt_state = ?, receipt_id = ? '
          'WHERE id IN (${List.filled(messageIds.length, '?').join(', ')})',
          [ReceiptState.inFlight, receiptId, ...messageIds],
        );
      });

  Future<List<PendingReceipt>> pendingReceipts() async {
    final rows = await _db.db.query(_receipts, orderBy: 'created_at ASC');
    return [
      for (final r in rows)
        PendingReceipt(
          r['id']! as String,
          r['contact_id']! as String,
          Uint8List.fromList(r['wire']! as List<int>),
          DateTime.fromMillisecondsSinceEpoch(r['created_at']! as int),
        ),
    ];
  }

  /// The sender ACKed receipt [receiptId]. Returns false if it is not one of
  /// ours (or was already confirmed).
  Future<bool> confirmReceipt(String receiptId, {required String fromContactId}) =>
      _db.db.transaction((txn) async {
        final n = await txn.delete(
          _receipts,
          where: 'id = ? AND contact_id = ?',
          whereArgs: [receiptId, fromContactId],
        );
        if (n == 0) return false;
        await txn.rawUpdate(
          'UPDATE $_table SET receipt_state = ?, receipt_id = NULL '
          'WHERE receipt_id = ?',
          [ReceiptState.done, receiptId],
        );
        return true;
      });

  /// Receipts older than [cutoff] would be dropped by every relay as too
  /// old. Discards them and puts their messages back to "pending", so a
  /// fresh receipt is built. Returns the affected contacts.
  Future<Set<String>> expireReceiptsOlderThan(DateTime cutoff) =>
      _db.db.transaction((txn) async {
        final old = await txn.query(
          _receipts,
          columns: ['id', 'contact_id'],
          where: 'created_at < ?',
          whereArgs: [cutoff.millisecondsSinceEpoch],
        );
        for (final r in old) {
          await txn.rawUpdate(
            'UPDATE $_table SET receipt_state = ?, receipt_id = NULL '
            'WHERE receipt_id = ?',
            [ReceiptState.pending, r['id']],
          );
          await txn.delete(_receipts, where: 'id = ?', whereArgs: [r['id']]);
        }
        return {for (final r in old) r['contact_id']! as String};
      });

  /// True if there is anything to retransmit (cheap check for the retry
  /// timer, so an idle phone does no real work).
  Future<bool> hasPendingOutbox() async {
    final rows = await _db.db.rawQuery(
      'SELECT EXISTS(SELECT 1 FROM $_table '
      '  WHERE outgoing = 1 AND status IN (?, ?) AND wire IS NOT NULL) '
      'OR EXISTS(SELECT 1 FROM $_receipts) AS pending',
      [MessageStatus.queued.index, MessageStatus.sent.index],
    );
    return (rows.first['pending'] as int? ?? 0) == 1;
  }

  Future<List<PendingOutgoing>> pendingOutgoing() async {
    final rows = await _db.db.query(
      _table,
      where: 'outgoing = 1 AND status IN (?, ?) AND wire IS NOT NULL',
      whereArgs: [MessageStatus.queued.index, MessageStatus.sent.index],
      orderBy: 'timestamp ASC',
    );
    return rows
        .map((r) => PendingOutgoing(
              _fromRow(r),
              Uint8List.fromList(r['wire']! as List<int>),
            ))
        .toList();
  }

  Future<List<ChatMessage>> conversation(String contactId) async {
    final rows = await _db.db.rawQuery(
      '$_select WHERE m.contact_id = ? ORDER BY m.timestamp ASC',
      [contactId],
    );
    return rows.map(_fromRow).toList();
  }

  Future<List<ConversationSummary>> summaries() async {
    final last = await _db.db.rawQuery(
      '$_select WHERE m.rowid IN ('
      '  SELECT rowid FROM $_table m2 WHERE m2.timestamp = ('
      '    SELECT MAX(timestamp) FROM $_table m3 '
      '    WHERE m3.contact_id = m2.contact_id) '
      '  GROUP BY m2.contact_id'
      ')',
    );
    final unreadRows = await _db.db.rawQuery(
      'SELECT contact_id, COUNT(*) AS n FROM $_table '
      'WHERE outgoing = 0 AND is_read = 0 GROUP BY contact_id',
    );
    final unread = {
      for (final r in unreadRows) r['contact_id']! as String: r['n']! as int,
    };
    return [
      for (final r in last)
        ConversationSummary(
          contactId: r['contact_id']! as String,
          lastMessage: _fromRow(r),
          unreadCount: unread[r['contact_id']] ?? 0,
        ),
    ];
  }

  Stream<List<ChatMessage>> watchConversation(String contactId) =>
      _watch(() => conversation(contactId));

  Stream<List<ConversationSummary>> watchSummaries() => _watch(summaries);

  /// Re-runs [query] after writes, coalescing bursts (file transfers write
  /// often) into at most one query per 150 ms.
  Stream<T> _watch<T>(Future<T> Function() query) {
    late StreamController<T> ctrl;
    StreamSubscription<String>? sub;
    Timer? debounce;
    ctrl = StreamController<T>(
      onListen: () async {
        ctrl.add(await query());
        sub = _db.changes.where((t) => t == _table).listen((_) {
          if (debounce?.isActive ?? false) return;
          debounce = Timer(const Duration(milliseconds: 150), () async {
            if (!ctrl.isClosed) ctrl.add(await query());
          });
        });
      },
      onCancel: () async {
        debounce?.cancel();
        await sub?.cancel();
      },
    );
    return ctrl.stream;
  }

  Future<bool> _update(String sql, List<Object?> args) async {
    final n = await _db.db.rawUpdate(sql, args);
    if (n > 0) _db.notify(_table);
    return n > 0;
  }
}
