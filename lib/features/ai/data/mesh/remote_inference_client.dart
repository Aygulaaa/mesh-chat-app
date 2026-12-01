import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../../../../core/constants/ai_constants.dart';
import '../../../../core/mesh/protocol/ai_payloads.dart';
import '../../../../core/utils/bytes.dart';
import '../../domain/entities/metric_event.dart';
import '../../domain/entities/provider.dart';
import 'ai_mesh_data_source.dart';
import 'provider_selection.dart';
import 'stream_reliability.dart';

/// What happens to a question sent to a nearby phone.
sealed class RemoteEvent {
  const RemoteEvent();
}

/// A provider was chosen. [switched] = failover from another provider.
class RemoteProviderChosen extends RemoteEvent {
  const RemoteProviderChosen(this.provider, {this.switched = false, this.reason});
  final ProviderCapability provider;
  final bool switched;
  final String? reason;
}

/// The provider queued us behind [position] − 1 other jobs.
class RemoteQueued extends RemoteEvent {
  const RemoteQueued(this.position);
  final int position;
}

/// The whole answer so far (replaces the previous text).
class RemoteText extends RemoteEvent {
  const RemoteText(this.text);
  final String text;
}

class RemoteDone extends RemoteEvent {
  const RemoteDone({
    required this.text,
    required this.end,
    required this.provider,
    required this.failovers,
  });
  final String text;
  final AiEnd end;
  final ProviderCapability provider;
  final int failovers;
}

class RemoteFailed extends RemoteEvent {
  const RemoteFailed(this.reason, {this.cancelled = false});
  final String reason;
  final bool cancelled;
}

/// Requester timeouts (production values from [AiConstants]; tests shrink
/// them).
class RemoteTimeouts {
  const RemoteTimeouts({
    this.firstToken = AiConstants.firstTokenTimeout,
    this.perQueuedJob = AiConstants.perQueuedJobAllowance,
    this.inactivity = AiConstants.inactivityTimeout,
    this.overall = AiConstants.overallTimeout,
    this.gap = AiConstants.gapTimeout,
  });

  final Duration firstToken;
  final Duration perQueuedJob;
  final Duration inactivity;
  final Duration overall;
  final Duration gap;
}

/// Asks nearby phones. One [RemoteInferenceClient] serves every question;
/// each question is a session with its own state machine:
///
/// ```
///  send REQUEST ─► waiting ──ACCEPTED──► queued ──CHUNK──► streaming ──END──► done
///       ▲             │ first-token timeout      │ inactivity timeout / ERROR
///       └─ failover ◄─┴──────────────────────────┘   (next provider, same requestId,
///                                                    attempt + 1, continuation)
/// ```
///
/// * Chunks are reordered by `seq`; a gap not filled within
///   [AiConstants.gapTimeout] → `RESUME(fromSeq)` to the same provider.
/// * Packets from anyone but the current provider, or from an older
///   attempt, are ignored (a slow provider we gave up on can't corrupt the
///   answer).
/// * Failover sends the text received so far as `continuation`, so the new
///   provider continues instead of starting over; the UI is told it switched.
/// * [cancel] sends `CANCEL` to the provider (cancel propagation).
class RemoteInferenceClient {
  RemoteInferenceClient({
    required AiMeshPort port,
    required CapabilityTable providers,
    ProviderSelector selector = const ProviderSelector(),
    this.timeouts = const RemoteTimeouts(),
    void Function(MetricEvent event)? onMetric,
    DateTime Function()? clock,
  })  : _port = port,
        _providers = providers,
        _selector = selector,
        _onMetric = onMetric,
        _now = clock ?? DateTime.now;

  final RemoteTimeouts timeouts;
  final AiMeshPort _port;
  final CapabilityTable _providers;
  final ProviderSelector _selector;
  final void Function(MetricEvent event)? _onMetric;
  final DateTime Function() _now;
  final Map<String, _Session> _sessions = {};
  StreamSubscription<InboundAi>? _sub;

  void start() {
    _sub ??= _port.messages.listen(_onMessage);
  }

  Future<void> stop() async {
    for (final s in _sessions.values.toList()) {
      await s.cancel('AI was switched off');
    }
    await _sub?.cancel();
    _sub = null;
  }

  /// Best provider right now (shown to the user for confirmation).
  ProviderCapability? bestProvider({bool needsRetrieval = false}) =>
      _selector.best(_providers.live, needsRetrieval: needsRetrieval);

  /// Sends [request] to [first] (failing over if needed). The stream ends
  /// with [RemoteDone] or [RemoteFailed]. Returns the request id via
  /// [onRequestId] so the caller can [cancel].
  Stream<RemoteEvent> ask(
    AiRequest request, {
    required ProviderCapability first,
    bool needsRetrieval = false,
    void Function(String requestIdHex)? onRequestId,
  }) {
    start();
    final id = randomBytes(AiEnvelope.requestIdLength);
    final session = _Session(
      client: this,
      requestId: id,
      request: request,
      needsRetrieval: needsRetrieval,
    );
    _sessions[session.idHex] = session;
    onRequestId?.call(session.idHex);
    scheduleMicrotask(() => session.begin(first));
    return session.events.stream;
  }

  Future<void> cancel(String requestIdHex) async =>
      _sessions[requestIdHex]?.cancel('Stopped');

  void _onMessage(InboundAi m) {
    final s = _sessions[m.envelope.requestIdHex];
    if (s != null) s.onMessage(m);
  }
}

class _Session {
  _Session({
    required this.client,
    required this.requestId,
    required this.request,
    required this.needsRetrieval,
  }) : startedAt = client._now();

  final RemoteInferenceClient client;
  final Uint8List requestId;
  final AiRequest request;
  final bool needsRetrieval;
  final DateTime startedAt;
  final events = StreamController<RemoteEvent>();
  final _reorder = ReorderBuffer();
  final Set<String> _failed = {};

  late ProviderCapability _provider;
  int _attempt = 0;
  String _prefix = ''; // text from earlier providers (continuation)
  String _stream = ''; // text from the current provider
  AiEnd? _pendingEnd;
  int _resumes = 0;
  DateTime? _firstTokenAt;
  bool _finished = false;
  Timer? _firstTokenTimer;
  Timer? _inactivityTimer;
  Timer? _gapTimer;
  Timer? _overallTimer;

  String get idHex => bytesToHex(requestId);
  String get text => _prefix + _stream;

  void begin(ProviderCapability first) {
    _overallTimer = Timer(client.timeouts.overall, () {
      unawaited(_sendCancel());
      _fail('No complete answer in time');
    });
    _use(first, switched: false);
  }

  void _use(ProviderCapability p, {required bool switched, String? reason}) {
    _provider = p;
    _attempt++;
    _reorder.reset();
    _pendingEnd = null;
    _resumes = 0;
    _emit(RemoteProviderChosen(p, switched: switched, reason: reason));
    _armFirstToken(client.timeouts.firstToken);
    unawaited(_sendRequest());
  }

  Future<void> _sendRequest() async {
    final r = _attempt == 1 ? request : request.withContinuation(_prefix);
    final List<AiRequestPart> parts;
    try {
      parts = AiRequestPart.split(r.encode());
    } on ArgumentError {
      _fail('The question is too long to send over the mesh');
      return;
    }
    final attempt = _attempt;
    for (final part in parts) {
      final sent = await _sendToProvider(part);
      if (_finished || attempt != _attempt) return;
      if (sent == 0) {
        _failover('Nobody in range to carry the question');
        return;
      }
    }
  }

  Future<int> _sendToProvider(AiMessage message) => client._port.send(
        recipientId: _provider.nodeId,
        recipientPublicKey: _provider.publicKey,
        envelope: AiEnvelope(requestId: requestId, attempt: _attempt, message: message),
        ttl: client._selector.hopLimit + 1,
      );

  Future<void> _sendCancel() async {
    try {
      await _sendToProvider(const AiCancel());
    } catch (_) {
      // best effort
    }
  }

  void onMessage(InboundAi m) {
    if (_finished) return;
    if (m.senderId != _provider.nodeId || m.envelope.attempt != _attempt) {
      return; // an abandoned provider or a stale attempt
    }
    switch (m.envelope.message) {
      case AiAccepted(:final queuePosition):
        _emit(RemoteQueued(queuePosition));
        if (_firstTokenAt == null || _stream.isEmpty) {
          _armFirstToken(client.timeouts.firstToken +
              client.timeouts.perQueuedJob * queuePosition);
        }
      case AiChunk(:final seq, :final text):
        _onChunk(seq, text);
      case final AiEnd end:
        _pendingEnd = end;
        _checkComplete();
      case AiErrorMsg(:final code, :final message):
        if (code.retryElsewhere) {
          _failover('${_provider.displayName}: $message');
        } else {
          _fail(message.isEmpty ? code.name : message);
        }
      case AiRequestPart() || AiCancel() || AiResume():
        break;
    }
  }

  void _onChunk(int seq, String chunk) {
    _firstTokenTimer?.cancel();
    _firstTokenAt ??= client._now();
    _armInactivity();
    final delivered = _reorder.add(seq, chunk);
    if (delivered.isNotEmpty) {
      _stream += delivered;
      _emit(RemoteText(text));
    }
    if (_reorder.hasGap) {
      _gapTimer ??= Timer(client.timeouts.gap, _onGap);
    } else {
      _gapTimer?.cancel();
      _gapTimer = null;
    }
    _checkComplete();
  }

  void _checkComplete() {
    final end = _pendingEnd;
    if (end == null) return;
    if (end.lastSeq < 0 || _reorder.isCompleteUpTo(end.lastSeq)) {
      _done(end);
    } else {
      _gapTimer ??= Timer(client.timeouts.gap, _onGap);
    }
  }

  void _onGap() {
    _gapTimer = null;
    if (_finished) return;
    if (_resumes >= AiConstants.maxResumes) {
      _failover('Lost parts of the answer');
      return;
    }
    _resumes++;
    unawaited(_sendToProvider(AiResume(fromSeq: _reorder.nextSeq)));
    _gapTimer = Timer(client.timeouts.gap, _onGap);
  }

  void _armFirstToken(Duration d) {
    _firstTokenTimer?.cancel();
    _firstTokenTimer = Timer(d, () => _failover('${_provider.displayName} did not answer'));
  }

  void _armInactivity() {
    _inactivityTimer?.cancel();
    _inactivityTimer = Timer(
      client.timeouts.inactivity,
      () => _failover('${_provider.displayName} stopped responding'),
    );
  }

  void _failover(String reason) {
    if (_finished) return;
    final from = _provider;
    unawaited(_sendCancel());
    _failed.add(from.nodeId);
    client._onMetric?.call(MetricEvent(
      at: client._now(),
      kind: MetricKind.failover,
      modelId: from.modelId,
      hops: from.hops,
      ok: false,
      note: _reasonCode(reason),
    ));
    if (_attempt >= AiConstants.maxAttempts) {
      _fail('$reason. No answer after $_attempt nearby phones.');
      return;
    }
    final next = client._selector.best(
      client._providers.live,
      exclude: _failed,
      needsRetrieval: needsRetrieval,
    );
    if (next == null) {
      _fail('$reason. No other nearby phone can answer right now.');
      return;
    }
    _cancelTimers(keepOverall: true);
    // Continue where the previous provider stopped, if it fits.
    final soFar = text;
    if (utf8.encode(soFar).length <= AiConstants.maxContinuationBytes) {
      _prefix = soFar;
    } else {
      _prefix = '';
    }
    _stream = '';
    if (_prefix.isEmpty && soFar.isNotEmpty) _emit(const RemoteText(''));
    _use(next, switched: true, reason: reason);
  }

  static String _reasonCode(String reason) {
    if (reason.contains('did not answer')) return 'first_token_timeout';
    if (reason.contains('stopped responding')) return 'inactivity_timeout';
    if (reason.contains('Lost parts')) return 'gap';
    if (reason.contains('Nobody in range')) return 'no_route';
    return 'provider_error';
  }

  void _done(AiEnd end) {
    if (_finished) return;
    _finished = true;
    _cancelTimers();
    final now = client._now();
    client._onMetric?.call(MetricEvent(
      at: now,
      kind: MetricKind.remoteAnswer,
      modelId: end.modelId,
      hops: _provider.hops,
      queueMs: end.queueMs,
      ttftMs: (_firstTokenAt ?? now).difference(startedAt).inMilliseconds,
      totalMs: now.difference(startedAt).inMilliseconds,
      outputTokens: end.outputTokens,
      failovers: _attempt - 1,
    ));
    events
      ..add(RemoteDone(
        text: text,
        end: end,
        provider: _provider,
        failovers: _attempt - 1,
      ))
      ..close();
    client._sessions.remove(idHex);
  }

  void _fail(String reason, {bool cancelled = false}) {
    if (_finished) return;
    _finished = true;
    _cancelTimers();
    events
      ..add(RemoteFailed(reason, cancelled: cancelled))
      ..close();
    client._sessions.remove(idHex);
  }

  Future<void> cancel(String reason) async {
    if (_finished) return;
    await _sendCancel();
    _fail(reason, cancelled: true);
  }

  void _cancelTimers({bool keepOverall = false}) {
    _firstTokenTimer?.cancel();
    _inactivityTimer?.cancel();
    _gapTimer?.cancel();
    _gapTimer = null;
    if (!keepOverall) _overallTimer?.cancel();
  }

  void _emit(RemoteEvent e) {
    if (!_finished && !events.isClosed) events.add(e);
  }
}
