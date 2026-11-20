import '../../../../core/error/failures.dart';
import '../../../../core/usecase/usecase.dart';
import '../../../../core/utils/result.dart';
import '../entities/user_identity.dart';
import '../repositories/identity_repository.dart';

class GetIdentity implements UseCase<UserIdentity?, NoParams> {
  const GetIdentity(this._repo);
  final IdentityRepository _repo;

  @override
  Future<Result<UserIdentity?>> call(NoParams params) => _repo.getIdentity();
}

class CreateIdentity implements UseCase<UserIdentity, String> {
  const CreateIdentity(this._repo);
  final IdentityRepository _repo;

  /// Business rule lives in the domain: names are 1–32 characters.
  @override
  Future<Result<UserIdentity>> call(String displayName) async {
    final name = displayName.trim();
    if (name.isEmpty || name.length > 32) {
      return const Result.err(
        ValidationFailure('Name must be between 1 and 32 characters'),
      );
    }
    return _repo.createIdentity(name);
  }
}

class GetContactCard implements UseCase<String, NoParams> {
  const GetContactCard(this._repo);
  final IdentityRepository _repo;

  @override
  Future<Result<String>> call(NoParams params) => _repo.getContactCard();
}
