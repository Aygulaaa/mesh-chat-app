import 'dart:convert';
import 'dart:typed_data';

import '../../crypto/crypto_service.dart';

/// Payload of [PacketType.announce]:
/// `publicKey(32) || nameLength(1) || utf8 name`.
///
/// Announcements are public. The node id in the header is checked against
/// `SHA-256(publicKey)` so the key itself cannot be forged. The display name
/// can be anything, which is why contacts are marked "unverified" until a QR
/// scan.
class AnnouncePayload {
  const AnnouncePayload({required this.publicKey, required this.displayName});

  static const int maxNameBytes = 48;

  final Uint8List publicKey;
  final String displayName;

  Uint8List encode() {
    var name = utf8.encode(displayName);
    if (name.length > maxNameBytes) name = name.sublist(0, maxNameBytes);
    return (BytesBuilder(copy: false)
          ..add(publicKey)
          ..addByte(name.length)
          ..add(name))
        .toBytes();
  }

  static AnnouncePayload? decode(Uint8List bytes) {
    if (bytes.length < 33) return null;
    final len = bytes[32];
    if (bytes.length < 33 + len) return null;
    return AnnouncePayload(
      publicKey: Uint8List.fromList(bytes.sublist(0, 32)),
      displayName:
          utf8.decode(bytes.sublist(33, 33 + len), allowMalformed: true),
    );
  }
}

/// Payload of [PacketType.message]:
/// `senderPublicKey(32) || nonce(12) || ciphertext || mac(16)`.
///
/// The sender's public key is included so the recipient can decrypt the
/// message even if it has never heard an announce from the sender
/// (the first contact may happen many hops away).
class EncryptedMessagePayload {
  const EncryptedMessagePayload({
    required this.senderPublicKey,
    required this.box,
  });

  final Uint8List senderPublicKey;
  final SealedBox box;

  Uint8List encode() => (BytesBuilder(copy: false)
        ..add(senderPublicKey)
        ..add(box.toBytes()))
      .toBytes();

  static EncryptedMessagePayload? decode(Uint8List bytes) {
    if (bytes.length < 32 + SealedBox.nonceLength + SealedBox.macLength) {
      return null;
    }
    return EncryptedMessagePayload(
      senderPublicKey: Uint8List.fromList(bytes.sublist(0, 32)),
      box: SealedBox.fromBytes(Uint8List.fromList(bytes.sublist(32))),
    );
  }
}

/// Payload of [PacketType.ack] is a [SealedBox] whose plaintext is the
/// 16-byte packet id being acknowledged. Encrypting the receipt means a relay
/// cannot fake "delivered" ticks.
class AckPayload {
  const AckPayload(this.box);

  final SealedBox box;

  Uint8List encode() => box.toBytes();

  static AckPayload? decode(Uint8List bytes) {
    try {
      return AckPayload(SealedBox.fromBytes(bytes));
    } on FormatException {
      return null;
    }
  }
}

/// Plaintext of a [PacketType.read] receipt: `count(1) || messageId(16) * n`.
///
/// The whole thing is sealed with AES-GCM like an ACK, so relays can neither
/// read which messages were read nor fake "read" ticks. One receipt covers
/// many messages: opening a chat with 30 unread messages costs one packet.
abstract final class ReadReceiptPlaintext {
  static const int idLength = 16;

  /// Fits in one mesh packet with room to spare
  /// (44 header + 12 nonce + 16 mac + 1 + 200·16 = 3273 bytes).
  static const int maxIds = 200;

  static Uint8List encode(List<Uint8List> ids) {
    assert(ids.length <= maxIds);
    final b = BytesBuilder(copy: false)..addByte(ids.length);
    for (final id in ids) {
      b.add(id);
    }
    return b.toBytes();
  }

  static List<Uint8List>? decode(Uint8List bytes) {
    if (bytes.isEmpty) return null;
    final n = bytes[0];
    if (n == 0 || bytes.length != 1 + n * idLength) return null;
    return [
      for (var i = 0; i < n; i++)
        Uint8List.fromList(
          bytes.sublist(1 + i * idLength, 1 + (i + 1) * idLength),
        ),
    ];
  }
}

/// Payload of [PacketType.chunk]:
/// `transferId(16) || index(2) || sealed(chunk bytes)`.
///
/// The transfer id and index are in the clear so the receiver can find the
/// transfer before decrypting; both are also bound into the AES-GCM
/// associated data so they cannot be altered.
class ChunkPayload {
  const ChunkPayload({
    required this.transferId,
    required this.index,
    required this.box,
  });

  final Uint8List transferId;
  final int index;
  final SealedBox box;

  Uint8List encode() => (BytesBuilder(copy: false)
        ..add(transferId)
        ..add([(index >> 8) & 0xFF, index & 0xFF])
        ..add(box.toBytes()))
      .toBytes();

  /// Extra associated data for this chunk (appended to the header AAD).
  static Uint8List aadSuffix(Uint8List transferId, int index) =>
      Uint8List.fromList([...transferId, (index >> 8) & 0xFF, index & 0xFF]);

  static ChunkPayload? decode(Uint8List bytes) {
    if (bytes.length < 18 + SealedBox.nonceLength + SealedBox.macLength) {
      return null;
    }
    return ChunkPayload(
      transferId: Uint8List.fromList(bytes.sublist(0, 16)),
      index: (bytes[16] << 8) | bytes[17],
      box: SealedBox.fromBytes(Uint8List.fromList(bytes.sublist(18))),
    );
  }
}
