import 'dart:async';

import '../../../../core/constants/ai_constants.dart';
import '../../../../core/mesh/protocol/ai_payloads.dart';
import '../../domain/entities/ai_model_spec.dart';
import '../../domain/entities/inference.dart';
import '../../domain/entities/knowledge.dart';
import '../../domain/entities/metric_event.dart';
import '../../domain/entities/provider.dart';
import '../../domain/repositories/ai_repositories.dart';
import '../../domain/services/ai_services.dart';
import '../assistant/prompt_builder.dart';
import '../knowledge/knowledge_repository_impl.dart';
import '../mesh/remote_inference_client.dart';
import '../scheduler/inference_scheduler.dart';

/// Records metric events, tagging them with the running benchmark (if any).
class MetricsSink {
  MetricsSink(this._repo);

  final MetricsRepository _repo;

  /// Set while a benchmark runs; every event recorded meanwhile carries it.
  String? run;

  void call(MetricEvent e) {
    final r = run;
    unawaited(_repo.record(r == null ? e : e.withRun(r)));
  }
}

class BenchmarkProgress {
  const BenchmarkProgress(this.done, this.total, {this.lastError});
  final int done;
  final int total;
  final String? lastError;
}

/// Runs the fixed prompts in [AiConstants.benchmarkPrompts] on this phone or
/// through a chosen nearby phone, so the README table compares like with
/// like (same prompts, same model, 0 / 1 / 2 / 3 hops).
class BenchmarkRunner {
  BenchmarkRunner({
    required InferenceScheduler scheduler,
    required KnowledgeRepositoryImpl knowledge,
    required RemoteInferenceClient remote,
    required MetricsSink sink,
    required DeviceProbe device,
    required AiModelSpec? Function() localModel,
    PromptBuilder prompts = const PromptBuilder(),
  }) : _scheduler = scheduler,
       _kb = knowledge,
       _remote = remote,
       _sink = sink,
       _device = device,
       _localModel = localModel,
       _prompts = prompts;

  final InferenceScheduler _scheduler;
  final KnowledgeRepositoryImpl _kb;
  final RemoteInferenceClient _remote;
  final MetricsSink _sink;
  final DeviceProbe _device;
  final AiModelSpec? Function() _localModel;
  final PromptBuilder _prompts;
  bool _stop = false;

  void stop() => _stop = true;

  /// Id of the model on this phone, `null` if none is installed.
  String? get localModelId => _localModel()?.id;

  /// The on-device model's full reply, for the accuracy test. Records no
  /// metric: the benchmark measures speed, the accuracy test correctness.
  Future<String> answerLocally(String question, {required bool useKnowledge}) async {
    final spec = _localModel();
    if (spec == null) throw StateError('No local model');
    final chunks = useKnowledge ? [for (final r in await _kb.retrieve(question)) r.chunk] : const <KnowledgeChunk>[];
    final built = _prompts.local(
      question: question,
      chunks: chunks,
      history: const [],
      contextTokens: spec.contextTokens,
    );
    final out = StringBuffer();
    String? failure;
    await for (final e in _scheduler.submit(built.prompt).events) {
      if (e is GenerationDelta) out.write(e.text);
      if (e is GenerationFailed) failure = e.reason;
    }
    if (failure != null) throw Exception(failure);
    return out.toString();
  }

  /// [provider] `null` = run on this phone. Returns the run id.
  Stream<BenchmarkProgress> run({required String runId, ProviderCapability? provider, int repeats = 2}) async* {
    _stop = false;
    final prompts = [for (var r = 0; r < repeats; r++) ...AiConstants.benchmarkPrompts];
    _sink.run = runId;
    try {
      for (var i = 0; i < prompts.length; i++) {
        if (_stop) break;
        String? error;
        try {
          if (provider == null) {
            await _local(prompts[i]);
          } else {
            error = await _viaMesh(prompts[i], provider);
          }
        } catch (e) {
          error = '$e';
        }
        yield BenchmarkProgress(i + 1, prompts.length, lastError: error);
      }
    } finally {
      _sink.run = null;
    }
  }

  Future<void> _local(String q) async {
    final spec = _localModel();
    if (spec == null) throw StateError('No local model');
    final chunks = [for (final r in await _kb.retrieve(q)) r.chunk];
    final built = _prompts.local(question: q, chunks: chunks, history: const [], contextTokens: spec.contextTokens);
    final battery = await _device.battery();
    final started = DateTime.now();
    DateTime? first;
    InferenceStats? stats;
    String? failure;
    await for (final e in _scheduler.submit(built.prompt).events) {
      switch (e) {
        case GenerationDelta():
          first ??= DateTime.now();
        case GenerationDone(stats: final s):
          stats = s;
        case GenerationFailed(:final reason):
          failure = reason;
        case GenerationStarted():
          break;
      }
    }
    final end = DateTime.now();
    _sink(
      MetricEvent(
        at: end,
        kind: MetricKind.localAnswer,
        modelId: spec.id,
        loadMs: stats?.loadMs ?? 0,
        queueMs: stats?.queueMs ?? 0,
        ttftMs: (first ?? end).difference(started).inMilliseconds,
        totalMs: end.difference(started).inMilliseconds,
        outputTokens: stats?.outputTokens ?? 0,
        batteryPercent: battery.percent,
        charging: battery.charging,
        ok: failure == null,
        note: failure == null ? '' : 'failed',
      ),
    );
    if (failure != null) throw Exception(failure);
  }

  /// The client records the remote metric itself (tagged by the sink).
  Future<String?> _viaMesh(String q, ProviderCapability p) async {
    final request = AiRequest(
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
      maxTokens: AiConstants.maxAnswerTokens,
      hopLimit: AiConstants.defaultHopLimit,
      prompt: q,
      ragMode: p.canRetrieve ? AiRagMode.providerRetrieves : AiRagMode.none,
    );
    String? error;
    await for (final e in _remote.ask(request, first: p, needsRetrieval: p.canRetrieve)) {
      if (e is RemoteFailed) error = e.reason;
    }
    if (error != null) {
      _sink(
        MetricEvent(
          at: DateTime.now(),
          kind: MetricKind.remoteAnswer,
          modelId: p.modelId,
          hops: p.hops,
          ok: false,
          note: 'failed',
        ),
      );
    }
    return error;
  }
}
