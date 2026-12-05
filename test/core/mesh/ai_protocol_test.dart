import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mesh_chat_app/core/constants/mesh_constants.dart';
import 'package:mesh_chat_app/core/mesh/protocol/ai_payloads.dart';
import 'package:mesh_chat_app/core/mesh/protocol/mesh_packet.dart';
import 'package:mesh_chat_app/core/mesh/routing/mesh_router.dart';
import 'package:mesh_chat_app/core/utils/bytes.dart';

MeshPacket packet(PacketType type, {String from = '0101010101010101', String to = 'ffffffffffffffff', int ttl = 5}) =>
    MeshPacket(
      type: type,
      ttl: ttl,
      hops: 0,
      packetId: randomBytes(16),
      senderId: hexToBytes(from),
      recipientId: hexToBytes(to),
      timestampMs: DateTime.now().millisecondsSinceEpoch,
      payload: Uint8List(10),
    );

void main() {
  group('packet types', () {
    test('AI types have new codes; old codes unchanged', () {
      expect(PacketType.read.code, 6);
      expect(PacketType.aiCaps.code, 7);
      expect(PacketType.ai.code, 8);
    });

    test('unknown future type codes are dropped, never crash', () {
      final bytes = packet(PacketType.ai).encode();
      bytes[1] = 99;
      expect(MeshPacket.decode(bytes), isNull);
    });

    test('flags: AI traffic is routed and ephemeral, chat is not', () {
      expect(PacketType.ai.isRouted, isTrue);
      expect(PacketType.ai.isEphemeral, isTrue);
      expect(PacketType.aiCaps.isEphemeral, isTrue);
      expect(PacketType.message.isEphemeral, isFalse);
      expect(PacketType.message.isRouted, isFalse);
      expect(PacketType.chunk.isRouted, isTrue);
      expect(PacketType.ai.needsAck, isFalse);
    });
  });

  group('router', () {
    const me = 'aaaaaaaaaaaaaaaa';
    const left = Neighbor(linkId: 'L', nodeIdHex: 'bbbbbbbbbbbbbbbb');
    const right = Neighbor(linkId: 'R', nodeIdHex: 'cccccccccccccccc');

    test('AI packets are relayed but never buffered', () {
      final router = MeshRouter(localNodeHex: me);
      final p = packet(PacketType.ai, from: left.nodeIdHex, to: 'dddddddddddddddd');
      final d = router.onReceive(p, from: left, neighbors: const [left, right]);
      expect(d.targetLinks, ['R']);
      expect(router.bufferedCount, 0);
      // A chat message is still buffered for store-carry-forward.
      router.onReceive(
        packet(PacketType.message, from: left.nodeIdHex, to: 'dddddddddddddddd'),
        from: left,
        neighbors: const [left, right],
      );
      expect(router.bufferedCount, 1);
    });

    test('AI packets follow a learned route instead of flooding', () {
      final router = MeshRouter(localNodeHex: me);
      const far = 'eeeeeeeeeeeeeeee';
      const third = Neighbor(linkId: 'T', nodeIdHex: '9999999999999999');
      // An ad from `far` arrived via R → route learned.
      router.onReceive(
        packet(PacketType.aiCaps, from: far),
        from: right,
        neighbors: const [left, right, third],
      );
      final d = router.onReceive(
        packet(PacketType.ai, from: left.nodeIdHex, to: far),
        from: left,
        neighbors: const [left, right, third],
      );
      expect(d.targetLinks, ['R'], reason: 'not flooded to T');
    });

    test('relaying AI traffic is on by default', () {
      expect(MeshConstants.relayAiTraffic, isTrue);
    });
  });

  group('AI_CAPS', () {
    final caps = AiCapsPayload(
      publicKey: Uint8List.fromList(List.generate(32, (i) => i)),
      modelId: 'gemma-3-1b-it',
      maxContext: 4096,
      batteryPercent: 57,
      isCharging: true,
      accepting: true,
      queueLength: 2,
      queueCapacity: 3,
      kbHash: hexToBytes('0123456789abcdef'),
      canRetrieve: true,
      adSeq: 1234567,
    );

    test('round trip', () {
      final d = AiCapsPayload.decode(caps.encode())!;
      expect(d.modelId, 'gemma-3-1b-it');
      expect(d.maxContext, 4096);
      expect(d.batteryPercent, 57);
      expect(d.isCharging, isTrue);
      expect(d.accepting, isTrue);
      expect(d.canRetrieve, isTrue);
      expect(d.queueLength, 2);
      expect(bytesToHex(d.kbHash), '0123456789abcdef');
      expect(d.adSeq, 1234567);
    });

    test('newer versions may append fields', () {
      final bytes = Uint8List.fromList([...caps.encode(), 1, 2, 3]);
      expect(AiCapsPayload.decode(bytes)?.modelId, 'gemma-3-1b-it');
    });

    test('unknown battery and truncated input', () {
      final unknown = AiCapsPayload(
        publicKey: Uint8List(32),
        modelId: 'm',
        maxContext: 1,
        batteryPercent: null,
        isCharging: false,
        accepting: false,
        queueLength: 0,
        queueCapacity: 1,
        kbHash: Uint8List(8),
        canRetrieve: false,
        adSeq: 0,
      );
      expect(AiCapsPayload.decode(unknown.encode())!.batteryPercent, isNull);
      expect(AiCapsPayload.decode(caps.encode().sublist(0, 20)), isNull);
    });
  });

  group('AI envelope', () {
    final id = randomBytes(16);
    AiEnvelope rt(AiMessage m) => AiEnvelope.decode(AiEnvelope(requestId: id, attempt: 2, message: m).encode())!;

    test('every kind round-trips', () {
      expect((rt(const AiAccepted(queuePosition: 3)).message as AiAccepted).queuePosition, 3);
      final chunk = rt(const AiChunk(seq: 7, text: 'Привет, dünýä')).message as AiChunk;
      expect((chunk.seq, chunk.text), (7, 'Привет, dünýä'));
      expect(rt(const AiCancel()).message, isA<AiCancel>());
      expect((rt(const AiResume(fromSeq: 4)).message as AiResume).fromSeq, 4);
      final err = rt(const AiErrorMsg(code: AiErrorCode.rateLimited, message: 'slow down')).message as AiErrorMsg;
      expect(err.code, AiErrorCode.rateLimited);
      final end =
          rt(
                const AiEnd(
                  lastSeq: 9,
                  outputTokens: 120,
                  ttftMs: 800,
                  generationMs: 4000,
                  queueMs: 5,
                  modelId: 'gemma-3-1b-it',
                  fromKnowledgeBase: true,
                  sources: [AiSourceRef(chunkId: '0011223344556677', title: 'First aid basics', section: 'Burns')],
                ),
              ).message
              as AiEnd;
      expect(end.lastSeq, 9);
      expect(end.sources.single.section, 'Burns');
      final env = rt(const AiCancel());
      expect(env.attempt, 2);
      expect(env.requestIdHex, bytesToHex(id));
    });

    test('empty answer encodes lastSeq -1', () {
      final end =
          rt(const AiEnd(lastSeq: -1, outputTokens: 0, ttftMs: 0, generationMs: 0, queueMs: 0, modelId: 'm')).message
              as AiEnd;
      expect(end.lastSeq, -1);
    });

    test('unknown kind / newer major version / garbage are ignored', () {
      final bytes = AiEnvelope(requestId: id, attempt: 1, message: const AiCancel()).encode();
      expect(AiEnvelope.decode(Uint8List.fromList([...bytes]..[1] = 77)), isNull);
      expect(AiEnvelope.decode(Uint8List.fromList([...bytes]..[0] = 2)), isNull);
      expect(AiEnvelope.decode(Uint8List.fromList([1, 2, 3])), isNull);
    });

    test('a chunk with a lot of text still fits one mesh packet', () {
      final text = 'я' * 300; // 600 bytes, the batcher's flush size
      final env = AiEnvelope(
        requestId: id,
        attempt: 1,
        message: AiChunk(seq: 1, text: text),
      ).encode();
      // + 44 header + 32 key + 12 nonce + 16 mac
      expect(env.length + 44 + 32 + 28, lessThan(MeshConstants.maxPacketBytes));
    });
  });

  group('AI request', () {
    test('round trip with every RAG mode', () {
      const base = AiRequest(createdAtMs: 1764600000123, maxTokens: 300, hopLimit: 3, prompt: 'Как остановить кровь?');
      final none = AiRequest.decode(base.encode())!;
      expect((none.createdAtMs, none.prompt, none.ragMode), (1764600000123, 'Как остановить кровь?', AiRagMode.none));

      final refs = AiRequest.decode(
        AiRequest(
          createdAtMs: 1,
          maxTokens: 1,
          hopLimit: 1,
          prompt: 'q',
          ragMode: AiRagMode.refs,
          kbHash: hexToBytes('0011223344556677'),
          chunkIds: const ['aaaaaaaaaaaaaaaa', 'bbbbbbbbbbbbbbbb'],
        ).encode(),
      )!;
      expect(refs.chunkIds, ['aaaaaaaaaaaaaaaa', 'bbbbbbbbbbbbbbbb']);
      expect(bytesToHex(refs.kbHash), '0011223344556677');

      final inline = AiRequest.decode(
        const AiRequest(
          createdAtMs: 1,
          maxTokens: 1,
          hopLimit: 1,
          prompt: 'q',
          ragMode: AiRagMode.inline,
          inlineChunks: [AiInlineChunk(chunkId: '0102030405060708', title: 'T', section: 'S', text: 'body')],
          continuation: 'partial answer',
        ).encode(),
      )!;
      expect(inline.inlineChunks.single.text, 'body');
      expect(inline.continuation, 'partial answer');
    });

    test('the request format has no field for chat history', () {
      // Privacy invariant: a request carries prompt + KB context +
      // continuation, nothing else. If you add a field, update docs/ai/PLAN.md §0.
      final r = const AiRequest(createdAtMs: 0, maxTokens: 0, hopLimit: 0, prompt: 'x');
      final size = r.encode().length;
      // 8 time + 2 tokens + 1 hops + (2+1) prompt + 1 mode + 2 continuation
      expect(size, 17);
    });

    test('large requests are split into parts and reassembled', () {
      final big = AiRequest(
        createdAtMs: 1,
        maxTokens: 1,
        hopLimit: 1,
        prompt: 'q',
        ragMode: AiRagMode.inline,
        inlineChunks: [
          for (var i = 0; i < 4; i++)
            AiInlineChunk(chunkId: '0000000000000000', title: 't', section: 's', text: 'ж' * 1200),
        ],
      ).encode();
      final parts = AiRequestPart.split(big);
      expect(parts.length, greaterThan(1));
      expect(parts.every((p) => p.bytes.length <= AiRequestPart.maxPartBytes), isTrue);
      final joined = parts.expand((p) => p.bytes).toList();
      final back = AiRequest.decode(Uint8List.fromList(joined))!;
      expect(back.inlineChunks.length, 4);
      expect(back.inlineChunks.first.text, 'ж' * 1200);
    });

    test('too large to send', () {
      expect(() => AiRequestPart.split(Uint8List(AiRequestPart.maxPartBytes * 5)), throwsArgumentError);
    });
  });
}
