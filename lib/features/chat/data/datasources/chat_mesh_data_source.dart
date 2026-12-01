import 'dart:typed_data';

import '../../../../core/crypto/crypto_service.dart';
import '../../../../core/mesh/mesh_node.dart';
import '../../../../core/mesh/protocol/mesh_packet.dart';
import '../../../../core/mesh/protocol/message_content.dart';
import '../../../../core/mesh/protocol/packet_payloads.dart';
import '../../../../core/mesh/routing/mesh_router.dart';
import '../../../../core/utils/binary.dart';
import '../../../../core/utils/bytes.dart';

/// A message that was decrypted successfully.
class DecryptedMessage {
  const DecryptedMessage({
    required this.packet,
    required this.senderPublicKey,
    required this.content,
  });

  final MeshPacket packet;
  final Uint8List senderPublicKey;
  final MessageContent content;
}

/// A decrypted file chunk.
class DecryptedChunk {
  const DecryptedChunk(this.transferIdHex, this.index, this.data);
  final String transferIdHex;
  final int index;
  final Uint8List data;
}

/// A decrypted "resend these chunks" request.
class ChunkRequest {
  const ChunkRequest(this.transferIdHex, this.ranges);
  final String transferIdHex;
  final List<(int, int)> ranges;
}

/// "Remote" data source of the chat feature. Knows how chat content is
/// encrypted and packed into mesh packets; the repository never touches
/// bytes or crypto directly.
class ChatMeshDataSource {
  ChatMeshDataSource({required MeshNode node, required CryptoService crypto})
      : _node = node,
        _crypto = crypto;

  final MeshNode _node;
  final CryptoService _crypto;

  /// Chat traffic addressed to us (no announces, no AI traffic).
  Stream<MeshPacket> get incoming => _node.inbox.where((p) => _chatTypes.contains(p.type));

  static const _chatTypes = {
    PacketType.message,
    PacketType.ack,
    PacketType.chunk,
    PacketType.chunkRequest,
    PacketType.read,
  };

  Stream<Neighbor> get neighborJoined => _node.neighborJoined;

  bool get hasNeighbors => _node.neighbors.isNotEmpty;

  // ---------------------------------------------------------------- messages

  /// Encrypts [content] for the recipient and wraps it in a packet.
  Future<MeshPacket> buildMessage({
    required String recipientIdHex,
    required Uint8List recipientPublicKey,
    required MessageContent content,
  }) async {
    // Header first: it is bound into the ciphertext as associated data.
    final template = _template(PacketType.message, hexToBytes(recipientIdHex));
    final box = await _crypto.encryptFor(
      peerPublicKey: recipientPublicKey,
      plainText: content.encode(),
      associatedData: template.associatedData,
    );
    return _withPayload(
      template,
      EncryptedMessagePayload(senderPublicKey: _crypto.myPublicKey, box: box)
          .encode(),
    );
  }

  /// Verifies and decrypts an incoming message packet. `null` = reject.
  Future<DecryptedMessage?> openMessage(MeshPacket packet) async {
    final payload = EncryptedMessagePayload.decode(packet.payload);
    if (payload == null) return null;
    // The embedded key must hash to the sender id in the header.
    if (!_crypto.publicKeyMatchesNodeId(
        payload.senderPublicKey, packet.senderId)) {
      return null;
    }
    final clear = await _crypto.decryptFrom(
      peerPublicKey: payload.senderPublicKey,
      box: payload.box,
      associatedData: packet.associatedData,
    );
    if (clear == null) return null;
    final content = MessageContent.decode(clear);
    if (content == null) return null;
    return DecryptedMessage(
      packet: packet,
      senderPublicKey: payload.senderPublicKey,
      content: content,
    );
  }

  // -------------------------------------------------------------------- acks

  /// Encrypted delivery receipt for message [messageIdHex].
  Future<MeshPacket> buildAck({
    required String messageIdHex,
    required String recipientIdHex,
    required Uint8List recipientPublicKey,
  }) async {
    final template = _template(PacketType.ack, hexToBytes(recipientIdHex));
    final box = await _crypto.encryptFor(
      peerPublicKey: recipientPublicKey,
      plainText: hexToBytes(messageIdHex),
      associatedData: template.associatedData,
    );
    return _withPayload(template, AckPayload(box).encode());
  }

  /// Returns the acknowledged message id (hex) or `null` if invalid.
  Future<String?> openAck(MeshPacket packet, Uint8List senderPublicKey) async {
    final ack = AckPayload.decode(packet.payload);
    if (ack == null) return null;
    final clear = await _crypto.decryptFrom(
      peerPublicKey: senderPublicKey,
      box: ack.box,
      associatedData: packet.associatedData,
    );
    if (clear == null || clear.length != MeshPacket.packetIdLength) return null;
    return bytesToHex(clear);
  }

  // ----------------------------------------------------------- read receipts

  /// Encrypted "I have read these messages" (at most
  /// [ReadReceiptPlaintext.maxIds] ids per packet).
  Future<MeshPacket> buildReadReceipt({
    required List<String> messageIdsHex,
    required String recipientIdHex,
    required Uint8List recipientPublicKey,
  }) async {
    final template = _template(PacketType.read, hexToBytes(recipientIdHex));
    final box = await _crypto.encryptFor(
      peerPublicKey: recipientPublicKey,
      plainText: ReadReceiptPlaintext.encode(
        messageIdsHex.map(hexToBytes).toList(),
      ),
      associatedData: template.associatedData,
    );
    return _withPayload(template, box.toBytes());
  }

  /// Returns the ids (hex) of the messages the sender has read, or `null`
  /// if the receipt is forged or malformed.
  Future<List<String>?> openReadReceipt(
    MeshPacket packet,
    Uint8List senderPublicKey,
  ) async {
    try {
      final clear = await _crypto.decryptFrom(
        peerPublicKey: senderPublicKey,
        box: SealedBox.fromBytes(packet.payload),
        associatedData: packet.associatedData,
      );
      if (clear == null) return null;
      return ReadReceiptPlaintext.decode(clear)?.map(bytesToHex).toList();
    } on FormatException {
      return null;
    }
  }

  // ------------------------------------------------------------------ chunks

  /// Peeks at the transfer id of a chunk without decrypting it.
  String? chunkTransferId(MeshPacket packet) {
    final c = ChunkPayload.decode(packet.payload);
    return c == null ? null : bytesToHex(c.transferId);
  }

  Future<MeshPacket> buildChunk({
    required String recipientIdHex,
    required Uint8List recipientPublicKey,
    required String transferIdHex,
    required int index,
    required Uint8List data,
  }) async {
    final transferId = hexToBytes(transferIdHex);
    final template = _template(PacketType.chunk, hexToBytes(recipientIdHex));
    final box = await _crypto.encryptFor(
      peerPublicKey: recipientPublicKey,
      plainText: data,
      associatedData: Uint8List.fromList([
        ...template.associatedData,
        ...ChunkPayload.aadSuffix(transferId, index),
      ]),
    );
    return _withPayload(
      template,
      ChunkPayload(transferId: transferId, index: index, box: box).encode(),
    );
  }

  Future<DecryptedChunk?> openChunk(
    MeshPacket packet,
    Uint8List senderPublicKey,
  ) async {
    final c = ChunkPayload.decode(packet.payload);
    if (c == null) return null;
    final clear = await _crypto.decryptFrom(
      peerPublicKey: senderPublicKey,
      box: c.box,
      associatedData: Uint8List.fromList([
        ...packet.associatedData,
        ...ChunkPayload.aadSuffix(c.transferId, c.index),
      ]),
    );
    if (clear == null) return null;
    return DecryptedChunk(bytesToHex(c.transferId), c.index, clear);
  }

  /// Plaintext: `transferId(16) n(1) [start(2) count(2)] * n`.
  Future<MeshPacket> buildChunkRequest({
    required String recipientIdHex,
    required Uint8List recipientPublicKey,
    required String transferIdHex,
    required List<(int, int)> ranges,
  }) async {
    final w = ByteWriter()
      ..raw(hexToBytes(transferIdHex))
      ..u8(ranges.length.clamp(0, 255));
    for (final (start, count) in ranges.take(255)) {
      w
        ..u16(start)
        ..u16(count);
    }
    final template =
        _template(PacketType.chunkRequest, hexToBytes(recipientIdHex));
    final box = await _crypto.encryptFor(
      peerPublicKey: recipientPublicKey,
      plainText: w.toBytes(),
      associatedData: template.associatedData,
    );
    return _withPayload(template, box.toBytes());
  }

  Future<ChunkRequest?> openChunkRequest(
    MeshPacket packet,
    Uint8List senderPublicKey,
  ) async {
    try {
      final clear = await _crypto.decryptFrom(
        peerPublicKey: senderPublicKey,
        box: SealedBox.fromBytes(packet.payload),
        associatedData: packet.associatedData,
      );
      if (clear == null) return null;
      final r = ByteReader(clear);
      final id = bytesToHex(r.raw(16));
      final n = r.u8();
      return ChunkRequest(id, [for (var i = 0; i < n; i++) (r.u16(), r.u16())]);
    } on FormatException {
      return null;
    }
  }

  // --------------------------------------------------------------- transport

  /// Returns the number of neighbours the packet was handed to.
  Future<int> send(MeshPacket packet) => _node.send(packet);

  Future<int> resend(Uint8List wire) async {
    final packet = MeshPacket.decode(wire);
    return packet == null ? 0 : _node.resend(packet);
  }

  MeshPacket _template(PacketType type, Uint8List recipient) =>
      _node.createPacket(type: type, recipientId: recipient, payload: Uint8List(0));

  MeshPacket _withPayload(MeshPacket t, Uint8List payload) => MeshPacket(
        version: t.version,
        type: t.type,
        ttl: t.ttl,
        hops: t.hops,
        packetId: t.packetId,
        senderId: t.senderId,
        recipientId: t.recipientId,
        timestampMs: t.timestampMs,
        payload: payload,
      );
}
