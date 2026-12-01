import 'dart:typed_data';

import 'package:equatable/equatable.dart';

/// A nearby phone that shares its model (from an AI_CAPS advertisement).
class ProviderCapability extends Equatable {
  const ProviderCapability({
    required this.nodeId,
    required this.publicKey,
    required this.modelId,
    required this.maxContext,
    required this.batteryPercent,
    required this.isCharging,
    required this.accepting,
    required this.queueLength,
    required this.queueCapacity,
    required this.contentHash,
    required this.canRetrieve,
    required this.hops,
    required this.adSeq,
    required this.seenAt,
    this.name,
  });

  final String nodeId;
  final Uint8List publicKey;
  final String modelId;
  final int maxContext;
  final int? batteryPercent;
  final bool isCharging;
  final bool accepting;
  final int queueLength;
  final int queueCapacity;

  /// Hash of its bundled knowledge base (hex); equal hash = same chunk ids.
  final String contentHash;

  /// Has an embedding index, so it can retrieve for us.
  final bool canRetrieve;

  /// Relays between us and it (0 = direct neighbour).
  final int hops;
  final int adSeq;
  final DateTime seenAt;

  /// Contact name, if we know this phone.
  final String? name;

  String get displayName => (name != null && name!.trim().isNotEmpty)
      ? name!
      : 'Nearby phone ${nodeId.substring(0, nodeId.length.clamp(0, 4)).toUpperCase()}';

  ProviderCapability withName(String? n) => ProviderCapability(
        nodeId: nodeId,
        publicKey: publicKey,
        modelId: modelId,
        maxContext: maxContext,
        batteryPercent: batteryPercent,
        isCharging: isCharging,
        accepting: accepting,
        queueLength: queueLength,
        queueCapacity: queueCapacity,
        contentHash: contentHash,
        canRetrieve: canRetrieve,
        hops: hops,
        adSeq: adSeq,
        seenAt: seenAt,
        name: n,
      );

  @override
  List<Object?> get props => [
        nodeId,
        modelId,
        batteryPercent,
        isCharging,
        accepting,
        queueLength,
        hops,
        adSeq,
        name,
      ];
}
