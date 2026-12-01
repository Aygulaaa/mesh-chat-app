import 'dart:async';

import '../../../../core/constants/ai_constants.dart';
import '../../../../core/utils/bytes.dart';
import '../../domain/entities/provider.dart';
import 'ai_mesh_data_source.dart';

/// Table entry for a verified capability ad.
ProviderCapability capabilityFrom(
  InboundCaps c,
  DateTime now, {
  String? name,
  bool verified = false,
}) =>
    ProviderCapability(
      nodeId: c.senderId,
      publicKey: c.payload.publicKey,
      modelId: c.payload.modelId,
      maxContext: c.payload.maxContext,
      batteryPercent: c.payload.batteryPercent,
      isCharging: c.payload.isCharging,
      accepting: c.payload.accepting,
      queueLength: c.payload.queueLength,
      queueCapacity: c.payload.queueCapacity,
      contentHash: bytesToHex(c.payload.kbHash),
      canRetrieve: c.payload.canRetrieve,
      hops: c.hops,
      adSeq: c.payload.adSeq,
      seenAt: now,
      name: name,
      isVerifiedContact: name != null && verified,
      validFor: c.payload.ttlSeconds > 0
          ? Duration(seconds: c.payload.ttlSeconds.clamp(10, AiConstants.capsMaxTtl.inSeconds))
          : AiConstants.capsTtl,
    );

/// Providers heard recently (from AI_CAPS ads). Entries expire after
/// [ttl] without a fresh ad.
class CapabilityTable {
  CapabilityTable({DateTime Function()? clock, this.ttl = AiConstants.capsMaxTtl})
      : _now = clock ?? DateTime.now;

  final DateTime Function() _now;
  final Duration ttl;
  final Map<String, ProviderCapability> _entries = {};
  final _changes = StreamController<List<ProviderCapability>>.broadcast();

  Stream<List<ProviderCapability>> get changes => _changes.stream;

  /// Adds or refreshes an ad. Older ads ([ProviderCapability.adSeq] not
  /// newer) that arrive late are ignored unless the entry already expired.
  bool upsert(ProviderCapability cap) {
    final old = _entries[cap.nodeId];
    if (old != null && !_expired(old) && cap.adSeq <= old.adSeq) {
      // Same ad heard over a shorter path: keep the smaller hop count.
      if (cap.adSeq == old.adSeq && cap.hops < old.hops) {
        _entries[cap.nodeId] = _keepContact(cap, old);
        _emit();
        return true;
      }
      return false;
    }
    _entries[cap.nodeId] = old == null ? cap : _keepContact(cap, old);
    _emit();
    return true;
  }

  /// A fresh ad carries no contact info of its own when we learned it
  /// later: keep what we knew.
  static ProviderCapability _keepContact(ProviderCapability cap, ProviderCapability old) =>
      cap.name != null ? cap : cap.withContact(old.name, verified: old.isVerifiedContact);

  void setContact(String nodeId, String name, {required bool verified}) {
    final e = _entries[nodeId];
    if (e == null || (e.name == name && e.isVerifiedContact == verified)) return;
    _entries[nodeId] = e.withContact(name, verified: verified);
    _emit();
  }

  void remove(String nodeId) {
    if (_entries.remove(nodeId) != null) _emit();
  }

  void clear() {
    _entries.clear();
    _emit();
  }

  ProviderCapability? get(String nodeId) {
    final e = _entries[nodeId];
    return (e == null || _expired(e)) ? null : e;
  }

  /// Non-expired providers.
  List<ProviderCapability> get live {
    _entries.removeWhere((_, e) => _expired(e));
    return List.unmodifiable(_entries.values);
  }

  /// The ad's own lifetime, but never longer than this table's [ttl] cap
  /// when one was given explicitly (tests) — see [AiConstants.capsMaxTtl].
  bool _expired(ProviderCapability e) {
    final life = e.validFor < ttl ? e.validFor : ttl;
    return _now().difference(e.seenAt) > life;
  }

  void _emit() {
    if (!_changes.isClosed) _changes.add(live);
  }

  Future<void> dispose() => _changes.close();
}

/// Picks the provider for a question. Pure and deterministic.
///
/// Excluded: expired, not accepting, full queue, farther than the hop
/// limit, battery below [AiConstants.minProviderBattery] % and not charging,
/// and any node in `exclude` (providers that already failed this question).
///
/// Score (lower is better):
/// ```
/// 10 · hops  +  15 · queueLength  +  batteryPenalty  +  retrievalPenalty
/// batteryPenalty   = charging ? 0 : (unknown ? 8 : (100 − battery%) / 5)
/// retrievalPenalty = 25 if we need it to retrieve and it can't
/// ```
/// Ties: fewer hops, then node id (so every requester agrees).
class ProviderSelector {
  const ProviderSelector({this.hopLimit = AiConstants.defaultHopLimit});

  final int hopLimit;

  double? score(ProviderCapability p, {bool needsRetrieval = false}) {
    if (!p.accepting) return null;
    if (p.queueLength >= p.queueCapacity) return null;
    if (p.hops > hopLimit) return null;
    final battery = p.batteryPercent;
    if (!p.isCharging &&
        battery != null &&
        battery < AiConstants.minProviderBattery) {
      return null;
    }
    final batteryPenalty =
        p.isCharging ? 0.0 : (battery == null ? 8.0 : (100 - battery) / 5);
    final retrievalPenalty = needsRetrieval && !p.canRetrieve ? 25.0 : 0.0;
    return 10.0 * p.hops + 15.0 * p.queueLength + batteryPenalty + retrievalPenalty;
  }

  /// Usable providers, best first.
  List<ProviderCapability> rank(
    Iterable<ProviderCapability> providers, {
    Set<String> exclude = const {},
    bool needsRetrieval = false,
  }) {
    final scored = <(ProviderCapability, double)>[];
    for (final p in providers) {
      if (exclude.contains(p.nodeId)) continue;
      final s = score(p, needsRetrieval: needsRetrieval);
      if (s != null) scored.add((p, s));
    }
    scored.sort((a, b) {
      final c = a.$2.compareTo(b.$2);
      if (c != 0) return c;
      final h = a.$1.hops.compareTo(b.$1.hops);
      if (h != 0) return h;
      return a.$1.nodeId.compareTo(b.$1.nodeId);
    });
    return [for (final s in scored) s.$1];
  }

  ProviderCapability? best(
    Iterable<ProviderCapability> providers, {
    Set<String> exclude = const {},
    bool needsRetrieval = false,
  }) {
    final r = rank(providers, exclude: exclude, needsRetrieval: needsRetrieval);
    return r.isEmpty ? null : r.first;
  }
}
