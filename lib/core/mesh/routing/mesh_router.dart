import 'dart:collection';

import '../../constants/mesh_constants.dart';
import '../protocol/mesh_packet.dart';
import 'seen_cache.dart';

/// A direct BLE neighbour: the link it is reachable on and its node id.
class Neighbor {
  const Neighbor({required this.linkId, required this.nodeIdHex});
  final String linkId;
  final String nodeIdHex;
}

/// What the node should do with a packet.
class RouteDecision {
  const RouteDecision({
    this.deliverLocally = false,
    this.forward,
    this.targetLinks = const [],
  });

  static const drop = RouteDecision();

  /// Hand the packet to the app (it is for us, or it is a broadcast).
  final bool deliverLocally;

  /// The (hop-adjusted) packet to transmit, if any.
  final MeshPacket? forward;

  /// Links to transmit [forward] on.
  final List<String> targetLinks;
}

class _BufferedPacket {
  _BufferedPacket(this.packet, this.storedAt, Set<String> alreadyHave)
      : deliveredTo = {...alreadyHave},
        size = packet.payload.length + MeshPacket.headerLength;

  final MeshPacket packet;
  final DateTime storedAt;
  final int size;

  /// Node ids that already have this packet — never resend to them.
  final Set<String> deliveredTo;
}

class _Route {
  _Route(this.linkId, this.hops, this.at);
  final String linkId;
  final int hops;
  final DateTime at;
}

/// Routing brain of a node. Pure logic: no I/O, no BLE — which is why it can
/// be unit tested with a fake network.
///
/// Strategy: **managed flooding + store-carry-forward + learned routes**.
///
///  * Every packet has a random id. A node processes each id once
///    ([SeenCache]); duplicates are dropped. This is what makes flooding
///    terminate.
///  * The TTL bounds how many hops a packet may travel.
///  * If the recipient is a direct neighbour, the packet goes only to it.
///  * **Chat traffic** (messages, ACKs, announces) is flooded to every
///    neighbour except the one it came from — robust, and cheap for small
///    packets.
///  * **Bulk traffic** (file chunks) would be too expensive to flood. Every
///    packet a node receives teaches it a route — "sender S is reachable via
///    link L in h hops" (*reverse-path learning*). Chunks follow the freshest
///    shortest learned route and only fall back to flooding when no route is
///    known.
///  * Packets for others are kept in a relay buffer. When this phone meets a
///    new neighbour, it hands over the chat packets that neighbour hasn't
///    seen, plus any file chunks addressed to that neighbour. A message can
///    "ride" on a phone that walks from one group of people to another
///    (delay-tolerant networking).
class MeshRouter {
  MeshRouter({required this.localNodeHex, DateTime Function()? clock})
      : _now = clock ?? DateTime.now,
        _seen = SeenCache(
          ttl: MeshConstants.seenCacheTtl,
          maxEntries: MeshConstants.seenCacheMaxEntries,
          clock: clock,
        );

  final String localNodeHex;
  final DateTime Function() _now;
  final SeenCache _seen;
  final LinkedHashMap<String, _BufferedPacket> _buffer = LinkedHashMap();
  int _bufferBytes = 0;
  final Map<String, _Route> _routes = {};

  /// Max tolerated clock difference between phones.
  static const _clockSkew = Duration(minutes: 10);

  int get bufferedCount {
    _evictBuffer();
    return _buffer.length;
  }

  /// Packet created by this node.
  RouteDecision onLocalSend(MeshPacket packet, List<Neighbor> neighbors) {
    _seen.markIfNew(packet.packetIdHex);
    final targets = _selectTargets(packet, neighbors, excludeLink: null);
    // Our own file chunks are not buffered: we still have the file and the
    // receiver asks for whatever it misses. Ephemeral traffic never is.
    if (!packet.type.isBulk && !packet.type.isEphemeral) {
      _store(packet, alreadyHave: {localNodeHex, ...targets.nodes});
    }
    return RouteDecision(forward: packet, targetLinks: targets.links);
  }

  /// Packet received from neighbour [from].
  RouteDecision onReceive(
    MeshPacket packet, {
    required Neighbor from,
    required List<Neighbor> neighbors,
  }) {
    if (!_isFresh(packet)) return RouteDecision.drop;
    if (packet.senderHex == localNodeHex) return RouteDecision.drop; // echo

    _learnRoute(packet, from);

    final id = packet.packetIdHex;
    if (!_seen.markIfNew(id)) {
      // Duplicate. Remember the sender already has it, then drop.
      _buffer[id]?.deliveredTo.add(from.nodeIdHex);
      // Exception: a retransmitted message / read receipt addressed to us
      // means the sender never got our ACK. Pass it up so the app can ACK
      // again.
      if (packet.recipientHex == localNodeHex && packet.type.needsAck) {
        return const RouteDecision(deliverLocally: true);
      }
      return RouteDecision.drop;
    }

    final forMe = packet.recipientHex == localNodeHex;
    final deliver = forMe || packet.isBroadcast;

    if (forMe || packet.ttl <= 1) {
      return RouteDecision(deliverLocally: deliver);
    }
    if (!MeshConstants.relayAiTraffic &&
        (packet.type == PacketType.ai || packet.type == PacketType.aiCaps)) {
      return RouteDecision(deliverLocally: deliver);
    }

    final relayed = packet.hopped();
    final targets = _selectTargets(relayed, neighbors, excludeLink: from.linkId);
    _store(
      relayed,
      alreadyHave: {
        localNodeHex,
        from.nodeIdHex,
        packet.senderHex,
        ...targets.nodes,
      },
    );
    return RouteDecision(
      deliverLocally: deliver,
      forward: targets.links.isEmpty ? null : relayed,
      targetLinks: targets.links,
    );
  }

  /// A new neighbour appeared: returns the buffered packets to hand over.
  ///
  /// Chat packets it hasn't seen go first. Bulk chunks are handed over only
  /// if they are addressed to that neighbour; pushing megabytes to every
  /// passer-by would block the link for minutes.
  List<MeshPacket> onNeighborUp(Neighbor neighbor) {
    _evictBuffer();
    final chat = <MeshPacket>[];
    final bulk = <MeshPacket>[];
    for (final entry in _buffer.values) {
      final p = entry.packet;
      if (p.type.isBulk && p.recipientHex != neighbor.nodeIdHex) continue;
      if (entry.deliveredTo.add(neighbor.nodeIdHex)) {
        (p.type.isBulk ? bulk : chat).add(p);
      }
    }
    return [...chat, ...bulk];
  }

  void onNeighborDown(String linkId) =>
      _routes.removeWhere((_, r) => r.linkId == linkId);

  // ---------------------------------------------------------------------------

  void _learnRoute(MeshPacket packet, Neighbor from) {
    final now = _now();
    final existing = _routes[packet.senderHex];
    final stale = existing == null ||
        now.difference(existing.at) > MeshConstants.routeTtl;
    if (stale || packet.hops <= existing.hops) {
      _routes[packet.senderHex] = _Route(from.linkId, packet.hops, now);
    }
  }

  ({List<String> links, Set<String> nodes}) _selectTargets(
    MeshPacket packet,
    List<Neighbor> neighbors, {
    required String? excludeLink,
  }) {
    if (!packet.isBroadcast) {
      // 1. Direct delivery when the recipient is right next to us.
      for (final n in neighbors) {
        if (n.nodeIdHex == packet.recipientHex) {
          return (links: [n.linkId], nodes: {n.nodeIdHex});
        }
      }
      // 2. Bulk and AI traffic follow a learned route if there is one.
      if (packet.type.isRouted) {
        final route = _routes[packet.recipientHex];
        if (route != null &&
            _now().difference(route.at) <= MeshConstants.routeTtl &&
            route.linkId != excludeLink) {
          final next =
              neighbors.where((n) => n.linkId == route.linkId).firstOrNull;
          if (next != null) {
            return (links: [next.linkId], nodes: {next.nodeIdHex});
          }
        }
      }
    }
    // 3. Flood.
    final links = <String>[];
    final nodes = <String>{};
    for (final n in neighbors) {
      if (n.linkId == excludeLink) continue;
      if (n.nodeIdHex == packet.senderHex) continue;
      links.add(n.linkId);
      nodes.add(n.nodeIdHex);
    }
    return (links: links, nodes: nodes);
  }

  void _store(MeshPacket packet, {required Set<String> alreadyHave}) {
    // Announcements, capability ads and AI streams are only useful now:
    // do not buffer them for store-carry-forward.
    if (packet.type.isEphemeral) return;
    if (packet.ttl <= 0) return;
    final entry = _BufferedPacket(packet, _now(), alreadyHave);
    final old = _buffer.remove(packet.packetIdHex);
    if (old != null) _bufferBytes -= old.size;
    _buffer[packet.packetIdHex] = entry;
    _bufferBytes += entry.size;
    _evictBuffer();
  }

  bool _isFresh(MeshPacket p) {
    final ts = DateTime.fromMillisecondsSinceEpoch(p.timestampMs);
    final now = _now();
    return ts.isAfter(now.subtract(MeshConstants.packetMaxAge)) &&
        ts.isBefore(now.add(_clockSkew));
  }

  void _evictBuffer() {
    final limit = _now().subtract(MeshConstants.relayBufferTtl);
    while (_buffer.isNotEmpty &&
        (_buffer.length > MeshConstants.relayBufferMaxEntries ||
            _bufferBytes > MeshConstants.relayBufferMaxBytes ||
            _buffer.values.first.storedAt.isBefore(limit))) {
      final key = _buffer.keys.first;
      _bufferBytes -= _buffer.remove(key)!.size;
    }
  }
}
