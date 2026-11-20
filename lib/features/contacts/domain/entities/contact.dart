import 'dart:typed_data';

import 'package:equatable/equatable.dart';

import '../../../../core/utils/bytes.dart';

/// Another person on the mesh.
class Contact extends Equatable {
  const Contact({
    required this.id,
    required this.publicKey,
    required this.displayName,
    required this.isVerified,
    this.lastSeen,
  });

  /// Node id (hex). Derived from [publicKey], so it doubles as a key pin.
  final String id;
  final Uint8List publicKey;
  final String displayName;

  /// `true` once the key was confirmed by scanning their QR code in person.
  /// `false` = learned over the mesh (trust on first use).
  final bool isVerified;

  /// Last time we heard an announce from them (directly or via relays).
  final DateTime? lastSeen;

  String get fingerprint => formatFingerprint(id);

  Contact copyWith({String? displayName, bool? isVerified, DateTime? lastSeen}) =>
      Contact(
        id: id,
        publicKey: publicKey,
        displayName: displayName ?? this.displayName,
        isVerified: isVerified ?? this.isVerified,
        lastSeen: lastSeen ?? this.lastSeen,
      );

  @override
  List<Object?> get props => [id, displayName, isVerified, lastSeen];
}
