import 'dart:typed_data';

export '../../../utils/serial_queue.dart';

/// Which side of the GATT connection this phone plays on a link.
enum LinkRole {
  /// We scanned and connected to them (we are the GATT client).
  central,

  /// They connected to our GATT server.
  peripheral,
}

/// Low-level events produced by [BleCentralManager] / [BlePeripheralServer]
/// before the mesh handshake.
sealed class RawLinkEvent {
  const RawLinkEvent(this.linkId);
  final String linkId;
}

class RawLinkConnected extends RawLinkEvent {
  const RawLinkConnected(super.linkId, this.role);
  final LinkRole role;
}

class RawLinkDisconnected extends RawLinkEvent {
  const RawLinkDisconnected(super.linkId);
}

class RawLinkData extends RawLinkEvent {
  const RawLinkData(super.linkId, this.bytes);
  final Uint8List bytes;
}
