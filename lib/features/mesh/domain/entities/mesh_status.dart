import 'package:equatable/equatable.dart';

enum MeshState {
  stopped,
  starting,
  running,
  bluetoothOff,
  permissionDenied,
  unsupported,
}

/// What the UI needs to know about the local mesh node.
class MeshStatus extends Equatable {
  const MeshStatus({
    required this.state,
    this.neighborIds = const [],
    this.bufferedPackets = 0,
  });

  static const initial = MeshStatus(state: MeshState.stopped);

  final MeshState state;

  /// Node ids of phones directly connected over BLE right now.
  final List<String> neighborIds;

  /// Packets carried for other people (store-carry-forward).
  final int bufferedPackets;

  int get neighborCount => neighborIds.length;

  @override
  List<Object?> get props => [state, neighborIds, bufferedPackets];
}
