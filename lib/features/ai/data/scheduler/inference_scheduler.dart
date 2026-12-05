import 'dart:async';
import 'dart:collection';

import '../../domain/entities/ai_model_spec.dart';
import '../../domain/entities/inference.dart';
import '../../domain/services/ai_services.dart';

/// Lower index = served first.
enum JobPriority {
  /// The user is waiting on screen (assistant, "What did I miss?").
  interactive,

  /// A question from a nearby phone.
  mesh,

  /// Nice to have (smart replies): preempted by anything else.
  background,
}

/// A submitted generation. Listen to [events] once.
class InferenceJob {
  InferenceJob._(this.id, this.priority, this.prompt, this.enqueuedAt);

  final int id;
  final JobPriority priority;
  final InferencePrompt prompt;
  final DateTime enqueuedAt;
  final _events = StreamController<GenerationEvent>();
  bool _cancelled = false;
  bool _finished = false;

  Stream<GenerationEvent> get events => _events.stream;
  bool get isFinished => _finished;

  void _emit(GenerationEvent e) {
    if (_finished) return;
    _events.add(e);
    if (e is GenerationDone || e is GenerationFailed) {
      _finished = true;
      _events.close();
    }
  }
}

/// The phone has one model and the engine runs one generation at a time,
/// so **every** AI feature goes through this queue: the assistant, chat
/// summaries, smart replies and questions from nearby phones.
///
/// * Jobs run one at a time, highest [JobPriority] first, FIFO within one.
/// * An [JobPriority.interactive] job preempts a running background job
///   (smart replies are cheap to redo; the user should not wait for them).
/// * Stats (load time, queue time, time to first token, tokens/s) are
///   measured here, identically for local and remote jobs.
class InferenceScheduler {
  InferenceScheduler({
    required InferenceEngine engine,
    required AiModelSpec? Function() activeModel,
    DateTime Function()? clock,
  }) : _engine = engine,
       _activeModel = activeModel,
       _now = clock ?? DateTime.now;

  final InferenceEngine _engine;
  final AiModelSpec? Function() _activeModel;
  final DateTime Function() _now;

  final _queue = SplayTreeMap<(int, int), InferenceJob>(
    (a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2),
  );
  final _changes = StreamController<void>.broadcast();
  InferenceJob? _running;
  StreamSubscription<String>? _runningSub;
  Completer<void>? _runningDone;
  int _nextId = 0;

  /// Fires when the queue or the running job changes.
  Stream<void> get changes => _changes.stream;

  bool get isBusy => _running != null;
  JobPriority? get runningPriority => _running?.priority;

  /// Jobs waiting (not counting the running one).
  int get pendingCount => _queue.length;

  int pendingWith(JobPriority p) => _queue.values.where((j) => j.priority == p).length;

  /// 0 = running, 1 = next, … `null` = finished / unknown.
  int? positionOf(InferenceJob job) {
    if (identical(job, _running)) return 0;
    var i = 1;
    for (final j in _queue.values) {
      if (identical(j, job)) return i;
      i++;
    }
    return null;
  }

  InferenceJob submit(InferencePrompt prompt, {JobPriority priority = JobPriority.interactive}) {
    final job = InferenceJob._(_nextId++, priority, prompt, _now());
    _queue[(priority.index, job.id)] = job;
    final running = _running;
    if (running != null && priority == JobPriority.interactive && running.priority == JobPriority.background) {
      unawaited(_stopRunning(running, 'Preempted by a higher-priority request'));
    }
    _notify();
    scheduleMicrotask(_pump);
    return job;
  }

  /// Cancels a queued or running job. Safe to call twice.
  Future<void> cancel(InferenceJob job, [String reason = 'Cancelled']) async {
    if (job.isFinished) return;
    job._cancelled = true;
    if (identical(job, _running)) {
      await _stopRunning(job, reason);
      return;
    }
    _queue.removeWhere((_, j) => identical(j, job));
    job._emit(GenerationFailed(reason, cancelled: true));
    _notify();
  }

  /// Cancels every queued or running job of [priority] (e.g. smart replies
  /// when the app leaves the screen).
  Future<void> cancelPriority(JobPriority priority, [String reason = 'Cancelled']) async {
    for (final j in _queue.values.where((j) => j.priority == priority).toList()) {
      await cancel(j, reason);
    }
    final r = _running;
    if (r != null && r.priority == priority) await cancel(r, reason);
  }

  /// Cancels everything (AI switched off, model deleted).
  Future<void> cancelAll([String reason = 'AI was switched off']) async {
    for (final j in _queue.values.toList()) {
      j._cancelled = true;
      j._emit(GenerationFailed(reason, cancelled: true));
    }
    _queue.clear();
    final r = _running;
    if (r != null) await _stopRunning(r, reason);
    _notify();
  }

  Future<void> _stopRunning(InferenceJob job, String reason) async {
    job._cancelled = true;
    job._emit(GenerationFailed(reason, cancelled: true));
    try {
      await _engine.stop();
    } catch (_) {
      // The engine may already be idle.
    }
    await _runningSub?.cancel();
    _finishRunning();
  }

  void _finishRunning() {
    _runningSub = null;
    _running = null;
    final done = _runningDone;
    _runningDone = null;
    if (done != null && !done.isCompleted) done.complete();
    _notify();
    scheduleMicrotask(_pump);
  }

  Future<void> _pump() async {
    if (_running != null || _queue.isEmpty) return;
    final key = _queue.firstKey()!;
    final job = _queue.remove(key)!;
    _running = job;
    _runningDone = Completer<void>();
    _notify();
    await _run(job);
  }

  Future<void> _run(InferenceJob job) async {
    job._emit(const GenerationStarted());
    final spec = _activeModel();
    if (spec == null) {
      job._emit(const GenerationFailed('No AI model is installed'));
      _finishRunning();
      return;
    }
    final dequeuedAt = _now();
    Duration load;
    try {
      load = await _engine.ensureLoaded(spec);
    } catch (e) {
      job._emit(GenerationFailed('Could not load the model: $e'));
      _finishRunning();
      return;
    }
    if (job._cancelled || !identical(_running, job)) return;

    final started = _now();
    DateTime? first;
    var tokens = 0;
    final done = _runningDone;
    _runningSub = _engine
        .generate(job.prompt)
        .listen(
          (delta) {
            if (delta.isEmpty) return;
            first ??= _now();
            tokens++;
            job._emit(GenerationDelta(delta));
          },
          onError: (Object e) {
            if (!identical(_running, job)) return;
            job._emit(GenerationFailed('Generation failed: $e'));
            _finishRunning();
          },
          onDone: () {
            if (!identical(_running, job)) return;
            final end = _now();
            job._emit(
              GenerationDone(
                InferenceStats(
                  modelId: spec.id,
                  loadMs: load.inMilliseconds,
                  queueMs: dequeuedAt.difference(job.enqueuedAt).inMilliseconds,
                  ttftMs: (first ?? end).difference(started).inMilliseconds,
                  generationMs: end.difference(started).inMilliseconds,
                  outputTokens: tokens,
                ),
              ),
            );
            _finishRunning();
          },
          cancelOnError: true,
        );
    await done?.future;
  }

  void _notify() {
    if (!_changes.isClosed) _changes.add(null);
  }

  Future<void> dispose() async {
    await cancelAll('Shutting down');
    await _changes.close();
  }
}
