import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:uuid/uuid.dart';

import '../../../../core/constants/ai_constants.dart';
import '../../../../core/mesh/protocol/ai_payloads.dart';
import '../../../../core/utils/bytes.dart';
import '../../domain/entities/ai_model_spec.dart';
import '../../domain/entities/assistant_message.dart';
import '../../domain/entities/inference.dart';
import '../../domain/entities/knowledge.dart';
import '../../domain/entities/metric_event.dart';
import '../../domain/entities/provider.dart';
import '../../domain/repositories/ai_repositories.dart';
import '../../domain/safety/safety.dart';
import '../../domain/services/ai_services.dart';
import '../knowledge/knowledge_repository_impl.dart';
import '../local/ai_local_data_source.dart';
import '../metrics/benchmark_runner.dart';
import '../mesh/remote_inference_client.dart';
import '../scheduler/inference_scheduler.dart';
import 'prompt_builder.dart';

/// The AI Assistant conversation.
///
/// A question is answered **locally** when this phone has a model, or —
/// if the user opted in and confirmed the provider — by a **nearby phone**.
/// Either way the answer streams into the same conversation, with sources,
/// the emergency banner flag and the dose warning computed here (not by the
/// model).
class AssistantRepositoryImpl implements AssistantRepository {
  AssistantRepositoryImpl({
    required AssistantLocalDataSource local,
    required InferenceScheduler scheduler,
    required InferenceEngine engine,
    required KnowledgeRepositoryImpl knowledge,
    required AiSettingsRepository settings,
    required RemoteInferenceClient remote,
    required MetricsSink metrics,
    required DeviceProbe device,
    required AiModelSpec? Function() localModel,
    PromptBuilder prompts = const PromptBuilder(),
    DateTime Function()? clock,
  })  : _local = local,
        _scheduler = scheduler,
        _engine = engine,
        _kb = knowledge,
        _settings = settings,
        _remote = remote,
        _metrics = metrics,
        _device = device,
        _localModel = localModel,
        _prompts = prompts,
        _now = clock ?? DateTime.now;

  final AssistantLocalDataSource _local;
  final InferenceScheduler _scheduler;
  final InferenceEngine _engine;
  final KnowledgeRepositoryImpl _kb;
  final AiSettingsRepository _settings;
  final RemoteInferenceClient _remote;
  final MetricsSink _metrics;
  final DeviceProbe _device;
  final AiModelSpec? Function() _localModel;
  final PromptBuilder _prompts;
  final DateTime Function() _now;
  static const _uuid = Uuid();

  List<AssistantMessage>? _messages;
  final _changes = StreamController<List<AssistantMessage>>.broadcast();
  InferenceJob? _job;
  String? _remoteRequestId;

  @override
  Stream<List<AssistantMessage>> watchMessages() async* {
    yield await _load();
    yield* _changes.stream;
  }

  Future<List<AssistantMessage>> _load() async =>
      _messages ??= await _local.all();

  void _emit() {
    if (!_changes.isClosed) _changes.add(List.unmodifiable(_messages!));
  }

  void _put(AssistantMessage m) {
    final list = _messages!;
    final i = list.indexWhere((x) => x.id == m.id);
    if (i < 0) {
      list.add(m);
    } else {
      list[i] = m;
    }
    _emit();
  }

  // --------------------------------------------------------------- planning

  @override
  Future<AnswerPlan> plan() async {
    final s = _settings.current;
    if (!s.enabled) return const CannotAnswer('The AI assistant is switched off.');
    if (_localModel() != null) return const AnswerLocally();
    if (s.useNearbyAi) {
      final p = _remote.bestProvider(needsRetrieval: !_kb.current.canRetrieve);
      if (p != null) return AnswerRemotely(p);
      return const CannotAnswer(
        'No nearby phone shares its AI right now. Ask someone nearby to turn on '
        '"Share my AI with nearby devices", or import a model on this phone.',
      );
    }
    return const CannotAnswer(
      'No AI model on this phone yet. Import one in AI settings, or turn on '
      '"Use AI from nearby phones".',
    );
  }

  // ----------------------------------------------------------------- asking

  @override
  Future<void> ask(String question, AnswerPlan plan) async {
    final q = question.trim();
    if (q.isEmpty) return;
    await _load();
    final history = _historyTurns();
    final user = AssistantMessage(
      id: _uuid.v4(),
      role: AssistantRole.user,
      text: q,
      createdAt: _now(),
    );
    _put(user);
    await _local.upsert(user);

    var answer = AssistantMessage(
      id: _uuid.v4(),
      role: AssistantRole.assistant,
      text: '',
      createdAt: _now(),
      status: AnswerStatus.streaming,
      emergency: detectEmergency(q).isNotEmpty,
    );
    _put(answer);

    answer = switch (plan) {
      AnswerLocally() => await _answerLocally(q, answer, history),
      AnswerRemotely(:final provider) => await _answerRemotely(q, answer, provider),
      CannotAnswer(:final reason) =>
        answer.copyWith(status: AnswerStatus.failed, error: reason),
    };
    _put(answer);
    await _local.upsert(answer);
  }

  List<PromptTurn> _historyTurns() => [
        for (final m in _messages!)
          if (m.status == AnswerStatus.done && m.text.isNotEmpty)
            PromptTurn(isUser: m.isUser, text: m.text),
      ];

  Future<AssistantMessage> _answerLocally(
    String q,
    AssistantMessage answer,
    List<PromptTurn> history,
  ) async {
    final spec = _localModel();
    if (spec == null) {
      return answer.copyWith(status: AnswerStatus.failed, error: 'The model is not available.');
    }
    final retrieved = await _retrieveSafely(q);
    final built = _prompts.local(
      question: q,
      chunks: [for (final r in retrieved) r.chunk],
      history: history,
      contextTokens: spec.contextTokens,
    );
    final battery = await _device.battery();
    final needsLoad = _engine.loadedModelId != spec.id;
    final job = _scheduler.submit(built.prompt);
    _job = job;
    final started = _now();
    DateTime? first;
    final text = StringBuffer();

    await for (final e in job.events) {
      switch (e) {
        case GenerationStarted():
          answer = answer.copyWith(notice: needsLoad ? 'Loading the AI model…' : 'Thinking…');
        case GenerationDelta(text: final d):
          first ??= _now();
          text.write(d);
          answer = answer.copyWith(text: text.toString(), clearNotice: true);
        case GenerationDone(:final stats):
          answer = answer.copyWith(
            text: text.toString().trim(),
            status: AnswerStatus.done,
            sources: [
              for (final c in built.usedChunks)
                SourceRef(chunkId: c.id, title: c.title, section: c.section),
            ],
            fromKnowledgeBase: built.usedChunks.isNotEmpty,
            doseWarning: mentionsDose(text.toString()),
            clearNotice: true,
          );
          final end = _now();
          if (stats.loadMs > 0) {
            _metrics(MetricEvent(
              at: end, kind: MetricKind.modelLoad, modelId: stats.modelId, loadMs: stats.loadMs,
            ));
          }
          _metrics(MetricEvent(
            at: end,
            kind: MetricKind.localAnswer,
            modelId: stats.modelId,
            loadMs: stats.loadMs,
            queueMs: stats.queueMs,
            ttftMs: (first ?? end).difference(started).inMilliseconds,
            totalMs: end.difference(started).inMilliseconds,
            outputTokens: stats.outputTokens,
            batteryPercent: battery.percent,
            charging: battery.charging,
          ));
        case GenerationFailed(:final reason, :final cancelled):
          answer = answer.copyWith(
            text: text.toString().trim(),
            status: cancelled ? AnswerStatus.stopped : AnswerStatus.failed,
            error: cancelled ? null : reason,
            doseWarning: mentionsDose(text.toString()),
            clearNotice: true,
          );
      }
      _put(answer);
    }
    _job = null;
    return answer;
  }

  Future<AssistantMessage> _answerRemotely(
    String q,
    AssistantMessage answer,
    ProviderCapability provider,
  ) async {
    final request = await _remoteRequest(q, provider);
    final stream = _remote.ask(
      request,
      first: provider,
      needsRetrieval: request.ragMode == AiRagMode.providerRetrieves,
      onRequestId: (id) => _remoteRequestId = id,
    );
    await for (final e in stream) {
      switch (e) {
        case RemoteProviderChosen(provider: final p, :final switched, :final reason):
          answer = answer.copyWith(
            servedBy: p.displayName,
            notice: switched
                ? 'Switched to ${p.displayName}${reason == null ? '' : ' ($reason)'}'
                : 'Processing on ${p.displayName}…',
          );
        case RemoteQueued(:final position):
          if (position > 0 && answer.text.isEmpty) {
            answer = answer.copyWith(notice: 'Waiting in the queue on ${answer.servedBy} (#$position)…');
          }
        case RemoteText(:final text):
          final keepSwitchNotice = answer.notice?.startsWith('Switched') ?? false;
          answer = answer.copyWith(text: text, clearNotice: !keepSwitchNotice);
        case RemoteDone(:final text, :final end, :final failovers, provider: final p):
          answer = answer.copyWith(
            text: text.trim(),
            status: AnswerStatus.done,
            servedBy: p.displayName,
            sources: [
              for (final s in end.sources)
                SourceRef(chunkId: s.chunkId, title: s.title, section: s.section),
            ],
            fromKnowledgeBase: end.fromKnowledgeBase,
            doseWarning: mentionsDose(text),
            notice: failovers > 0 ? 'Finished by ${p.displayName} after a switch' : null,
            clearNotice: failovers == 0,
          );
        case RemoteFailed(:final reason, :final cancelled):
          answer = answer.copyWith(
            status: cancelled ? AnswerStatus.stopped : AnswerStatus.failed,
            error: cancelled ? null : reason,
            clearNotice: true,
          );
      }
      _put(answer);
    }
    _remoteRequestId = null;
    return answer;
  }

  /// What travels to the provider: the question, knowledge-base context and
  /// nothing else (no history — docs/ai/PLAN.md §0).
  Future<AiRequest> _remoteRequest(String q, ProviderCapability p) async {
    var mode = AiRagMode.none;
    var ids = <String>[];
    final inline = <AiInlineChunk>[];
    if (_kb.current.canRetrieve) {
      final chunks = [for (final r in await _retrieveSafely(q)) r.chunk];
      if (chunks.isNotEmpty && p.contentHash == _kb.contentHash) {
        mode = AiRagMode.refs;
        ids = [for (final c in chunks) c.id];
      } else if (chunks.isNotEmpty) {
        mode = AiRagMode.inline;
        var budget = 8000;
        for (final c in chunks) {
          final size = utf8.encode(c.text).length;
          if (size > budget) break;
          budget -= size;
          inline.add(AiInlineChunk(chunkId: c.id, title: c.title, section: c.section, text: c.text));
        }
      }
    } else if (p.canRetrieve) {
      mode = AiRagMode.providerRetrieves;
    }
    return AiRequest(
      createdAtMs: _now().millisecondsSinceEpoch,
      maxTokens: AiConstants.maxAnswerTokens,
      hopLimit: AiConstants.defaultHopLimit,
      prompt: q,
      ragMode: mode,
      kbHash: _hashBytes(_kb.contentHash),
      chunkIds: ids,
      inlineChunks: inline,
    );
  }

  static Uint8List _hashBytes(String hex) {
    try {
      return hexToBytes(hex);
    } on FormatException {
      return Uint8List(8);
    }
  }

  Future<List<RetrievedChunk>> _retrieveSafely(String q) async {
    try {
      return await _kb.retrieve(q);
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<void> stop() async {
    final job = _job;
    if (job != null) await _scheduler.cancel(job, 'Stopped');
    final id = _remoteRequestId;
    if (id != null) await _remote.cancel(id);
  }

  @override
  Future<void> clear() async {
    await stop();
    await _local.clear();
    _messages = [];
    _emit();
  }
}
