import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/usecase/usecase.dart';
import '../../domain/entities/mesh_status.dart';
import '../../domain/usecases/mesh_usecases.dart';

class MeshViewState extends Equatable {
  const MeshViewState({required this.status, this.error});
  final MeshStatus status;
  final String? error;

  @override
  List<Object?> get props => [status, error];
}

class MeshCubit extends Cubit<MeshViewState> {
  MeshCubit({
    required StartMesh startMesh,
    required StopMesh stopMesh,
    required WatchMeshStatus watchStatus,
  })  : _startMesh = startMesh,
        _stopMesh = stopMesh,
        super(const MeshViewState(status: MeshStatus.initial)) {
    _sub = watchStatus(const NoParams()).listen(
      (s) => emit(MeshViewState(status: s, error: state.error)),
    );
  }

  final StartMesh _startMesh;
  final StopMesh _stopMesh;
  late final StreamSubscription<MeshStatus> _sub;

  Future<void> start() async {
    final r = await _startMesh(const NoParams());
    emit(MeshViewState(status: state.status, error: r.failureOrNull?.message));
  }

  Future<void> stop() => _stopMesh(const NoParams());

  @override
  Future<void> close() async {
    await _sub.cancel();
    return super.close();
  }
}
