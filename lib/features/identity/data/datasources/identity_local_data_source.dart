import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../../../core/crypto/crypto_service.dart';

class StoredIdentity {
  const StoredIdentity({required this.keys, required this.displayName});
  final IdentityKeys keys;
  final String displayName;
}

/// Persists the identity key pair in the platform keystore
/// (Android Keystore-backed encryption / iOS Keychain).
class IdentityLocalDataSource {
  IdentityLocalDataSource(this._storage);

  final FlutterSecureStorage _storage;

  static const _kPrivate = 'identity.private_key';
  static const _kPublic = 'identity.public_key';
  static const _kName = 'identity.display_name';

  Future<StoredIdentity?> read() async {
    final priv = await _storage.read(key: _kPrivate);
    final pub = await _storage.read(key: _kPublic);
    final name = await _storage.read(key: _kName);
    if (priv == null || pub == null || name == null) return null;
    return StoredIdentity(
      keys: IdentityKeys(
        privateKey: Uint8List.fromList(base64.decode(priv)),
        publicKey: Uint8List.fromList(base64.decode(pub)),
      ),
      displayName: name,
    );
  }

  Future<void> write(StoredIdentity identity) async {
    await _storage.write(
      key: _kPrivate,
      value: base64.encode(identity.keys.privateKey),
    );
    await _storage.write(
      key: _kPublic,
      value: base64.encode(identity.keys.publicKey),
    );
    await _storage.write(key: _kName, value: identity.displayName);
  }
}
