import 'package:equatable/equatable.dart';

enum MetricKind {
  /// This phone answered its own question.
  localAnswer,

  /// A nearby phone answered our question.
  remoteAnswer,

  /// We answered a nearby phone's question (provider side).
  providerJob,

  /// Model loaded into memory.
  modelLoad,

  /// The requester switched provider mid-answer.
  failover,
}

/// One measurement. Never contains question or answer text: only sizes and
/// timings (privacy invariant, docs/ai/PLAN.md §0).
class MetricEvent extends Equatable {
  const MetricEvent({
    required this.at,
    required this.kind,
    required this.modelId,
    this.hops = 0,
    this.loadMs = 0,
    this.queueMs = 0,
    this.ttftMs = 0,
    this.totalMs = 0,
    this.outputTokens = 0,
    this.failovers = 0,
    this.batteryPercent,
    this.charging = false,
    this.ok = true,
    this.benchmarkRun,
    this.note = '',
  });

  final DateTime at;
  final MetricKind kind;
  final String modelId;
  final int hops;
  final int loadMs;
  final int queueMs;
  final int ttftMs;
  final int totalMs;
  final int outputTokens;
  final int failovers;
  final int? batteryPercent;
  final bool charging;
  final bool ok;

  /// Set for runs started from benchmark mode (groups rows in the table).
  final String? benchmarkRun;

  /// Short machine-readable reason (e.g. failover cause). No user content.
  final String note;

  MetricEvent withRun(String run) => MetricEvent(
        at: at,
        kind: kind,
        modelId: modelId,
        hops: hops,
        loadMs: loadMs,
        queueMs: queueMs,
        ttftMs: ttftMs,
        totalMs: totalMs,
        outputTokens: outputTokens,
        failovers: failovers,
        batteryPercent: batteryPercent,
        charging: charging,
        ok: ok,
        benchmarkRun: run,
        note: note,
      );

  /// Generation speed. Uses the whole answer time minus time to first token.
  double get tokensPerSecond {
    final genMs = totalMs - ttftMs;
    return genMs <= 0 || outputTokens == 0 ? 0 : outputTokens * 1000 / genMs;
  }

  @override
  List<Object?> get props => [at, kind, modelId, hops, ttftMs, totalMs, ok, note];
}
