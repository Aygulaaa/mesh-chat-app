import '../../../../core/utils/result.dart';
import '../entities/user_identity.dart';

/// Contract implemented by the data layer. The domain layer only knows this
/// interface — not secure storage or crypto libraries.
abstract interface class IdentityRepository {
  /// Loads the identity (and activates its keys). `null` on first launch.
  Future<Result<UserIdentity?>> getIdentity();

  /// Generates a new key pair and stores it.
  Future<Result<UserIdentity>> createIdentity(String displayName);

  /// The text encoded in "my QR code".
  Future<Result<String>> getContactCard();
}
