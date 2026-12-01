import 'dart:async';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// Local SQLite storage. Everything is stored on the phone only — there is no
/// server in this app.
///
/// sqflite has no reactive queries, so [changes] is a tiny notifier: data
/// sources call [notify] after writes and watchers re-query.
class AppDatabase {
  AppDatabase._(this.db);

  final Database db;
  final _changes = StreamController<String>.broadcast();

  static const contactsTable = 'contacts';
  static const messagesTable = 'messages';
  static const attachmentsTable = 'attachments';
  static const readReceiptsTable = 'read_receipts';
  static const aiMessagesTable = 'ai_messages';
  static const aiMetricsTable = 'ai_metrics';

  static const int schemaVersion = 4;

  /// Emits the table name after every write to it.
  Stream<String> get changes => _changes.stream;

  void notify(String table) => _changes.add(table);

  static Future<AppDatabase> open({String name = 'mesh_chat.db'}) async {
    final path = p.join(await getDatabasesPath(), name);
    final db = await openDatabase(
      path,
      version: schemaVersion,
      onCreate: (db, version) async {
        await _createV1(db);
        await _migrateToV2(db);
        await _migrateToV3(db);
        await _migrateToV4(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) await _migrateToV2(db);
        if (oldVersion < 3) await _migrateToV3(db);
        if (oldVersion < 4) await _migrateToV4(db);
      },
    );
    return AppDatabase._(db);
  }

  static Future<void> _createV1(Database db) async {
    await db.execute('''
      CREATE TABLE $contactsTable (
        id            TEXT PRIMARY KEY,
        public_key    BLOB NOT NULL,
        display_name  TEXT NOT NULL,
        verified      INTEGER NOT NULL DEFAULT 0,
        last_seen     INTEGER,
        created_at    INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE $messagesTable (
        id           TEXT PRIMARY KEY,
        contact_id   TEXT NOT NULL,
        outgoing     INTEGER NOT NULL,
        body         TEXT NOT NULL,
        timestamp    INTEGER NOT NULL,
        status       INTEGER NOT NULL,
        wire         BLOB
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_messages_contact ON $messagesTable '
      '(contact_id, timestamp)',
    );
    await db.execute(
      'CREATE INDEX idx_messages_status ON $messagesTable (outgoing, status)',
    );
  }

  /// v2: stickers, attachments, read receipts (local).
  static Future<void> _migrateToV2(Database db) async {
    await db.execute(
      'ALTER TABLE $messagesTable ADD COLUMN kind INTEGER NOT NULL DEFAULT 0',
    );
    await db.execute('ALTER TABLE $messagesTable ADD COLUMN sticker_pack TEXT');
    await db.execute('ALTER TABLE $messagesTable ADD COLUMN sticker_id TEXT');
    await db.execute('ALTER TABLE $messagesTable ADD COLUMN sticker_emoji TEXT');
    await db.execute('ALTER TABLE $messagesTable ADD COLUMN transfer_id TEXT');
    await db.execute(
      'ALTER TABLE $messagesTable ADD COLUMN is_read INTEGER NOT NULL DEFAULT 1',
    );
    await db.execute('''
      CREATE TABLE $attachmentsTable (
        transfer_id    TEXT PRIMARY KEY,
        message_id     TEXT NOT NULL,
        contact_id     TEXT NOT NULL,
        outgoing       INTEGER NOT NULL,
        kind           INTEGER NOT NULL,
        mime           TEXT NOT NULL,
        file_name      TEXT NOT NULL,
        size           INTEGER NOT NULL,
        chunk_size     INTEGER NOT NULL,
        chunk_count    INTEGER NOT NULL,
        sha256         BLOB NOT NULL,
        local_path     TEXT NOT NULL,
        status         INTEGER NOT NULL,
        done_count     INTEGER NOT NULL DEFAULT 0,
        bitmap         BLOB,
        duration_ms    INTEGER NOT NULL DEFAULT 0,
        width          INTEGER NOT NULL DEFAULT 0,
        height         INTEGER NOT NULL DEFAULT 0,
        thumbnail      BLOB,
        waveform       BLOB,
        created_at     INTEGER NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_attachments_status ON $attachmentsTable (status)',
    );
    await db.execute(
      'CREATE INDEX idx_messages_unread ON $messagesTable '
      '(contact_id, outgoing, is_read)',
    );
  }

  /// v3: read receipts over the mesh.
  ///
  /// `messages.receipt_state` (incoming messages only):
  ///  * 0 unread
  ///  * 1 read on this phone, receipt not sent yet
  ///  * 2 receipt in flight (`receipt_id` → [readReceiptsTable])
  ///  * 3 receipt confirmed by the sender (or not needed)
  ///
  /// [readReceiptsTable] is the outbox of encrypted receipts waiting for the
  /// sender's ACK, retried like messages.
  static Future<void> _migrateToV3(Database db) async {
    await db.execute(
      'ALTER TABLE $messagesTable '
      'ADD COLUMN receipt_state INTEGER NOT NULL DEFAULT 0',
    );
    await db.execute('ALTER TABLE $messagesTable ADD COLUMN receipt_id TEXT');
    // History from before this version never gets receipts.
    await db.execute('UPDATE $messagesTable SET receipt_state = 3');
    await db.execute(
      'CREATE INDEX idx_messages_receipt ON $messagesTable '
      '(contact_id, outgoing, receipt_state)',
    );
    await db.execute('''
      CREATE TABLE $readReceiptsTable (
        id          TEXT PRIMARY KEY,
        contact_id  TEXT NOT NULL,
        wire        BLOB NOT NULL,
        created_at  INTEGER NOT NULL
      )
    ''');
  }

  /// v4: on-device AI. Both tables only ever hold data from this phone:
  /// the AI Assistant conversation (never shared) and performance metrics
  /// (sizes and timings, no question or answer text). Unused while AI is off.
  static Future<void> _migrateToV4(Database db) async {
    await db.execute('''
      CREATE TABLE $aiMessagesTable (
        id           TEXT PRIMARY KEY,
        role         INTEGER NOT NULL,
        body         TEXT NOT NULL,
        created_at   INTEGER NOT NULL,
        status       INTEGER NOT NULL,
        sources      TEXT,
        from_kb      INTEGER NOT NULL DEFAULT 0,
        emergency    INTEGER NOT NULL DEFAULT 0,
        dose_warning INTEGER NOT NULL DEFAULT 0,
        served_by    TEXT,
        notice       TEXT,
        error        TEXT
      )
    ''');
    await db.execute('''
      CREATE TABLE $aiMetricsTable (
        id            INTEGER PRIMARY KEY AUTOINCREMENT,
        at            INTEGER NOT NULL,
        kind          INTEGER NOT NULL,
        model         TEXT NOT NULL,
        hops          INTEGER NOT NULL,
        load_ms       INTEGER NOT NULL,
        queue_ms      INTEGER NOT NULL,
        ttft_ms       INTEGER NOT NULL,
        total_ms      INTEGER NOT NULL,
        output_tokens INTEGER NOT NULL,
        failovers     INTEGER NOT NULL,
        battery       INTEGER,
        charging      INTEGER NOT NULL,
        ok            INTEGER NOT NULL,
        run           TEXT,
        note          TEXT NOT NULL
      )
    ''');
  }
}
