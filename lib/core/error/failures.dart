import 'package:equatable/equatable.dart';

/// Domain-level errors. The data layer converts exceptions into these so the
/// presentation layer never has to know about BLE, SQLite or crypto errors.
sealed class Failure extends Equatable {
  const Failure(this.message);

  final String message;

  @override
  List<Object?> get props => [message];

  @override
  String toString() => '$runtimeType: $message';
}

class StorageFailure extends Failure {
  const StorageFailure(super.message);
}

class CryptoFailure extends Failure {
  const CryptoFailure(super.message);
}

class MeshFailure extends Failure {
  const MeshFailure(super.message);
}

class PermissionFailure extends Failure {
  const PermissionFailure(super.message);
}

class ValidationFailure extends Failure {
  const ValidationFailure(super.message);
}

class NotFoundFailure extends Failure {
  const NotFoundFailure(super.message);
}

/// The public key received for a known contact does not match the pinned one.
/// This is what a man-in-the-middle attempt looks like.
class KeyMismatchFailure extends Failure {
  const KeyMismatchFailure(super.message);
}
