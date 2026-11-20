import 'dart:typed_data';

/// Events about direct neighbours.
sealed class LinkEvent {
  const LinkEvent(this.linkId);
  final String linkId;
}

/// A neighbour finished the handshake and is ready for traffic.
class LinkUp extends LinkEvent {
  const LinkUp(super.linkId, {required this.peerNodeIdHex});
  final String peerNodeIdHex;
}

class LinkDown extends LinkEvent {
  const LinkDown(super.linkId);
}

/// One frame received from a neighbour.
class LinkFrame {
  const LinkFrame(this.linkId, this.bytes);
  final String linkId;
  final Uint8List bytes;
}

enum TransportState { stopped, starting, running, bluetoothOff, unsupported }

/// Abstraction over "the radio". The mesh engine only depends on this, so:
///  * the BLE implementation can be replaced (Wi-Fi Direct, Nearby, LoRa...)
///  * the routing can be tested with an in-memory fake network.
abstract interface class MeshTransport {
  Stream<LinkEvent> get linkEvents;
  Stream<LinkFrame> get frames;
  Stream<TransportState> get state;
  TransportState get currentState;

  Future<void> start({required Uint8List localNodeId});
  Future<void> stop();

  /// Largest frame that fits in one radio operation on [linkId].
  int maxFrameSize(String linkId);

  /// Human-readable radio behind a link, e.g. "Bluetooth LE" (diagnostics).
  String describeLink(String linkId);

  Future<void> send(String linkId, Uint8List frame);
}
