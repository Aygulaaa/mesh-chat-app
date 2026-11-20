import '../../../../core/usecase/usecase.dart';
import '../../../../core/utils/result.dart';
import '../entities/mesh_status.dart';
import '../repositories/mesh_repository.dart';

class StartMesh implements UseCase<void, NoParams> {
  const StartMesh(this._repo);
  final MeshRepository _repo;

  @override
  Future<Result<void>> call(NoParams params) => _repo.start();
}

class StopMesh implements UseCase<void, NoParams> {
  const StopMesh(this._repo);
  final MeshRepository _repo;

  @override
  Future<Result<void>> call(NoParams params) => _repo.stop();
}

class WatchMeshStatus implements StreamUseCase<MeshStatus, NoParams> {
  const WatchMeshStatus(this._repo);
  final MeshRepository _repo;

  @override
  Stream<MeshStatus> call(NoParams params) => _repo.watchStatus();
}
