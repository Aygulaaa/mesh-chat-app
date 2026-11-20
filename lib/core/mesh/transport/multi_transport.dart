import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../power/power_profile.dart';
import 'mesh_transport.dart';

/// Runs several radios at once and presents them as **one** transport.
///
/// ```
///            MeshNode  (sees one link per neighbour: "node:<id>")
///               │
///         MultiTransport ── picks the best radio per neighbour, per frame
///        /       |        \
///  Nearby (Wi-Fi) Multipeer  BLE
///  Android↔Android iPhone↔iPhone  any↔any
/// ```
///
/// [transports] are ordered by preference (fastest first). If a neighbour is
/// reachable over Wi-Fi *and* BLE, frames go over Wi-Fi; when Wi-Fi drops
/// they silently continue over BLE. The link id is per *node*, so switching
/// radios is invisible to routing.
class MultiTransport implements MeshTransport, PowerAwareTransport {
  MultiTransport(List<MeshTransport> transports) : _transports = transports {
    for (var i = 0; i < _transports.length; i++) {
      final t = _transports[i];
      t.linkEvents.listen((e) => _onLinkEvent(i, e));
      t.frames.listen((f) => _onFrame(i, f));
      t.state.listen((_) => _emitState());
    }
  }

  static const _prefix = 'node:';

  final List<MeshTransport> _transports;

  /// node → (transport index → inner link id)
  final Map<String, Map<int, String>> _nodeLinks = {};

  /// "index|innerLink" → node
  final Map<String, String> _innerToNode = {};

  final _links = StreamController<LinkEvent>.broadcast();
  final _frames = StreamController<LinkFrame>.broadcast();
  final _stateCtrl = StreamController<TransportState>.broadcast();
  TransportState _state = TransportState.stopped;

  static String linkIdForNode(String nodeHex) => '$_prefix$nodeHex';

  @override
  Stream<LinkEvent> get linkEvents => _links.stream;

  @override
  Stream<LinkFrame> get frames => _frames.stream;

  @override
  Stream<TransportState> get state => _stateCtrl.stream;

  @override
  TransportState get currentState => _state;

  @override
  Future<void> start({required Uint8List localNodeId}) async {
    for (final t in _transports) {
      try {
        await t.start(localNodeId: localNodeId);
      } catch (e) {
        debugPrint('[multi] ${t.runtimeType} failed to start: $e');
      }
    }
    _emitState();
  }

  @override
  void setPowerProfile(PowerProfile profile) {
    for (final t in _transports) {
      if (t is PowerAwareTransport) {
        (t as PowerAwareTransport).setPowerProfile(profile);
      }
    }
  }

  @override
  Future<void> stop() async {
    for (final t in _transports) {
      try {
        await t.stop();
      } catch (_) {}
    }
    _emitState();
  }

  // ---------------------------------------------------------------------------

  void _onLinkEvent(int index, LinkEvent e) {
    final key = '$index|${e.linkId}';
    switch (e) {
      case LinkUp(:final peerNodeIdHex):
        final links = _nodeLinks.putIfAbsent(peerNodeIdHex, () => {});
        final isNew = links.isEmpty;
        // A radio may report a newer link for the same node: replace it.
        final old = links[index];
        if (old != null) _innerToNode.remove('$index|$old');
        links[index] = e.linkId;
        _innerToNode[key] = peerNodeIdHex;
        if (isNew) {
          _links.add(LinkUp(
            linkIdForNode(peerNodeIdHex),
            peerNodeIdHex: peerNodeIdHex,
          ));
        }
      case LinkDown():
        final node = _innerToNode.remove(key);
        if (node == null) return;
        final links = _nodeLinks[node];
        if (links == null || links[index] != e.linkId) return;
        links.remove(index);
        if (links.isEmpty) {
          _nodeLinks.remove(node);
          _links.add(LinkDown(linkIdForNode(node)));
        }
    }
  }

  void _onFrame(int index, LinkFrame f) {
    final node = _innerToNode['$index|${f.linkId}'];
    if (node == null) return;
    _frames.add(LinkFrame(linkIdForNode(node), f.bytes));
  }

  /// Inner links of a node, best radio first.
  List<(int, String)> _routesFor(String linkId) {
    if (!linkId.startsWith(_prefix)) return const [];
    final links = _nodeLinks[linkId.substring(_prefix.length)];
    if (links == null) return const [];
    final keys = links.keys.toList()..sort();
    return [for (final k in keys) (k, links[k]!)];
  }

  @override
  int maxFrameSize(String linkId) {
    final routes = _routesFor(linkId);
    if (routes.isEmpty) return 20;
    final (i, inner) = routes.first;
    return _transports[i].maxFrameSize(inner);
  }

  @override
  String describeLink(String linkId) {
    final routes = _routesFor(linkId);
    if (routes.isEmpty) return 'offline';
    return routes
        .map((r) => _transports[r.$1].describeLink(r.$2))
        .toSet()
        .join(' + ');
  }

  @override
  Future<void> send(String linkId, Uint8List frame) async {
    Object? lastError;
    // Best radio first; fall back to slower ones if it fails or the frame
    // does not fit their MTU.
    for (final (i, inner) in _routesFor(linkId)) {
      final t = _transports[i];
      if (frame.length > t.maxFrameSize(inner)) continue;
      try {
        await t.send(inner, frame);
        return;
      } catch (e) {
        lastError = e;
      }
    }
    throw StateError('No radio could deliver to $linkId: $lastError');
  }

  void _emitState() {
    const rank = {
      TransportState.running: 4,
      TransportState.starting: 3,
      TransportState.bluetoothOff: 2,
      TransportState.unsupported: 1,
      TransportState.stopped: 0,
    };
    var best = TransportState.stopped;
    for (final t in _transports) {
      if (rank[t.currentState]! > rank[best]!) best = t.currentState;
    }
    // Report "Bluetooth off" even if Wi-Fi runs: BLE is the only bridge
    // between Android and iPhone, so the user should know.
    final bleOff = _transports.any(
      (t) => t.currentState == TransportState.bluetoothOff,
    );
    final next = (best == TransportState.running && bleOff)
        ? TransportState.bluetoothOff
        : best;
    if (next != _state) {
      _state = next;
      _stateCtrl.add(next);
    }
  }
}
