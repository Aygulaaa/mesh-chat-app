import 'dart:typed_data';

import '../../../../core/constants/ai_constants.dart';
import '../../../../core/crypto/crypto_service.dart';
import '../../../../core/mesh/mesh_node.dart';
import '../../../../core/mesh/protocol/ai_payloads.dart';
import '../../../../core/mesh/protocol/mesh_packet.dart';
import '../../../../core/mesh/protocol/packet_payloads.dart';
import '../../../../core/utils/bytes.dart';

// PRIVACY INVARIANT (docs/ai/PLAN.md §0): nothing under data/mesh/ may
// import the chat feature. A test scans these imports.

/// A capability ad that passed the key check.
class InboundCaps {
  const InboundCaps({
    required this.senderId,
    required this.hops,
    required this.payload,
  });
  final String senderId;
  final int hops;
  final AiCapsPayload payload;
}

/// A decrypted AI message addressed to us.
class InboundAi {
  const InboundAi({
    required this.senderId,
    required this.senderPublicKey,
    required this.hops,
    required this.envelope,
  });
  final String senderId;
  final Uint8List senderPublicKey;

  /// Relays the packet went through (unauthenticated, informational).
  final int hops;
  final AiEnvelope envelope;
}

/// What the provider and the client need from the mesh. Implemented by
/// [AiMeshDataSource]; unit tests use an in-memory fake.
abstract interface class AiMeshPort {
  String get myNodeId;
  Uint8List get myPublicKey;
  bool get isRunning;
  Stream<InboundCaps> get caps;
  Stream<InboundAi> get messages;
  Future<int> sendCaps(AiCapsPayload caps);
  Future<int> send({
    required String recipientId,
    required Uint8List recipientPublicKey,
    required AiEnvelope envelope,
    int ttl,
  });
}

/// "Remote" data source of the AI feature: packs AI messages into mesh
/// packets and back. Reuses the chat's end-to-end encryption unchanged:
/// pairwise X25519 + HKDF key, AES-256-GCM, packet header as associated
/// data. Relays can see that two phones exchange AI packets (metadata), not
/// what is in them — not even whether a packet is a question or an answer.
class AiMeshDataSource implements AiMeshPort {
  AiMeshDataSource({required MeshNode node, required CryptoService crypto})
      : _node = node,
        _crypto = crypto;

  final MeshNode _node;
  final CryptoService _crypto;

  @override
  bool get isRunning => _node.isRunning;
  @override
  String get myNodeId => bytesToHex(_crypto.myNodeId);
  @override
  Uint8List get myPublicKey => _crypto.myPublicKey;

  @override
  Stream<InboundCaps> get caps => _node.inbox
      .where((p) => p.type == PacketType.aiCaps)
      .map(_openCaps)
      .where((c) => c != null)
      .cast<InboundCaps>();

  @override
  Stream<InboundAi> get messages => _node.inbox
      .where((p) => p.type == PacketType.ai)
      .asyncMap(_openAi)
      .where((m) => m != null)
      .cast<InboundAi>();

  InboundCaps? _openCaps(MeshPacket p) {
    final payload = AiCapsPayload.decode(p.payload);
    if (payload == null) return null;
    // The key must hash to the sender id, exactly like an announce.
    if (!_crypto.publicKeyMatchesNodeId(payload.publicKey, p.senderId)) {
      return null;
    }
    return InboundCaps(senderId: p.senderHex, hops: p.hops, payload: payload);
  }

  Future<InboundAi?> _openAi(MeshPacket p) async {
    final payload = EncryptedMessagePayload.decode(p.payload);
    if (payload == null) return null;
    if (!_crypto.publicKeyMatchesNodeId(payload.senderPublicKey, p.senderId)) {
      return null;
    }
    final clear = await _crypto.decryptFrom(
      peerPublicKey: payload.senderPublicKey,
      box: payload.box,
      associatedData: p.associatedData,
    );
    if (clear == null) return null;
    final env = AiEnvelope.decode(clear);
    if (env == null) return null;
    return InboundAi(
      senderId: p.senderHex,
      senderPublicKey: payload.senderPublicKey,
      hops: p.hops,
      envelope: env,
    );
  }

  /// Broadcasts our capability ad to the neighbourhood.
  @override
  Future<int> sendCaps(AiCapsPayload caps) async {
    if (!_node.isRunning) return 0;
    return _node.send(_node.createPacket(
      type: PacketType.aiCaps,
      recipientId: MeshPacket.broadcastId,
      payload: caps.encode(),
      ttl: AiConstants.capsPacketTtl,
    ));
  }

  /// Encrypts [envelope] for one phone and sends it. Returns the number of
  /// neighbours it was handed to (0 = nobody in range).
  @override
  Future<int> send({
    required String recipientId,
    required Uint8List recipientPublicKey,
    required AiEnvelope envelope,
    int ttl = AiConstants.defaultHopLimit + 1,
  }) async {
    if (!_node.isRunning) return 0;
    final template = _node.createPacket(
      type: PacketType.ai,
      recipientId: hexToBytes(recipientId),
      payload: Uint8List(0),
      ttl: ttl,
    );
    final box = await _crypto.encryptFor(
      peerPublicKey: recipientPublicKey,
      plainText: envelope.encode(),
      associatedData: template.associatedData,
    );
    final packet = MeshPacket(
      version: template.version,
      type: template.type,
      ttl: template.ttl,
      hops: template.hops,
      packetId: template.packetId,
      senderId: template.senderId,
      recipientId: template.recipientId,
      timestampMs: template.timestampMs,
      payload: EncryptedMessagePayload(
        senderPublicKey: _crypto.myPublicKey,
        box: box,
      ).encode(),
    );
    return _node.send(packet);
  }
}
