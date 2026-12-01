import 'dart:typed_data';

import 'package:equatable/equatable.dart';

import '../../constants/mesh_constants.dart';
import '../../utils/bytes.dart';

enum PacketType {
  /// Broadcast "I am here, this is my public key and name".
  announce(1),

  /// End-to-end encrypted chat message.
  message(2),

  /// End-to-end encrypted delivery receipt.
  ack(3),

  /// One encrypted piece of a file transfer (photo, video, voice, file).
  chunk(4),

  /// Encrypted "please resend these chunks" from the receiver of a file.
  chunkRequest(5),

  /// End-to-end encrypted read receipt: "I have read these messages".
  /// ACKed like a message so it is delivered reliably. Older app versions
  /// don't know this code and simply drop it.
  read(6),

  /// Public broadcast: "I share my on-device AI model" (model, load,
  /// battery). See `AiCapsPayload`. Older app versions drop it.
  aiCaps(7),

  /// End-to-end encrypted distributed-inference traffic (request, streamed
  /// answer, cancel, …). The kind is inside the ciphertext, so relays cannot
  /// tell a question from an answer. See `AiEnvelope`.
  ai(8);

  /// Bulk traffic: large volume, routed along learned paths when possible
  /// instead of being flooded to everyone.
  bool get isBulk => this == chunk || this == chunkRequest;

  /// Follows a learned route when one is known (falls back to flooding).
  /// AI answers stream several packets per second back to one requester:
  /// flooding them would load every phone in range.
  bool get isRouted => isBulk || this == ai;

  /// Only useful right now: never kept in the store-carry-forward buffer
  /// (an AI token stream replayed 20 minutes later is noise, and capability
  /// ads are periodic like announces).
  bool get isEphemeral => this == announce || this == aiCaps || this == ai;

  /// Packets the sender retransmits until it gets an ACK. A duplicate of one
  /// of these addressed to us means our ACK was lost, so it must reach the
  /// app again (instead of being swallowed by the duplicate filter).
  bool get needsAck => this == message || this == read;

  const PacketType(this.code);
  final int code;

  static PacketType? fromCode(int code) {
    for (final t in values) {
      if (t.code == code) return t;
    }
    return null;
  }
}

/// A routable mesh packet.
///
/// Wire layout (big endian), 44-byte header followed by the payload:
///
/// ```
/// offset size field
/// 0      1    version
/// 1      1    type            (PacketType.code)
/// 2      1    ttl             (decremented by every relay — NOT authenticated)
/// 3      1    hops            (incremented by every relay — NOT authenticated)
/// 4      16   packetId        (random, used for de-duplication)
/// 20     8    senderId
/// 28     8    recipientId     (all 0xFF = broadcast)
/// 36     8    timestamp ms since epoch (set by the sender)
/// 44     ...  payload
/// ```
///
/// Relays may only touch `ttl` and `hops`. Everything else is covered by the
/// AES-GCM associated data (see [associatedData]) so tampering is detected.
class MeshPacket extends Equatable {
  const MeshPacket({
    required this.type,
    required this.ttl,
    required this.hops,
    required this.packetId,
    required this.senderId,
    required this.recipientId,
    required this.timestampMs,
    required this.payload,
    this.version = MeshConstants.protocolVersion,
  });

  static const int headerLength = 44;
  static const int packetIdLength = 16;
  static final Uint8List broadcastId =
      Uint8List.fromList(List.filled(MeshConstants.nodeIdLength, 0xFF));

  final int version;
  final PacketType type;
  final int ttl;
  final int hops;
  final Uint8List packetId;
  final Uint8List senderId;
  final Uint8List recipientId;
  final int timestampMs;
  final Uint8List payload;

  String get packetIdHex => bytesToHex(packetId);
  String get senderHex => bytesToHex(senderId);
  String get recipientHex => bytesToHex(recipientId);
  bool get isBroadcast => bytesEqual(recipientId, broadcastId);

  /// Copy used by relays.
  MeshPacket hopped() => MeshPacket(
        version: version,
        type: type,
        ttl: ttl - 1,
        hops: hops + 1,
        packetId: packetId,
        senderId: senderId,
        recipientId: recipientId,
        timestampMs: timestampMs,
        payload: payload,
      );

  /// The immutable part of the header, bound to the ciphertext as AES-GCM
  /// associated data.
  Uint8List get associatedData => associatedDataFor(
        version: version,
        type: type,
        packetId: packetId,
        senderId: senderId,
        recipientId: recipientId,
        timestampMs: timestampMs,
      );

  static Uint8List associatedDataFor({
    required int version,
    required PacketType type,
    required Uint8List packetId,
    required Uint8List senderId,
    required Uint8List recipientId,
    required int timestampMs,
  }) {
    final b = BytesBuilder(copy: false)
      ..addByte(version)
      ..addByte(type.code)
      ..add(packetId)
      ..add(senderId)
      ..add(recipientId);
    final ts = ByteData(8)..setInt64(0, timestampMs);
    b.add(ts.buffer.asUint8List());
    return b.toBytes();
  }

  Uint8List encode() {
    final out = Uint8List(headerLength + payload.length);
    final bd = ByteData.sublistView(out);
    bd
      ..setUint8(0, version)
      ..setUint8(1, type.code)
      ..setUint8(2, ttl.clamp(0, 255))
      ..setUint8(3, hops.clamp(0, 255));
    out.setRange(4, 20, packetId);
    out.setRange(20, 28, senderId);
    out.setRange(28, 36, recipientId);
    bd.setInt64(36, timestampMs);
    out.setRange(headerLength, out.length, payload);
    return out;
  }

  /// Returns `null` for anything malformed — never throws on network input.
  static MeshPacket? decode(Uint8List bytes) {
    if (bytes.length < headerLength) return null;
    final bd = ByteData.sublistView(bytes);
    final version = bd.getUint8(0);
    if (version != MeshConstants.protocolVersion) return null;
    final type = PacketType.fromCode(bd.getUint8(1));
    if (type == null) return null;
    return MeshPacket(
      version: version,
      type: type,
      ttl: bd.getUint8(2),
      hops: bd.getUint8(3),
      packetId: Uint8List.fromList(bytes.sublist(4, 20)),
      senderId: Uint8List.fromList(bytes.sublist(20, 28)),
      recipientId: Uint8List.fromList(bytes.sublist(28, 36)),
      timestampMs: bd.getInt64(36),
      payload: Uint8List.fromList(bytes.sublist(headerLength)),
    );
  }

  @override
  List<Object?> get props => [
        version,
        type,
        ttl,
        hops,
        packetIdHex,
        senderHex,
        recipientHex,
        timestampMs,
        bytesToHex(payload),
      ];
}
