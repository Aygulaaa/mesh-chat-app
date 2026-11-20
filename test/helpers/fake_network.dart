import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:mesh_chat_app/core/mesh/transport/mesh_transport.dart';
import 'package:mesh_chat_app/core/utils/bytes.dart';

/// In-memory replacement for BLE. Lets tests build any topology
/// (`radio.link(a, b)`) and check that packets hop across it.
class FakeRadio {
  /// Default BLE MTU payload (20 bytes) so fragmentation is exercised.
  FakeRadio({this.mtu = 20, this.dropRate = 0, int seed = 1})
      : random = Random(seed);
  final int mtu;

  /// Fraction of frames silently lost, to simulate a bad radio.
  double dropRate;
  final Random random;

  void link(FakeTransport a, FakeTransport b) {
    final aToB = 'link-${a.name}-${b.name}';
    final bToA = 'link-${b.name}-${a.name}';
    a._peers[aToB] = (b, bToA);
    b._peers[bToA] = (a, aToB);
    a._events.add(LinkUp(aToB, peerNodeIdHex: b.nodeHex));
    b._events.add(LinkUp(bToA, peerNodeIdHex: a.nodeHex));
  }

  void unlink(FakeTransport a, FakeTransport b) {
    final aToB = 'link-${a.name}-${b.name}';
    final bToA = 'link-${b.name}-${a.name}';
    if (a._peers.remove(aToB) != null) a._events.add(LinkDown(aToB));
    if (b._peers.remove(bToA) != null) b._events.add(LinkDown(bToA));
  }
}

class FakeTransport implements MeshTransport {
  FakeTransport(this.name, this.radio);

  final String name;
  final FakeRadio radio;
  String nodeHex = '';
  int framesSent = 0;

  final _events = StreamController<LinkEvent>.broadcast();
  final _frames = StreamController<LinkFrame>.broadcast();
  final _state = StreamController<TransportState>.broadcast();
  final Map<String, (FakeTransport, String)> _peers = {};

  @override
  Stream<LinkEvent> get linkEvents => _events.stream;
  @override
  Stream<LinkFrame> get frames => _frames.stream;
  @override
  Stream<TransportState> get state => _state.stream;
  @override
  TransportState currentState = TransportState.stopped;

  @override
  Future<void> start({required Uint8List localNodeId}) async {
    nodeHex = bytesToHex(localNodeId);
    currentState = TransportState.running;
    _state.add(currentState);
  }

  @override
  Future<void> stop() async {
    currentState = TransportState.stopped;
  }

  @override
  int maxFrameSize(String linkId) => radio.mtu;

  @override
  String describeLink(String linkId) => 'Fake radio';

  @override
  Future<void> send(String linkId, Uint8List frame) async {
    final peer = _peers[linkId];
    if (peer == null) throw StateError('no link $linkId');
    framesSent++;
    if (radio.dropRate > 0 && radio.random.nextDouble() < radio.dropRate) {
      return; // lost in the air
    }
    final (other, remoteLink) = peer;
    // Deliver asynchronously, like a real radio.
    scheduleMicrotask(
      () => other._frames.add(LinkFrame(remoteLink, Uint8List.fromList(frame))),
    );
  }
}

/// Lets all queued microtasks / stream events run.
Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 60));
