import 'dart:async';

import 'package:flutter/foundation.dart';

import '../constants/mesh_constants.dart';
import '../power/power_profile.dart';
import '../utils/bytes.dart';
import 'protocol/fragmenter.dart';
import 'protocol/mesh_packet.dart';
import 'routing/mesh_router.dart';
import 'transport/mesh_transport.dart';

/// Snapshot of the local node, for the UI.
class MeshNodeStatus {
  const MeshNodeStatus({
    required this.transportState,
    required this.neighbors,
    required this.bufferedPackets,
  });

  final TransportState transportState;
  final List<Neighbor> neighbors;
  final int bufferedPackets;
}

/// The mesh engine running on this phone.
///
/// ```
///   app (repositories)
///        │  send(packet) / inbox
///   ┌────▼─────────────────────────┐
///   │ MeshNode                     │
///   │   MeshRouter   (who gets it) │
///   │   Fragmenter   (MTU chunks)  │
///   └────┬─────────────────────────┘
///        │  frames per link
///   MeshTransport (BLE central + peripheral)
/// ```
class MeshNode {
  MeshNode({required MeshTransport transport, DateTime Function()? clock})
      : _transport = transport,
        _clock = clock ?? DateTime.now,
        _reassembler = Reassembler(clock: clock);

  final MeshTransport _transport;
  final DateTime Function() _clock;
  final Fragmenter _fragmenter = Fragmenter();
  final Reassembler _reassembler;

  MeshRouter? _router;
  Uint8List? _localId;
  Uint8List? _announcePayload;

  final Map<String, Neighbor> _neighbors = {};

  /// Debug: links to peers outside [_allowlist] are kept by the radio but
  /// ignored by the mesh (see [setDebugNeighborAllowlist]).
  final Map<String, Neighbor> _suppressed = {};
  Set<String>? _allowlist;
  final _inbox = StreamController<MeshPacket>.broadcast();
  final _neighborJoined = StreamController<Neighbor>.broadcast();
  final _status = StreamController<MeshNodeStatus>.broadcast();
  final _traffic = StreamController<void>.broadcast();
  final List<StreamSubscription<dynamic>> _subs = [];
  Timer? _announceTimer;
  bool _running = false;
  PowerProfile _profile = PowerProfile.foreground;
  DateTime _lastFloodAnnounce = DateTime.fromMillisecondsSinceEpoch(0);

  Duration get _minFloodGap => _profile == PowerProfile.background
      ? const Duration(seconds: 60)
      : const Duration(seconds: 15);
  DateTime _lastTrafficEvent = DateTime.fromMillisecondsSinceEpoch(0);

  /// Packets addressed to this node, plus broadcasts (announces).
  Stream<MeshPacket> get inbox => _inbox.stream;

  /// Fires when a new direct neighbour completes the handshake.
  Stream<Neighbor> get neighborJoined => _neighborJoined.stream;

  Stream<MeshNodeStatus> get status => _status.stream;

  /// Fires (at most every few seconds) while packets are being sent or
  /// received. Used to hold a short wake lock in the background.
  Stream<void> get traffic => _traffic.stream;

  PowerProfile get powerProfile => _profile;

  MeshNodeStatus get currentStatus => MeshNodeStatus(
        transportState: _transport.currentState,
        neighbors: List.unmodifiable(_neighbors.values),
        bufferedPackets: _router?.bufferedCount ?? 0,
      );

  List<Neighbor> get neighbors => List.unmodifiable(_neighbors.values);
  bool get isRunning => _running;

  Uint8List get localNodeId {
    final id = _localId;
    if (id == null) throw StateError('MeshNode not started');
    return id;
  }

  /// Starts the radio. [announcePayload] is broadcast periodically so other
  /// phones learn our public key and name.
  Future<void> start({
    required Uint8List localNodeId,
    required Uint8List announcePayload,
  }) async {
    if (_running) return;
    _running = true;
    _localId = localNodeId;
    _announcePayload = announcePayload;
    _router = MeshRouter(localNodeHex: bytesToHex(localNodeId), clock: _clock);

    _subs
      ..add(_transport.linkEvents.listen(_onLinkEvent))
      ..add(_transport.frames.listen(_onFrame))
      ..add(_transport.state.listen((_) => _emitStatus()));

    await _transport.start(localNodeId: localNodeId);
    _startAnnounceTimer();
    _applyProfileToTransport();
    _emitStatus();
  }

  /// Trades latency for battery, see [PowerProfile].
  void setPowerProfile(PowerProfile profile) {
    if (_profile == profile) return;
    _profile = profile;
    if (_running) {
      _startAnnounceTimer();
      _applyProfileToTransport();
    }
  }

  void _applyProfileToTransport() {
    final t = _transport;
    if (t is PowerAwareTransport) {
      (t as PowerAwareTransport).setPowerProfile(_profile);
    }
  }

  void _startAnnounceTimer() {
    _announceTimer?.cancel();
    _announceTimer = Timer.periodic(
      _profile == PowerProfile.background
          ? MeshConstants.backgroundAnnounceInterval
          : MeshConstants.announceInterval,
      (_) => announce(),
    );
  }

  Future<void> stop() async {
    if (!_running) return;
    _running = false;
    _announceTimer?.cancel();
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    await _transport.stop();
    _neighbors.clear();
    _suppressed.clear();
    _emitStatus();
  }

  /// Builds a packet originating from this node.
  MeshPacket createPacket({
    required PacketType type,
    required Uint8List recipientId,
    required Uint8List payload,
    int ttl = MeshConstants.defaultTtl,
    Uint8List? packetId,
  }) =>
      MeshPacket(
        type: type,
        ttl: ttl,
        hops: 0,
        packetId: packetId ?? randomBytes(MeshPacket.packetIdLength),
        senderId: localNodeId,
        recipientId: recipientId,
        timestampMs: _clock().millisecondsSinceEpoch,
        payload: payload,
      );

  /// Sends a packet created by this node. Returns how many neighbours it was
  /// handed to (0 = no one in range right now; it stays buffered).
  Future<int> send(MeshPacket packet) async {
    final router = _router;
    if (router == null || !_running) return 0;
    final decision = router.onLocalSend(packet, neighbors);
    final sent = await _transmit(packet, decision.targetLinks);
    _emitStatus();
    return sent;
  }

  /// Re-sends one of our own packets (outbox retry). Bypasses the
  /// duplicate filter, which would otherwise swallow it.
  Future<int> resend(MeshPacket packet) async {
    if (_router == null || !_running) return 0;
    // Recipient next to us? Send only to it. Otherwise to every neighbour.
    final direct = _neighbors.values
        .where((n) => n.nodeIdHex == packet.recipientHex)
        .map((n) => n.linkId)
        .toList();
    final all = _neighbors.values.map((n) => n.linkId).toList();
    return _transmit(packet, direct.isNotEmpty ? direct : all);
  }

  /// Broadcasts our public key + name to the neighbourhood.
  Future<void> announce() async {
    final payload = _announcePayload;
    if (payload == null || !_running || _neighbors.isEmpty) return;
    _lastFloodAnnounce = _clock();
    await send(createPacket(
      type: PacketType.announce,
      recipientId: MeshPacket.broadcastId,
      payload: payload,
      ttl: MeshConstants.announceTtl,
    ));
  }

  Future<void> _announceTo(String linkId) async {
    final payload = _announcePayload;
    if (payload == null || !_running) return;
    await _transmit(
      createPacket(
        type: PacketType.announce,
        recipientId: MeshPacket.broadcastId,
        payload: payload,
        ttl: 1,
      ),
      [linkId],
    );
  }

  // ---------------------------------------------------------------------------

  /// **Debug / benchmarks only.** Only neighbours in [nodeIds] are used;
  /// `null` restores normal behaviour. Lets a row of phones on one desk
  /// behave like a line (A–B–C–D) to measure 1/2/3-hop latency. Not
  /// persisted: a restart clears it.
  void setDebugNeighborAllowlist(Set<String>? nodeIds) {
    _allowlist = nodeIds;
    for (final n in _neighbors.values.toList()) {
      if (!_allowed(n.nodeIdHex)) {
        _neighbors.remove(n.linkId);
        _router?.onNeighborDown(n.linkId);
        _suppressed[n.linkId] = n;
      }
    }
    for (final n in _suppressed.values.toList()) {
      if (_allowed(n.nodeIdHex)) {
        _suppressed.remove(n.linkId);
        _onLinkEvent(LinkUp(n.linkId, peerNodeIdHex: n.nodeIdHex));
      }
    }
    _emitStatus();
  }

  Set<String>? get debugNeighborAllowlist => _allowlist;

  /// Every peer with a radio link, including suppressed ones (debug UI).
  List<String> get debugAllLinkedPeers =>
      {..._neighbors.values, ..._suppressed.values}.map((n) => n.nodeIdHex).toSet().toList();

  bool _allowed(String nodeHex) => _allowlist == null || _allowlist!.contains(nodeHex);

  void _onLinkEvent(LinkEvent e) {
    switch (e) {
      case LinkUp(:final linkId, :final peerNodeIdHex):
        final n = Neighbor(linkId: linkId, nodeIdHex: peerNodeIdHex);
        if (!_allowed(peerNodeIdHex)) {
          _suppressed[linkId] = n;
          return;
        }
        _neighbors[linkId] = n;
        debugPrint('[mesh] neighbour up $peerNodeIdHex via $linkId');
        _neighborJoined.add(n);
        // Introduce ourselves. A full (flooded) announce at most every
        // [_minFloodGap]; in between, only the new neighbour hears it
        // (TTL 1). Otherwise every connection anywhere would make the whole
        // neighbourhood transmit.
        if (_clock().difference(_lastFloodAnnounce) > _minFloodGap) {
          announce();
        } else {
          _announceTo(linkId);
        }
        // Store-carry-forward: hand over packets this neighbour hasn't seen,
        // one after another (chat packets first, see MeshRouter).
        final backlog = _router?.onNeighborUp(n) ?? const [];
        if (backlog.isNotEmpty) {
          unawaited(() async {
            for (final p in backlog) {
              if (!_neighbors.containsKey(linkId)) return;
              await _transmit(p, [linkId]);
            }
          }());
        }
      case LinkDown(:final linkId):
        _suppressed.remove(linkId);
        _neighbors.remove(linkId);
        _reassembler.clearLink(linkId);
        _router?.onNeighborDown(linkId);
        debugPrint('[mesh] neighbour down via $linkId');
    }
    _emitStatus();
  }

  void _onFrame(LinkFrame f) {
    final from = _neighbors[f.linkId];
    final router = _router;
    if (from == null || router == null) return;

    final bytes = _reassembler.addFrame(f.linkId, f.bytes);
    if (bytes == null) return;
    final packet = MeshPacket.decode(bytes);
    if (packet == null) return;
    _noteTraffic();

    final decision = router.onReceive(packet, from: from, neighbors: neighbors);
    if (decision.deliverLocally) _inbox.add(packet);
    final fwd = decision.forward;
    if (fwd != null && decision.targetLinks.isNotEmpty) {
      _transmit(fwd, decision.targetLinks);
    }
  }

  Future<int> _transmit(MeshPacket packet, List<String> links) async {
    if (links.isEmpty) return 0;
    _noteTraffic();
    final bytes = packet.encode();
    final results = await Future.wait(links.map((link) async {
      try {
        final frames =
            _fragmenter.split(bytes, _transport.maxFrameSize(link));
        for (final frame in frames) {
          await _transport.send(link, frame);
        }
        return true;
      } catch (e) {
        debugPrint('[mesh] send on $link failed: $e');
        return false;
      }
    }));
    return results.where((ok) => ok).length;
  }

  void _noteTraffic() {
    final now = _clock();
    if (now.difference(_lastTrafficEvent) < const Duration(seconds: 5)) return;
    _lastTrafficEvent = now;
    _traffic.add(null);
  }

  void _emitStatus() {
    if (!_status.isClosed) _status.add(currentStatus);
  }
}
