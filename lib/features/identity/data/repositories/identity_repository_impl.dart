import '../../../../core/contact_card/contact_card.dart';
import '../../../../core/crypto/crypto_service.dart';
import '../../../../core/error/failures.dart';
import '../../../../core/utils/bytes.dart';
import '../../../../core/utils/result.dart';
import '../../domain/entities/user_identity.dart';
import '../../domain/repositories/identity_repository.dart';
import '../datasources/identity_local_data_source.dart';

class IdentityRepositoryImpl implements IdentityRepository {
  IdentityRepositoryImpl({
    required IdentityLocalDataSource local,
    required CryptoService crypto,
  })  : _local = local,
        _crypto = crypto;

  final IdentityLocalDataSource _local;
  final CryptoService _crypto;
  UserIdentity? _cached;

  @override
  Future<Result<UserIdentity?>> getIdentity() async {
    if (_cached != null) return Result.ok(_cached);
    try {
      final stored = await _local.read();
      if (stored == null) return const Result.ok(null);
      return Result.ok(_activate(stored));
    } catch (e) {
      return Result.err(StorageFailure('Could not read identity: $e'));
    }
  }

  @override
  Future<Result<UserIdentity>> createIdentity(String displayName) async {
    try {
      final keys = await _crypto.generateIdentityKeys();
      final stored = StoredIdentity(keys: keys, displayName: displayName);
      await _local.write(stored);
      return Result.ok(_activate(stored));
    } catch (e) {
      return Result.err(StorageFailure('Could not create identity: $e'));
    }
  }

  @override
  Future<Result<String>> getContactCard() async {
    final id = _cached;
    if (id == null) return const Result.err(NotFoundFailure('No identity'));
    return Result.ok(ContactCard(
      nodeIdHex: id.nodeId,
      publicKey: id.publicKey,
      displayName: id.displayName,
    ).encode());
  }

  UserIdentity _activate(StoredIdentity stored) {
    _crypto.useIdentity(stored.keys);
    return _cached = UserIdentity(
      nodeId: bytesToHex(_crypto.myNodeId),
      displayName: stored.displayName,
      publicKey: stored.keys.publicKey,
    );
  }
}
