import 'package:sqflite/sqflite.dart';

import '../../../../core/database/app_database.dart';
import '../../domain/entities/contact.dart';
import '../models/contact_model.dart';

class ContactLocalDataSource {
  ContactLocalDataSource(this._db);

  final AppDatabase _db;
  static const _table = AppDatabase.contactsTable;

  Future<Contact?> getById(String id) async {
    final rows = await _db.db.query(_table, where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : ContactModel.fromRow(rows.first);
  }

  Future<List<Contact>> getAll() async {
    final rows = await _db.db.query(
      _table,
      orderBy: 'verified DESC, COALESCE(last_seen, created_at) DESC',
    );
    return rows.map(ContactModel.fromRow).toList();
  }

  /// Update-then-insert (keeps `created_at`; works on old Android SQLite
  /// versions that lack `ON CONFLICT DO UPDATE`).
  Future<void> upsert(Contact contact) async {
    await _db.db.transaction((txn) async {
      final row = ContactModel.toRow(contact)..remove('created_at');
      final updated = await txn.update(
        _table,
        row,
        where: 'id = ?',
        whereArgs: [contact.id],
      );
      if (updated == 0) {
        await txn.insert(
          _table,
          ContactModel.toRow(contact),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
    });
    _db.notify(_table);
  }

  /// Emits the full list now and after every change.
  Stream<List<Contact>> watchAll() async* {
    yield await getAll();
    await for (final table in _db.changes) {
      if (table == _table) yield await getAll();
    }
  }
}
