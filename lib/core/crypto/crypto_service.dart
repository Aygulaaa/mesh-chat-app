import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';

import '../constants/mesh_constants.dart';
import '../utils/bytes.dart';

/// Raw identity key material. Lives only in the data layer (secure storage
/// and this service). The domain layer only ever sees the public key.
class IdentityKeys {
  const IdentityKeys({required this.privateKey, required this.publicKey});

  final Uint8List privateKey;
  final Uint8List publicKey;
}

/// Result of an AEAD encryption: `nonce || ciphertext || mac` on the wire.
class SealedBox {
  const SealedBox({
    required this.nonce,
    required this.cipherText,
    required this.mac,
  });

  static const int nonceLength = 12;
  static const int macLength = 16;

  final Uint8List nonce;
  final Uint8List cipherText;
  final Uint8List mac;

  Uint8List toBytes() {
    final b = BytesBuilder(copy: false)
      ..add(nonce)
      ..add(cipherText)
      ..add(mac);
    return b.toBytes();
  }

  static SealedBox fromBytes(Uint8List bytes) {
    if (bytes.length < nonceLength + macLength) {
      throw const FormatException('Sealed box too short');
    }
    return SealedBox(
      nonce: Uint8List.sublistView(bytes, 0, nonceLength),
      cipherText:
          Uint8List.sublistView(bytes, nonceLength, bytes.length - macLength),
      mac: Uint8List.sublistView(bytes, bytes.length - macLength),
    );
  }
}

/// End-to-end encryption between exactly two people.
///
///  1. Every device owns a long-term **X25519** key pair.
///  2. The node id is `SHA-256(publicKey)[0..8]`. Because the id is derived
///     from the key, a relay cannot swap the key of a known id without the id
///     changing ("self-certifying identifiers").
///  3. For a pair (A, B) both sides compute the same ECDH secret
///     `X25519(a_priv, B_pub) == X25519(b_priv, A_pub)` and stretch it with
///     **HKDF-SHA256** into a 256-bit key. Nobody else, including the phones
///     relaying the message, can compute it.
///  4. Every message is sealed with **AES-256-GCM** using a random 96-bit
///     nonce. The routing header (ids, packet id, timestamp) is passed as
///     *associated data*, so a relay cannot tamper with it either.
class CryptoService {
  CryptoService();

  static final _x25519 = X25519();
  static final _aead = AesGcm.with256bits();
  static final _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
  static const _sha256 = DartSha256();
  static final _hkdfInfo = utf8.encode('meshchat/v1/pairwise-key');

  IdentityKeys? _identity;
  SimpleKeyPairData? _keyPair;
  Uint8List? _myNodeId;

  /// Cache of derived pairwise keys: ECDH + HKDF is the slowest step, so it
  /// is done once per contact rather than once per message.
  final Map<String, SecretKey> _pairKeyCache = {};

  /// Generates a fresh long-term identity.
  Future<IdentityKeys> generateIdentityKeys() async {
    final kp = await _x25519.newKeyPair();
    final data = await kp.extract();
    final pub = await kp.extractPublicKey();
    return IdentityKeys(
      privateKey: Uint8List.fromList(data.bytes),
      publicKey: Uint8List.fromList(pub.bytes),
    );
  }

  /// Must be called once the identity is loaded from secure storage.
  void useIdentity(IdentityKeys keys) {
    _identity = keys;
    _keyPair = SimpleKeyPairData(
      keys.privateKey,
      publicKey: SimplePublicKey(keys.publicKey, type: KeyPairType.x25519),
      type: KeyPairType.x25519,
    );
    _myNodeId = nodeIdFromPublicKey(keys.publicKey);
    _pairKeyCache.clear();
  }

  bool get hasIdentity => _identity != null;

  Uint8List get myPublicKey => _requireIdentity().publicKey;

  Uint8List get myNodeId {
    _requireIdentity();
    return _myNodeId!;
  }

  /// `SHA-256(publicKey)` truncated to [MeshConstants.nodeIdLength] bytes.
  Uint8List nodeIdFromPublicKey(List<int> publicKey) {
    final digest = _sha256.hashSync(publicKey).bytes;
    return Uint8List.fromList(digest.sublist(0, MeshConstants.nodeIdLength));
  }

  /// True if [publicKey] really belongs to [nodeId].
  bool publicKeyMatchesNodeId(List<int> publicKey, List<int> nodeId) =>
      publicKey.length == 32 &&
      bytesEqual(nodeIdFromPublicKey(publicKey), nodeId);

  /// Seals [plainText] for the owner of [peerPublicKey].
  Future<SealedBox> encryptFor({
    required Uint8List peerPublicKey,
    required Uint8List plainText,
    required Uint8List associatedData,
  }) async {
    final key = await _pairKey(peerPublicKey);
    final box = await _aead.encrypt(
      plainText,
      secretKey: key,
      nonce: _aead.newNonce(),
      aad: associatedData,
    );
    return SealedBox(
      nonce: Uint8List.fromList(box.nonce),
      cipherText: Uint8List.fromList(box.cipherText),
      mac: Uint8List.fromList(box.mac.bytes),
    );
  }

  /// Opens a box sealed by the owner of [peerPublicKey].
  /// Returns `null` if it was not encrypted for us or has been tampered with.
  Future<Uint8List?> decryptFrom({
    required Uint8List peerPublicKey,
    required SealedBox box,
    required Uint8List associatedData,
  }) async {
    try {
      final key = await _pairKey(peerPublicKey);
      final clear = await _aead.decrypt(
        SecretBox(box.cipherText, nonce: box.nonce, mac: Mac(box.mac)),
        secretKey: key,
        aad: associatedData,
      );
      return Uint8List.fromList(clear);
    } on SecretBoxAuthenticationError {
      return null;
    } on ArgumentError {
      return null;
    }
  }

  Future<SecretKey> _pairKey(Uint8List peerPublicKey) async {
    final cacheKey = bytesToHex(peerPublicKey);
    final cached = _pairKeyCache[cacheKey];
    if (cached != null) return cached;

    final shared = await _x25519.sharedSecretKey(
      keyPair: _requireKeyPair(),
      remotePublicKey: SimplePublicKey(peerPublicKey, type: KeyPairType.x25519),
    );
    final sharedBytes = await shared.extractBytes();
    // A low-order (malicious) public key yields an all-zero secret.
    if (sharedBytes.every((b) => b == 0)) {
      throw ArgumentError('Invalid peer public key');
    }

    // Salt = both node ids in a fixed (sorted) order so A and B derive the
    // exact same key regardless of who computes it.
    final mine = myNodeId;
    final theirs = nodeIdFromPublicKey(peerPublicKey);
    final ordered = compareBytes(mine, theirs) <= 0
        ? [...mine, ...theirs]
        : [...theirs, ...mine];

    final key = await _hkdf.deriveKey(
      secretKey: shared,
      nonce: ordered,
      info: _hkdfInfo,
    );
    _pairKeyCache[cacheKey] = key;
    return key;
  }

  IdentityKeys _requireIdentity() {
    final id = _identity;
    if (id == null) throw StateError('CryptoService has no identity loaded');
    return id;
  }

  SimpleKeyPairData _requireKeyPair() {
    _requireIdentity();
    return _keyPair!;
  }
}
