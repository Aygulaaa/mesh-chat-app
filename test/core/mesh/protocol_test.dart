import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mesh_chat_app/core/mesh/protocol/fragmenter.dart';
import 'package:mesh_chat_app/core/mesh/protocol/mesh_packet.dart';
import 'package:mesh_chat_app/core/mesh/protocol/packet_payloads.dart';
import 'package:mesh_chat_app/core/utils/bytes.dart';
import 'package:mesh_chat_app/features/chat/domain/entities/chat_message.dart';

MeshPacket samplePacket({int payloadSize = 100}) => MeshPacket(
      type: PacketType.message,
      ttl: 7,
      hops: 0,
      packetId: randomBytes(16),
      senderId: randomBytes(8),
      recipientId: randomBytes(8),
      timestampMs: DateTime.now().millisecondsSinceEpoch,
      payload: randomBytes(payloadSize),
    );

void main() {
  group('MeshPacket', () {
    test('encode/decode round trip', () {
      final p = samplePacket();
      expect(MeshPacket.decode(p.encode()), p);
    });

    test('malformed input returns null instead of throwing', () {
      expect(MeshPacket.decode(Uint8List(5)), isNull);
      final bad = samplePacket().encode()..[0] = 99; // wrong version
      expect(MeshPacket.decode(bad), isNull);
    });

    test('hopped() changes only ttl/hops, so associated data is stable', () {
      final p = samplePacket();
      final h = p.hopped();
      expect(h.ttl, p.ttl - 1);
      expect(h.hops, p.hops + 1);
      expect(h.associatedData, p.associatedData);
    });
  });

  group('Read receipts', () {
    test('plaintext round trip and rejects malformed input', () {
      final ids = [for (var i = 0; i < 3; i++) randomBytes(16)];
      final decoded =
          ReadReceiptPlaintext.decode(ReadReceiptPlaintext.encode(ids))!;
      expect(decoded.map(bytesToHex), ids.map(bytesToHex));
      expect(ReadReceiptPlaintext.decode(Uint8List(0)), isNull);
      expect(ReadReceiptPlaintext.decode(Uint8List.fromList([0])), isNull);
      // Count says 2, only one id present.
      expect(
        ReadReceiptPlaintext.decode(Uint8List.fromList([2, ...ids[0]])),
        isNull,
      );
    });

    test('read packets are retried like messages', () {
      expect(PacketType.read.needsAck, isTrue);
      expect(PacketType.message.needsAck, isTrue);
      expect(PacketType.ack.needsAck, isFalse);
      expect(PacketType.read.isBulk, isFalse);
    });
  });

  group('MessageStatus', () {
    // Statuses are stored by index in SQLite: existing values must never
    // move, new ones are appended.
    test('stored indexes are stable', () {
      expect(MessageStatus.values.map((s) => s.name).toList(), [
        'queued',
        'sent',
        'delivered',
        'received',
        'failed',
        'read',
      ]);
    });

    test('outgoing progress only moves forward to read', () {
      expect(MessageStatus.read.progress,
          greaterThan(MessageStatus.delivered.progress));
      expect(MessageStatus.delivered.progress,
          greaterThan(MessageStatus.sent.progress));
      expect(MessageStatus.sent.progress,
          greaterThan(MessageStatus.queued.progress));
    });
  });

  group('Fragmenter', () {
    test('splits into MTU-sized frames and reassembles', () {
      final bytes = samplePacket(payloadSize: 500).encode();
      final frames = Fragmenter().split(bytes, 20);
      expect(frames.every((f) => f.length <= 20), isTrue);
      expect(frames.length, greaterThan(1));

      final r = Reassembler();
      Uint8List? out;
      for (final f in frames) {
        out = r.addFrame('link', f);
      }
      expect(out, bytes);
    });

    test('reassembles frames arriving out of order', () {
      final bytes = samplePacket(payloadSize: 200).encode();
      final frames = Fragmenter().split(bytes, 40).reversed.toList();
      final r = Reassembler();
      Uint8List? out;
      for (final f in frames) {
        out = r.addFrame('link', f) ?? out;
      }
      expect(out, bytes);
    });

    test('a small packet is a single frame', () {
      final bytes = Uint8List.fromList([1, 2, 3]);
      final frames = Fragmenter().split(bytes, 200);
      expect(frames, hasLength(1));
      expect(Reassembler().addFrame('l', frames.single), bytes);
    });
  });
}
