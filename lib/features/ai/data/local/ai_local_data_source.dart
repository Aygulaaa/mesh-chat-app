import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../../../../core/database/app_database.dart';
import '../../domain/entities/assistant_message.dart';
import '../../domain/entities/metric_event.dart';
import '../../domain/repositories/ai_repositories.dart';
import '../metrics/metrics_report.dart';

/// SQLite storage for the AI Assistant conversation (this phone only).
class AssistantLocalDataSource {
  AssistantLocalDataSource(this._db);

  final AppDatabase _db;
  static const _t = AppDatabase.aiMessagesTable;

  Future<List<AssistantMessage>> all() async {
    final rows = await _db.db.query(_t, orderBy: 'created_at ASC, rowid ASC');
    return rows.map(_fromRow).toList();
  }

  Future<void> upsert(AssistantMessage m) => _db.db.insert(
        _t,
        {
          'id': m.id,
          'role': m.role.index,
          'body': m.text,
          'created_at': m.createdAt.millisecondsSinceEpoch,
          'status': m.status.index,
          'sources': jsonEncode([
            for (final s in m.sources) {'id': s.chunkId, 't': s.title, 's': s.section},
          ]),
          'from_kb': m.fromKnowledgeBase ? 1 : 0,
          'emergency': m.emergency ? 1 : 0,
          'dose_warning': m.doseWarning ? 1 : 0,
          'served_by': m.servedBy,
          'notice': m.notice,
          'error': m.error,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

  Future<void> clear() => _db.db.delete(_t);

  static AssistantMessage _fromRow(Map<String, Object?> r) {
    final sources = <SourceRef>[];
    try {
      for (final s in jsonDecode(r['sources'] as String? ?? '[]') as List) {
        final m = s as Map<String, dynamic>;
        sources.add(SourceRef(
          chunkId: m['id'] as String,
          title: m['t'] as String,
          section: m['s'] as String,
        ));
      }
    } on FormatException {
      // ignore broken rows
    }
    final status = AnswerStatus.values[(r['status'] as int).clamp(0, AnswerStatus.values.length - 1)];
    return AssistantMessage(
      id: r['id'] as String,
      role: AssistantRole.values[r['role'] as int],
      text: r['body'] as String,
      createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int),
      // An answer that was streaming when the app died is shown as stopped.
      status: status == AnswerStatus.streaming ? AnswerStatus.stopped : status,
      sources: sources,
      fromKnowledgeBase: r['from_kb'] == 1,
      emergency: r['emergency'] == 1,
      doseWarning: r['dose_warning'] == 1,
      servedBy: r['served_by'] as String?,
      notice: r['notice'] as String?,
      error: r['error'] as String?,
    );
  }
}

/// Metrics in SQLite, exportable as CSV.
class MetricsRepositoryImpl implements MetricsRepository {
  MetricsRepositoryImpl(this._db);

  final AppDatabase _db;
  static const _t = AppDatabase.aiMetricsTable;

  @override
  Future<void> record(MetricEvent e) => _db.db.insert(_t, {
        'at': e.at.millisecondsSinceEpoch,
        'kind': e.kind.index,
        'model': e.modelId,
        'hops': e.hops,
        'load_ms': e.loadMs,
        'queue_ms': e.queueMs,
        'ttft_ms': e.ttftMs,
        'total_ms': e.totalMs,
        'output_tokens': e.outputTokens,
        'failovers': e.failovers,
        'battery': e.batteryPercent,
        'charging': e.charging ? 1 : 0,
        'ok': e.ok ? 1 : 0,
        'run': e.benchmarkRun,
        'note': e.note,
      });

  @override
  Future<List<MetricEvent>> all() async {
    final rows = await _db.db.query(_t, orderBy: 'at ASC, id ASC');
    return [
      for (final r in rows)
        MetricEvent(
          at: DateTime.fromMillisecondsSinceEpoch(r['at'] as int),
          kind: MetricKind.values[r['kind'] as int],
          modelId: r['model'] as String,
          hops: r['hops'] as int,
          loadMs: r['load_ms'] as int,
          queueMs: r['queue_ms'] as int,
          ttftMs: r['ttft_ms'] as int,
          totalMs: r['total_ms'] as int,
          outputTokens: r['output_tokens'] as int,
          failovers: r['failovers'] as int,
          batteryPercent: r['battery'] as int?,
          charging: r['charging'] == 1,
          ok: r['ok'] == 1,
          benchmarkRun: r['run'] as String?,
          note: r['note'] as String,
        ),
    ];
  }

  @override
  Future<String> exportCsv() async => metricsToCsv(await all());

  @override
  Future<void> clear() => _db.db.delete(_t);
}
