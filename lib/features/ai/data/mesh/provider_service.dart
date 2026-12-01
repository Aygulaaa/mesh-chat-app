import 'dart:async';
import 'dart:typed_data';

import '../../../../core/constants/ai_constants.dart';
import '../../../../core/mesh/protocol/ai_payloads.dart';
import '../../../../core/utils/bytes.dart';
import '../../../../core/utils/serial_queue.dart';
import '../../domain/entities/ai_model_spec.dart';
import '../../domain/entities/inference.dart';
import '../../domain/entities/knowledge.dart';
import '../../domain/entities/metric_event.dart';
import '../../domain/services/ai_services.dart';
import '../assistant/prompt_builder.dart';
import '../scheduler/inference_scheduler.dart';
import 'ai_mesh_data_source.dart';
import 'stream_reliability.dart';

/// What the provider needs from the knowledge base.
abstract interface class KnowledgeAccess {
  /// Hex content hash of the bundled files (16 chars).
  String get contentHash;
  bool get canRetrieve;
  List<KnowledgeChunk> chunksByIds(List<String> ids);
  Future<List<RetrievedChunk>> retrieve(String query);
}

enum _JobState { queued, running, done, cancelled, failed }

class _ProviderJob {
  _ProviderJob({
    required this.origin,
    required this.originKey,
    required this.requestId,
    required this.attempt,
  });

  final String origin;
  final Uint8List originKey;
  final Uint8List requestId;
  int attempt;
  _JobState state = _JobState.queued;
  InferenceJob? inference;
  TokenBatcher? batcher;
  final List<String> log = [];
  AiEnd? end;
  DateTime? finishedAt;

  bool get active => state == _JobState.queued || state == _JobState.running;
}

/// Answers questions from nearby phones with this phone's model.
///
/// Running only while the user has "Share my AI with nearby devices" on and
/// a local model is installed. Guarantees:
///
/// * **Idempotent:** jobs are keyed by `(origin, requestId)`. A repeated
///   request never runs the model again: an active job re-sends `ACCEPTED`,
///   a finished one is replayed from the response log.
/// * **Fair:** one generation at a time (shared scheduler, local user
///   first), at most [AiConstants.providerQueueCapacity] waiting mesh jobs,
///   a token bucket per requester.
/// * **Cheap on the radio:** tokens are batched (~200 ms) into chunks.
/// * **Private:** prompts and answers are never stored or logged; the
///   response log lives in memory for [AiConstants.responseLogTtl] only.
class ProviderService {
  ProviderService({
    required AiMeshPort port,
    required InferenceScheduler scheduler,
    required AiModelSpec? Function() model,
    required KnowledgeAccess knowledge,
    required DeviceProbe device,
    Duration Function()? capsInterval,
    void Function()? onWorking,
    void Function(MetricEvent event)? onMetric,
    DateTime Function()? clock,
    PromptBuilder prompts = const PromptBuilder(),
  })  : _port = port,
        _scheduler = scheduler,
        _model = model,
        _knowledge = knowledge,
        _device = device,
        _capsInterval = capsInterval ?? (() => AiConstants.capsInterval),
        _onWorking = onWorking,
        _onMetric = onMetric,
        _now = clock ?? DateTime.now,
        _prompts = prompts,
        _assembler = RequestAssembler(clock: clock),
        _limiter = RateLimiter(clock: clock);

  final AiMeshPort _port;
  final InferenceScheduler _scheduler;
  final AiModelSpec? Function() _model;
  final KnowledgeAccess _knowledge;
  final DeviceProbe _device;
  final Duration Function() _capsInterval;

  /// Called while generating for someone (each chunk sent): the app keeps
  /// the CPU awake meanwhile if it is in the background.
  final void Function()? _onWorking;
  final void Function(MetricEvent event)? _onMetric;
  final DateTime Function() _now;
  final PromptBuilder _prompts;
  final RequestAssembler _assembler;
  final RateLimiter _limiter;

  final Map<String, _ProviderJob> _jobs = {};
  final _send = SerialQueue();
  final List<StreamSubscription<dynamic>> _subs = [];
  Timer? _capsTimer;
  DateTime _lastCaps = DateTime.fromMillisecondsSinceEpoch(0);
  bool _capsPending = false;
  int _adSeq = 0;
  bool _running = false;
  BatteryInfo _battery = const BatteryInfo(percent: null, charging: false);

  bool get isRunning => _running;

  /// Below [AiConstants.minProviderBattery] % and not charging: this phone
  /// stops taking work so sharing never drains it flat.
  bool get lowBattery =>
      !_battery.charging && (_battery.percent ?? 100) < AiConstants.minProviderBattery;

  /// Mesh jobs waiting or running (for the UI / metrics).
  int get activeJobs => _jobs.values.where((j) => j.active).length;

  Future<void> start() async {
    if (_running) return;
    _running = true;
    _subs
      ..add(_port.messages.listen(_onMessage))
      ..add(_scheduler.changes.listen((_) => _advertiseSoon()));
    await _advertise();
    _scheduleCaps();
  }

  /// Sharing switched off (or the model went away): tells the neighbourhood
  /// we stopped accepting and fails every active mesh job.
  Future<void> stop() async {
    if (!_running) return;
    _running = false;
    _capsTimer?.cancel();
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    for (final job in _jobs.values.where((j) => j.active).toList()) {
      job.state = _JobState.cancelled;
      job.finishedAt = _now();
      job.batcher?.dispose();
      final inf = job.inference;
      if (inf != null) await _scheduler.cancel(inf, 'Sharing switched off');
      _sendTo(job, const AiErrorMsg(
        code: AiErrorCode.sharingDisabled,
        message: 'Sharing was switched off',
      ));
    }
    await _advertise(accepting: false);
  }

  // ----------------------------------------------------------------- caps

  void _scheduleCaps() {
    _capsTimer?.cancel();
    _capsTimer = Timer(_capsInterval(), () async {
      if (!_running) return;
      await _advertise();
      _scheduleCaps();
    });
  }

  /// Something changed (queue length): advertise, at most every
  /// [AiConstants.capsMinGap].
  void _advertiseSoon() {
    if (!_running || _capsPending) return;
    final wait = AiConstants.capsMinGap - _now().difference(_lastCaps);
    _capsPending = true;
    Timer(wait.isNegative ? Duration.zero : wait, () async {
      _capsPending = false;
      if (_running) await _advertise();
    });
  }

  Future<void> _advertise({bool? accepting}) async {
    final spec = _model();
    if (spec == null) return;
    try {
      _battery = await _device.battery();
    } catch (_) {
      // keep the last value
    }
    _lastCaps = _now();
    final unixSeconds = _now().millisecondsSinceEpoch ~/ 1000;
    _adSeq = (unixSeconds > _adSeq ? unixSeconds : _adSeq + 1) & 0xFFFFFFFF;
    final meshPending = _scheduler.pendingWith(JobPriority.mesh);
    final interval = _capsInterval();
    await _port.sendCaps(AiCapsPayload(
      publicKey: _port.myPublicKey,
      modelId: spec.id,
      maxContext: spec.contextTokens,
      batteryPercent: _battery.percent,
      isCharging: _battery.charging,
      accepting: accepting ??
          (_running && !lowBattery && meshPending < AiConstants.providerQueueCapacity),
      queueLength: _scheduler.pendingCount + (_scheduler.isBusy ? 1 : 0),
      queueCapacity: AiConstants.providerQueueCapacity,
      kbHash: _hashBytes(_knowledge.contentHash),
      canRetrieve: _knowledge.canRetrieve,
      adSeq: _adSeq,
      ttlSeconds: (interval.inSeconds * AiConstants.capsLifetimeFactor).round(),
    ));
  }

  static Uint8List _hashBytes(String hex) {
    try {
      return hexToBytes(hex);
    } on FormatException {
      return Uint8List(AiCapsPayload.kbHashLength);
    }
  }

  // ------------------------------------------------------------- inbound

  void _onMessage(InboundAi m) {
    if (!_running) return;
    _evictLog();
    final key = '${m.senderId}:${m.envelope.requestIdHex}';
    switch (m.envelope.message) {
      case final AiRequestPart part:
        final bytes = _assembler.add(key, part);
        if (bytes != null) unawaited(_onRequest(key, m, bytes));
      case AiCancel():
        final job = _jobs[key];
        if (job != null && job.active) unawaited(_cancel(job));
      case AiResume(:final fromSeq):
        final job = _jobs[key];
        if (job != null) _replay(job, fromSeq);
      case AiAccepted() || AiChunk() || AiEnd() || AiErrorMsg():
        break; // provider-bound messages only
    }
  }

  Future<void> _onRequest(String key, InboundAi m, Uint8List bytes) async {
    final env = m.envelope;
    final existing = _jobs[key];
    if (existing != null && existing.state != _JobState.cancelled) {
      // Duplicate (retransmission or a lost ACCEPTED): never run twice.
      existing.attempt = env.attempt;
      if (existing.active) {
        _sendTo(existing, AiAccepted(queuePosition: _position(existing)));
        _replay(existing, 0);
      } else {
        _replay(existing, 0);
      }
      return;
    }

    final job = _ProviderJob(
      origin: m.senderId,
      originKey: m.senderPublicKey,
      requestId: env.requestId,
      attempt: env.attempt,
    );

    final request = AiRequest.decode(bytes);
    final spec = _model();
    final error = _validate(request, spec, m);
    if (error != null) {
      _sendTo(job, error);
      return;
    }

    _jobs[key] = job;
    final chunks = await _resolveContext(request!);
    final built = _prompts.remote(
      question: request.prompt,
      chunks: chunks,
      contextTokens: spec!.contextTokens,
      maxAnswerTokens: request.maxTokens.clamp(64, AiConstants.maxAnswerTokens),
      continuation: PromptBuilder.truncateUtf8(
          request.continuation, AiConstants.maxContinuationBytes),
    );
    if (!_running || job.state == _JobState.cancelled) return;

    final inference = _scheduler.submit(built.prompt, priority: JobPriority.mesh);
    job.inference = inference;
    job.batcher = TokenBatcher(onFlush: (text) {
      _onWorking?.call();
      final seq = job.log.length;
      job.log.add(text);
      _sendTo(job, AiChunk(seq: seq, text: text));
    });
    _sendTo(job, AiAccepted(queuePosition: _position(job)));
    _advertiseSoon();

    final submitted = _now();
    await for (final e in inference.events) {
      switch (e) {
        case GenerationStarted():
          job.state = _JobState.running;
          _onWorking?.call();
        case GenerationDelta(:final text):
          job.batcher?.add(text);
        case GenerationDone(:final stats):
          job.batcher?.flush();
          job.batcher?.dispose();
          job.state = _JobState.done;
          job.finishedAt = _now();
          job.end = AiEnd(
            lastSeq: job.log.length - 1,
            outputTokens: stats.outputTokens,
            ttftMs: stats.ttftMs,
            generationMs: stats.generationMs,
            queueMs: stats.queueMs,
            modelId: stats.modelId,
            fromKnowledgeBase: built.usedChunks.isNotEmpty,
            sources: [
              for (final c in built.usedChunks)
                AiSourceRef(chunkId: c.id, title: c.title, section: c.section),
            ],
          );
          _sendTo(job, job.end!);
          _onMetric?.call(MetricEvent(
            at: _now(),
            kind: MetricKind.providerJob,
            modelId: stats.modelId,
            hops: m.hops,
            loadMs: stats.loadMs,
            queueMs: stats.queueMs,
            ttftMs: stats.queueMs + stats.loadMs + stats.ttftMs,
            totalMs: _now().difference(submitted).inMilliseconds,
            outputTokens: stats.outputTokens,
            batteryPercent: _battery.percent,
            charging: _battery.charging,
          ));
        case GenerationFailed(:final reason, :final cancelled):
          job.batcher?.dispose();
          if (job.state == _JobState.cancelled) break;
          job.state = _JobState.failed;
          job.finishedAt = _now();
          _sendTo(job, AiErrorMsg(
            code: cancelled ? AiErrorCode.busy : AiErrorCode.internal,
            message: cancelled ? 'Preempted' : reason,
          ));
      }
    }
    _advertiseSoon();
  }

  /// Why a new request is refused, or `null` to accept it. The rate limit
  /// is checked last so refused requests don't consume tokens.
  AiErrorMsg? _validate(AiRequest? r, AiModelSpec? spec, InboundAi m) {
    if (r == null) {
      return const AiErrorMsg(code: AiErrorCode.badRequest, message: 'Malformed request');
    }
    if (spec == null) {
      return const AiErrorMsg(code: AiErrorCode.modelUnavailable, message: 'No model installed');
    }
    final age = _now().millisecondsSinceEpoch - r.createdAtMs;
    if (age > AiConstants.requestMaxAge.inMilliseconds) {
      return const AiErrorMsg(code: AiErrorCode.expired, message: 'Request too old');
    }
    if (m.hops > r.hopLimit) {
      return const AiErrorMsg(code: AiErrorCode.hopLimit, message: 'Too many hops');
    }
    if (lowBattery) {
      return const AiErrorMsg(code: AiErrorCode.busy, message: 'Battery low');
    }
    if (r.prompt.trim().isEmpty) {
      return const AiErrorMsg(code: AiErrorCode.badRequest, message: 'Empty question');
    }
    if (_scheduler.pendingWith(JobPriority.mesh) >= AiConstants.providerQueueCapacity) {
      return const AiErrorMsg(code: AiErrorCode.busy, message: 'Queue is full');
    }
    if (!_limiter.tryAcquire(m.senderId)) {
      return const AiErrorMsg(code: AiErrorCode.rateLimited, message: 'Too many requests');
    }
    return null;
  }

  Future<List<KnowledgeChunk>> _resolveContext(AiRequest r) async {
    switch (r.ragMode) {
      case AiRagMode.none:
        return const [];
      case AiRagMode.refs:
        if (bytesToHex(r.kbHash) == _knowledge.contentHash) {
          return _knowledge.chunksByIds(r.chunkIds);
        }
        // Different knowledge base: fall back to our own retrieval.
        return _retrieve(r.prompt);
      case AiRagMode.providerRetrieves:
        return _retrieve(r.prompt);
      case AiRagMode.inline:
        return [
          for (final c in r.inlineChunks)
            KnowledgeChunk(
              id: c.chunkId,
              docPath: '',
              title: c.title,
              headingPath: [if (c.section.isNotEmpty) c.section],
              text: c.text,
              language: '',
            ),
        ];
    }
  }

  Future<List<KnowledgeChunk>> _retrieve(String q) async {
    if (!_knowledge.canRetrieve) return const [];
    try {
      return [for (final r in await _knowledge.retrieve(q)) r.chunk];
    } catch (_) {
      return const [];
    }
  }

  Future<void> _cancel(_ProviderJob job) async {
    job.state = _JobState.cancelled;
    job.finishedAt = _now();
    job.batcher?.dispose();
    final inf = job.inference;
    if (inf != null) await _scheduler.cancel(inf, 'Cancelled by requester');
    _advertiseSoon();
  }

  void _replay(_ProviderJob job, int fromSeq) {
    for (var i = fromSeq.clamp(0, job.log.length); i < job.log.length; i++) {
      _sendTo(job, AiChunk(seq: i, text: job.log[i]));
    }
    final end = job.end;
    if (end != null) _sendTo(job, end);
  }

  int _position(_ProviderJob job) {
    final inf = job.inference;
    return inf == null ? 0 : (_scheduler.positionOf(inf) ?? 0);
  }

  void _sendTo(_ProviderJob job, AiMessage message) {
    final env = AiEnvelope(
      requestId: job.requestId,
      attempt: job.attempt,
      message: message,
    );
    unawaited(_send.run(() => _port.send(
          recipientId: job.origin,
          recipientPublicKey: job.originKey,
          envelope: env,
        )));
  }

  /// Finished jobs are kept for [AiConstants.responseLogTtl] (replays and
  /// duplicate detection), at most [AiConstants.responseLogMaxEntries].
  void _evictLog() {
    final limit = _now().subtract(AiConstants.responseLogTtl);
    _jobs.removeWhere((_, j) => !j.active && j.finishedAt != null && j.finishedAt!.isBefore(limit));
    final finished = _jobs.entries.where((e) => !e.value.active).toList()
      ..sort((a, b) => a.value.finishedAt!.compareTo(b.value.finishedAt!));
    final excess = finished.length - AiConstants.responseLogMaxEntries;
    for (final e in finished.take(excess.clamp(0, finished.length))) {
      _jobs.remove(e.key);
    }
  }
}
