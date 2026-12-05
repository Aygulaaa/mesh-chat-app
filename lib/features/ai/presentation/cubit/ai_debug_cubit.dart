import 'dart:async';
import 'dart:convert';

import 'package:equatable/equatable.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/mesh/mesh_node.dart';
import '../../data/knowledge/knowledge_repository_impl.dart';
import '../../data/metrics/accuracy_eval.dart';
import '../../data/metrics/benchmark_runner.dart';
import '../../data/metrics/metrics_report.dart';
import '../../domain/entities/knowledge.dart';
import '../../domain/entities/metric_event.dart';
import '../../domain/entities/provider.dart';
import '../../domain/repositories/ai_repositories.dart';

class AiDebugState extends Equatable {
  const AiDebugState({
    this.events = const [],
    this.rows = const [],
    this.batteryPer10,
    this.running,
    this.lastRunTable,
    this.lastEvalCsv,
    this.probe = const [],
    this.linkedPeers = const [],
    this.allowlist,
    this.message,
  });

  final List<MetricEvent> events;
  final List<BenchmarkRow> rows;
  final double? batteryPer10;
  final BenchmarkProgress? running;
  final String? lastRunTable;

  /// Every question and answer of the last accuracy test.
  final String? lastEvalCsv;
  final List<RetrievedChunk> probe;
  final List<String> linkedPeers;
  final Set<String>? allowlist;
  final String? message;

  AiDebugState copyWith({
    List<MetricEvent>? events,
    List<BenchmarkRow>? rows,
    double? batteryPer10,
    BenchmarkProgress? running,
    bool clearRunning = false,
    String? lastRunTable,
    String? lastEvalCsv,
    List<RetrievedChunk>? probe,
    List<String>? linkedPeers,
    Set<String>? allowlist,
    bool clearAllowlist = false,
    String? message,
    bool clearMessage = false,
  }) => AiDebugState(
    events: events ?? this.events,
    rows: rows ?? this.rows,
    batteryPer10: batteryPer10 ?? this.batteryPer10,
    running: clearRunning ? null : (running ?? this.running),
    lastRunTable: lastRunTable ?? this.lastRunTable,
    lastEvalCsv: lastEvalCsv ?? this.lastEvalCsv,
    probe: probe ?? this.probe,
    linkedPeers: linkedPeers ?? this.linkedPeers,
    allowlist: clearAllowlist ? null : (allowlist ?? this.allowlist),
    message: clearMessage ? null : (message ?? this.message),
  );

  @override
  List<Object?> get props => [
    events,
    rows,
    batteryPer10,
    running?.done,
    lastRunTable,
    lastEvalCsv,
    probe,
    linkedPeers,
    allowlist,
    message,
  ];
}

/// Metrics, CSV export, benchmark mode, retrieval calibration and the
/// debug topology switch.
class AiDebugCubit extends Cubit<AiDebugState> {
  AiDebugCubit({
    required MetricsRepository metrics,
    required BenchmarkRunner benchmark,
    required KnowledgeRepositoryImpl knowledge,
    required MeshNode node,
  }) : _metrics = metrics,
       _bench = benchmark,
       _kb = knowledge,
       _node = node,
       super(const AiDebugState()) {
    unawaited(refresh());
  }

  final MetricsRepository _metrics;
  final BenchmarkRunner _bench;
  final KnowledgeRepositoryImpl _kb;
  final MeshNode _node;

  Future<void> refresh() async {
    final events = await _metrics.all();
    if (isClosed) return;
    emit(
      AiDebugState(
        events: events,
        rows: benchmarkRows(events),
        batteryPer10: batteryDropPer10(events),
        running: state.running,
        lastRunTable: state.lastRunTable,
        lastEvalCsv: state.lastEvalCsv,
        probe: state.probe,
        linkedPeers: _node.isRunning ? _node.debugAllLinkedPeers : const [],
        allowlist: _node.debugNeighborAllowlist,
      ),
    );
  }

  Future<void> exportCsv() async {
    final csv = await _metrics.exportCsv();
    try {
      final uri = await FilePicker.saveFile(
        fileName: 'mesh_ai_metrics_${DateTime.now().millisecondsSinceEpoch}.csv',
        bytes: Uint8List.fromList(utf8.encode(csv)),
        mimeType: 'text/csv',
      );
      emit(state.copyWith(message: uri == null ? 'Export cancelled' : 'Saved CSV'));
    } catch (e) {
      await Clipboard.setData(ClipboardData(text: csv));
      emit(state.copyWith(message: 'Could not save a file ($e). CSV copied to the clipboard.'));
    }
  }

  Future<void> clearMetrics() async {
    await _metrics.clear();
    await refresh();
  }

  Future<void> runBenchmark({ProviderCapability? provider, int repeats = 2}) async {
    if (state.running != null) return;
    final runId = 'run-${DateTime.now().millisecondsSinceEpoch}';
    emit(state.copyWith(running: const BenchmarkProgress(0, 1)));
    String? lastError;
    await for (final p in _bench.run(runId: runId, provider: provider, repeats: repeats)) {
      lastError = p.lastError ?? lastError;
      if (!isClosed) emit(state.copyWith(running: p));
    }
    final events = await _metrics.all();
    final rows = benchmarkRows(events, run: runId);
    final model = events
        .lastWhere(
          (e) => e.benchmarkRun == runId,
          orElse: () => MetricEvent(at: DateTime.now(), kind: MetricKind.localAnswer, modelId: '?'),
        )
        .modelId;
    if (isClosed) return;
    emit(
      state.copyWith(
        clearRunning: true,
        lastRunTable: benchmarkMarkdown(rows, model: model),
        message: lastError == null ? 'Benchmark finished' : 'Finished with errors: $lastError',
      ),
    );
    await refresh();
  }

  void stopBenchmark() {
    _bench.stop();
    _eval?.stop();
  }

  AccuracyEval? _eval;

  /// Asks the fixed question set on this phone and scores the answers.
  Future<void> runAccuracy() async {
    if (state.running != null) return;
    final eval = _eval = AccuracyEval(answer: _bench.answerLocally);
    emit(state.copyWith(running: const BenchmarkProgress(0, 1)));
    var results = const <EvalResult>[];
    await for (final p in eval.run()) {
      results = p.results;
      if (!isClosed) emit(state.copyWith(running: BenchmarkProgress(p.done, p.total)));
    }
    _eval = null;
    if (isClosed) return;
    final ok = results.where((r) => r.correct).length;
    emit(
      state.copyWith(
        clearRunning: true,
        lastRunTable: evalMarkdown(results, model: _bench.localModelId),
        lastEvalCsv: evalCsv(results),
        message: 'Accuracy: $ok of ${results.length} correct',
      ),
    );
  }

  Future<void> copyTable() async {
    final t = benchmarkMarkdown(state.rows, batteryPer10: state.batteryPer10);
    await Clipboard.setData(ClipboardData(text: t));
    emit(state.copyWith(message: 'Table copied (Markdown)'));
  }

  Future<void> probeRetrieval(String query) async {
    final r = await _kb.probe(query);
    if (!isClosed) emit(state.copyWith(probe: r));
  }

  void toggleAllowed(String nodeId) {
    final current = {...(state.allowlist ?? _node.debugAllLinkedPeers.toSet())};
    if (!current.remove(nodeId)) current.add(nodeId);
    _node.setDebugNeighborAllowlist(current);
    unawaited(refresh());
  }

  void resetTopology() {
    _node.setDebugNeighborAllowlist(null);
    emit(state.copyWith(clearAllowlist: true));
    unawaited(refresh());
  }

  void clearMessage() => emit(state.copyWith(clearMessage: true));
}
