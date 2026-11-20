import 'dart:typed_data';

import '../../../../core/crypto/crypto_service.dart';
import '../../../../core/mesh/mesh_node.dart';
import '../../../../core/mesh/protocol/mesh_packet.dart';
import '../../../../core/mesh/protocol/packet_payloads.dart';

class DiscoveredPeer {
  const DiscoveredPeer({
    required this.nodeIdHex,
    required this.publicKey,
    required this.displayName,
    required this.hops,
  });

  final String nodeIdHex;
  final Uint8List publicKey;
  final String displayName;
  final int hops;
}

/// "Remote" data source of the contacts feature: turns announce packets
/// coming from the mesh into [DiscoveredPeer]s.
class PeerDiscoveryDataSource {
  PeerDiscoveryDataSource({required MeshNode node, required CryptoService crypto})
      : _node = node,
        _crypto = crypto;

  final MeshNode _node;
  final CryptoService _crypto;

  Stream<DiscoveredPeer> get discoveredPeers => _node.inbox
      .where((p) => p.type == PacketType.announce)
      .map(_parse)
      .where((p) => p != null)
      .cast<DiscoveredPeer>();

  DiscoveredPeer? _parse(MeshPacket packet) {
    final payload = AnnouncePayload.decode(packet.payload);
    if (payload == null) return null;
    // Reject announces whose key does not hash to the claimed sender id.
    if (!_crypto.publicKeyMatchesNodeId(payload.publicKey, packet.senderId)) {
      return null;
    }
    return DiscoveredPeer(
      nodeIdHex: packet.senderHex,
      publicKey: payload.publicKey,
      displayName: payload.displayName.trim(),
      hops: packet.hops,
    );
  }
}
