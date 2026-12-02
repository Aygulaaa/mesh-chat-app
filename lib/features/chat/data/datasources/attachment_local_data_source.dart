import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';

import '../../../../core/database/app_database.dart';
import '../../domain/entities/chat_message.dart';
import '../models/attachment_record.dart';

class AttachmentLocalDataSource {
  AttachmentLocalDataSource(this._db, {required String mediaDir})
      : _mediaDir = mediaDir;

  final AppDatabase _db;
  final String _mediaDir;

  AttachmentRecord _fromRow(Map<String, Object?> r) =>
      AttachmentRecord.fromRow(r, mediaDir: _mediaDir);
  static const _table = AppDatabase.attachmentsTable;

  Future<void> insert(AttachmentRecord r) async {
    await _db.db.insert(
      _table,
      r.toRow(),
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    _notify();
  }

  Future<AttachmentRecord?> get(String transferId) async {
    final rows = await _db.db
        .query(_table, where: 'transfer_id = ?', whereArgs: [transferId]);
    return rows.isEmpty ? null : _fromRow(rows.first);
  }

  Future<AttachmentRecord?> byMessageId(String messageId) async {
    final rows = await _db.db
        .query(_table, where: 'message_id = ?', whereArgs: [messageId]);
    return rows.isEmpty ? null : _fromRow(rows.first);
  }

  /// Transfers that still need work after an app restart.
  Future<List<AttachmentRecord>> unfinished({required bool outgoing}) async {
    final rows = await _db.db.query(
      _table,
      where: 'outgoing = ? AND status IN (?, ?)',
      whereArgs: [
        outgoing ? 1 : 0,
        AttachmentStatus.uploading.index,
        AttachmentStatus.receiving.index,
      ],
    );
    return rows.map(_fromRow).toList();
  }

  /// Persists progress (status, counter, bitmap).
  Future<void> saveProgress(AttachmentRecord r) async {
    await _db.db.update(
      _table,
      {
        'status': r.status.index,
        'done_count': r.doneCount,
        'bitmap': r.bitmap,
      },
      where: 'transfer_id = ?',
      whereArgs: [r.transferId],
    );
    _notify();
  }

  /// Replaces the tiny manifest preview with a sharper one made locally.
  Future<void> saveThumbnail(String transferId, Uint8List thumbnail) async {
    await _db.db.update(
      _table,
      {'thumbnail': thumbnail},
      where: 'transfer_id = ?',
      whereArgs: [transferId],
    );
    _notify();
  }

  Future<void> markCompleteByMessage(String messageId) async {
    final n = await _db.db.update(
      _table,
      {'status': AttachmentStatus.complete.index},
      where: 'message_id = ? AND outgoing = 1',
      whereArgs: [messageId],
    );
    if (n > 0) _notify();
  }

  /// Attachment rows also change how messages render, so watchers of the
  /// messages table must refresh too.
  void _notify() {
    _db.notify(_table);
    _db.notify(AppDatabase.messagesTable);
  }
}
