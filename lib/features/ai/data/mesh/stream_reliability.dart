import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../../../../core/constants/ai_constants.dart';
import '../../../../core/mesh/protocol/ai_payloads.dart';

/// Puts streamed chunks back in order on the requester.
///
/// Mesh packets can arrive out of order (different paths) or twice
/// (flood fallback). [add] returns the text that became deliverable, in
/// order, exactly once.
class ReorderBuffer {
  final Map<int, String> _pending = {};
  int _next = 0;

  /// Seq of the next chunk we are waiting for.
  int get nextSeq => _next;

  /// Chunks received out of order and not deliverable yet.
  bool get hasGap => _pending.isNotEmpty;

  String add(int seq, String text) {
    if (seq < _next || _pending.containsKey(seq)) return ''; // duplicate
    _pending[seq] = text;
    final out = StringBuffer();
    while (_pending.containsKey(_next)) {
      out.write(_pending.remove(_next));
      _next++;
    }
    return out.toString();
  }

  /// All chunks up to and including [lastSeq] were delivered.
  bool isCompleteUpTo(int lastSeq) => _next > lastSeq && _pending.isEmpty;

  void reset() {
    _pending.clear();
    _next = 0;
  }
}

/// Collects [AiRequestPart]s into a request, per `(origin, requestId)`.
class RequestAssembler {
  RequestAssembler({DateTime Function()? clock}) : _now = clock ?? DateTime.now;

  final DateTime Function() _now;
  final Map<String, ({List<Uint8List?> parts, DateTime started})> _partial = {};

  /// Returns the complete serialized request when the last part arrives.
  Uint8List? add(String key, AiRequestPart part) {
    _evict();
    if (part.count == 1) return part.bytes;
    var entry = _partial[key];
    if (entry == null || entry.parts.length != part.count) {
      entry = (parts: List<Uint8List?>.filled(part.count, null), started: _now());
      _partial[key] = entry;
    }
    entry.parts[part.index] = part.bytes;
    if (entry.parts.any((p) => p == null)) return null;
    _partial.remove(key);
    final b = BytesBuilder(copy: false);
    for (final p in entry.parts) {
      b.add(p!);
    }
    return b.toBytes();
  }

  void _evict() {
    final limit = _now().subtract(AiConstants.requestAssemblyTimeout);
    _partial.removeWhere((_, e) => e.started.isBefore(limit));
  }
}

/// Token bucket per requester: [burst] requests, then one more every
/// [refill]. Protects a provider from one phone hogging it.
class RateLimiter {
  RateLimiter({
    DateTime Function()? clock,
    this.burst = AiConstants.rateLimitBurst,
    this.refill = AiConstants.rateLimitRefill,
  }) : _now = clock ?? DateTime.now;

  final DateTime Function() _now;
  final int burst;
  final Duration refill;
  final Map<String, ({double tokens, DateTime at})> _buckets = {};

  bool tryAcquire(String origin) {
    final now = _now();
    final b = _buckets[origin];
    var tokens = burst.toDouble();
    if (b != null) {
      final refilled = now.difference(b.at).inMilliseconds / refill.inMilliseconds;
      tokens = (b.tokens + refilled).clamp(0, burst.toDouble());
    }
    if (tokens < 1) {
      _buckets[origin] = (tokens: tokens, at: now);
      return false;
    }
    _buckets[origin] = (tokens: tokens - 1, at: now);
    return true;
  }
}

/// Batches generated tokens into chunks: one flush every [interval] or once
/// [maxBytes] are waiting, never one packet per token.
class TokenBatcher {
  TokenBatcher({
    required void Function(String text) onFlush,
    this.interval = AiConstants.chunkFlushInterval,
    this.maxBytes = AiConstants.chunkFlushBytes,
  }) : _onFlush = onFlush;

  final void Function(String text) _onFlush;
  final Duration interval;
  final int maxBytes;
  final _buf = StringBuffer();
  Timer? _timer;

  void add(String delta) {
    _buf.write(delta);
    if (utf8.encode(_buf.toString()).length >= maxBytes) {
      flush();
      return;
    }
    _timer ??= Timer(interval, flush);
  }

  void flush() {
    _timer?.cancel();
    _timer = null;
    if (_buf.isEmpty) return;
    final text = _buf.toString();
    _buf.clear();
    _onFlush(text);
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }
}
