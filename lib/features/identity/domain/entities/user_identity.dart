import 'dart:typed_data';

import 'package:equatable/equatable.dart';

import '../../../../core/utils/bytes.dart';

/// The local user. Only public information: the private key never leaves
/// the data layer.
class UserIdentity extends Equatable {
  const UserIdentity({
    required this.nodeId,
    required this.displayName,
    required this.publicKey,
  });

  /// Hex of `SHA-256(publicKey)[0..8]` — the address on the mesh.
  final String nodeId;
  final String displayName;
  final Uint8List publicKey;

  /// Human-comparable fingerprint, e.g. `A1B2 C3D4 E5F6 0718`.
  String get fingerprint => formatFingerprint(nodeId);

  @override
  List<Object?> get props => [nodeId, displayName];
}
