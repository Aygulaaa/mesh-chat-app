import '../../../../core/utils/result.dart';
import '../entities/mesh_status.dart';

abstract interface class MeshRepository {
  /// Requests permissions and starts advertising / scanning / relaying.
  Future<Result<void>> start();

  Future<Result<void>> stop();

  Stream<MeshStatus> watchStatus();

  MeshStatus get currentStatus;
}
