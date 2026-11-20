import 'dart:async';

import '../../../../core/background/background_service.dart';
import '../../../../core/crypto/crypto_service.dart';
import '../../../../core/error/failures.dart';
import '../../../../core/mesh/mesh_node.dart';
import '../../../../core/mesh/protocol/packet_payloads.dart';
import '../../../../core/mesh/transport/mesh_transport.dart';
import '../../../../core/permissions/permission_service.dart';
import '../../../../core/utils/result.dart';
import '../../../identity/domain/repositories/identity_repository.dart';
import '../../domain/entities/mesh_status.dart';
import '../../domain/repositories/mesh_repository.dart';

class MeshRepositoryImpl implements MeshRepository {
  MeshRepositoryImpl({
    required MeshNode node,
    required PermissionService permissions,
    required IdentityRepository identity,
    required CryptoService crypto,
    required BackgroundService background,
  })  : _node = node,
        _background = background,
        _permissions = permissions,
        _identity = identity,
        _crypto = crypto {
    _node.status.listen((s) => _emit(_map(s)));
  }

  final MeshNode _node;
  final PermissionService _permissions;
  final IdentityRepository _identity;
  final CryptoService _crypto;
  final BackgroundService _background;

  final _status = StreamController<MeshStatus>.broadcast();
  MeshStatus _current = MeshStatus.initial;
  bool _permissionDenied = false;

  @override
  MeshStatus get currentStatus => _current;

  @override
  Stream<MeshStatus> watchStatus() async* {
    yield _current;
    yield* _status.stream;
  }

  @override
  Future<Result<void>> start() async {
    if (_node.isRunning) return const Result.ok(null);

    final granted = await _permissions.requestBluetoothPermissions();
    if (!granted) {
      _permissionDenied = true;
      _emit(const MeshStatus(state: MeshState.permissionDenied));
      return const Result.err(
        PermissionFailure('Bluetooth permission is required for the mesh'),
      );
    }
    _permissionDenied = false;

    final me = (await _identity.getIdentity()).valueOrNull;
    if (me == null) {
      return const Result.err(NotFoundFailure('Create an identity first'));
    }
    try {
      _emit(const MeshStatus(state: MeshState.starting));
      await _node.start(
        localNodeId: _crypto.myNodeId,
        announcePayload: AnnouncePayload(
          publicKey: me.publicKey,
          displayName: me.displayName,
        ).encode(),
      );
      // Android: stay alive in the background to relay and to notify about
      // new messages. Started from here because the mesh is started while
      // the app is on screen (Android forbids starting it from background).
      await _background.start();
      return const Result.ok(null);
    } catch (e) {
      _emit(const MeshStatus(state: MeshState.stopped));
      return Result.err(MeshFailure('Could not start mesh: $e'));
    }
  }

  @override
  Future<Result<void>> stop() async {
    try {
      await _node.stop();
      await _background.stop();
      return const Result.ok(null);
    } catch (e) {
      return Result.err(MeshFailure('$e'));
    }
  }

  MeshStatus _map(MeshNodeStatus s) {
    final state = _permissionDenied
        ? MeshState.permissionDenied
        : switch (s.transportState) {
            TransportState.stopped => MeshState.stopped,
            TransportState.starting => MeshState.starting,
            TransportState.running => MeshState.running,
            TransportState.bluetoothOff => MeshState.bluetoothOff,
            TransportState.unsupported => MeshState.unsupported,
          };
    return MeshStatus(
      state: state,
      neighborIds: s.neighbors.map((n) => n.nodeIdHex).toList(),
      bufferedPackets: s.bufferedPackets,
    );
  }

  void _emit(MeshStatus s) {
    _current = s;
    _status.add(s);
  }
}
