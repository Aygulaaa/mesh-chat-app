import 'dart:async';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesh_chat_app/core/mesh/protocol/ai_payloads.dart';
import 'package:mesh_chat_app/features/ai/data/mesh/ai_mesh_data_source.dart';
import 'package:mesh_chat_app/features/ai/data/mesh/provider_selection.dart';
import 'package:mesh_chat_app/features/ai/data/mesh/remote_inference_client.dart';
import 'package:mesh_chat_app/features/ai/data/mesh/stream_reliability.dart';
import 'package:mesh_chat_app/features/ai/domain/entities/metric_event.dart';
import 'package:mesh_chat_app/features/ai/domain/entities/provider.dart';

ProviderCapability provider(
  String id, {
  int hops = 1,
  int? battery = 80,
  bool charging = false,
  bool accepting = true,
  int queue = 0,
  int capacity = 3,
  bool canRetrieve = false,
  DateTime? seenAt,
  int adSeq = 1,
  String contentHash = '',
}) =>
    ProviderCapability(
      nodeId: id,
      publicKey: Uint8List(32),
      modelId: 'gemma-3-1b-it',
      maxContext: 4096,
      batteryPercent: battery,
      isCharging: charging,
      accepting: accepting,
      queueLength: queue,
      queueCapacity: capacity,
      contentHash: contentHash,
      canRetrieve: canRetrieve,
      hops: hops,
      adSeq: adSeq,
      seenAt: seenAt ?? DateTime.now(),
    );

/// In-memory mesh: records what the client sends, lets the test reply.
class FakePort implements AiMeshPort {
  final sent = <({String to, AiEnvelope env})>[];
  final _messages = StreamController<InboundAi>.broadcast();
  int routeAvailable = 1;

  @override
  String get myNodeId => 'me';
  @override
  Uint8List get myPublicKey => Uint8List(32);
  @override
  bool get isRunning => true;
  @override
  Stream<InboundCaps> get caps => const Stream.empty();
  @override
  Stream<InboundAi> get messages => _messages.stream;
  @override
  Future<int> sendCaps(AiCapsPayload caps) async => 1;
  @override
  Future<int> send({
    required String recipientId,
    required Uint8List recipientPublicKey,
    required AiEnvelope envelope,
    int ttl = 4,
  }) async {
    sent.add((to: recipientId, env: envelope));
    return routeAvailable;
  }

  void reply(String from, AiEnvelope request, AiMessage m, {int? attempt}) =>
      _messages.add(InboundAi(
        senderId: from,
        senderPublicKey: Uint8List(32),
        hops: 1,
        envelope: AiEnvelope(
          requestId: request.requestId,
          attempt: attempt ?? request.attempt,
          message: m,
        ),
      ));

  List<AiEnvelope> to(String id) => [for (final s in sent) if (s.to == id) s.env];
}

AiRequest req() => AiRequest(
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
      maxTokens: 100,
      hopLimit: 3,
      prompt: 'q',
    );

void main() {
  group('ProviderSelector', () {
    const sel = ProviderSelector();

    test('prefers fewer hops, then shorter queue', () {
      final ranked = sel.rank([
        provider('far', hops: 3),
        provider('near', hops: 0),
        provider('busy', hops: 0, queue: 2),
      ]);
      expect(ranked.map((p) => p.nodeId), ['near', 'busy', 'far']);
    });

    test('avoids low battery unless charging', () {
      expect(sel.score(provider('x', battery: 19)), isNull);
      expect(sel.score(provider('x', battery: 19, charging: true)), isNotNull);
      expect(sel.score(provider('x', battery: 20)), isNotNull);
      // A charging phone beats an otherwise equal one on battery.
      expect(sel.best([provider('a', battery: 90), provider('b', battery: 30, charging: true)])?.nodeId, 'b');
    });

    test('excludes full queues, non-accepting, too far and failed nodes', () {
      expect(sel.score(provider('x', queue: 3, capacity: 3)), isNull);
      expect(sel.score(provider('x', accepting: false)), isNull);
      expect(sel.score(provider('x', hops: 4)), isNull);
      expect(sel.best([provider('a'), provider('b')], exclude: {'a'})?.nodeId, 'b');
    });

    test('prefers a provider that can retrieve when we need it', () {
      final best = sel.best(
        [provider('plain', hops: 0), provider('rag', hops: 1, canRetrieve: true)],
        needsRetrieval: true,
      );
      expect(best?.nodeId, 'rag');
    });

    test('ties are broken deterministically by node id', () {
      expect(sel.best([provider('b'), provider('a')])?.nodeId, 'a');
    });
  });

  group('CapabilityTable', () {
    test('entries expire after the TTL', () {
      var now = DateTime(2026, 12, 1, 12);
      final t = CapabilityTable(clock: () => now, ttl: const Duration(seconds: 75));
      t.upsert(provider('a', seenAt: now));
      expect(t.live, hasLength(1));
      now = now.add(const Duration(seconds: 76));
      expect(t.live, isEmpty);
    });

    test('a late, older ad does not overwrite a newer one', () {
      final t = CapabilityTable();
      t.upsert(provider('a', adSeq: 10, queue: 0));
      expect(t.upsert(provider('a', adSeq: 9, queue: 2)), isFalse);
      expect(t.get('a')!.queueLength, 0);
      // The same ad heard over a shorter path lowers the hop count.
      t.upsert(provider('a', adSeq: 10, hops: 0));
      expect(t.get('a')!.hops, 0);
    });

    test('contact name and verification survive fresh ads', () {
      final t = CapabilityTable();
      t.upsert(provider('aaaa111122223333', adSeq: 1));
      expect(t.get('aaaa111122223333')!.isVerifiedContact, isFalse);
      expect(t.get('aaaa111122223333')!.displayName, 'Nearby phone AAAA');

      t.setContact('aaaa111122223333', 'Merjen', verified: true);
      t.upsert(provider('aaaa111122223333', adSeq: 2));
      final p = t.get('aaaa111122223333')!;
      expect(p.displayName, 'Merjen');
      expect(p.isVerifiedContact, isTrue);

      // Without a name nothing can be "verified".
      expect(provider('x').withContact(null, verified: true).isVerifiedContact, isFalse);
    });
  });

  group('ReorderBuffer', () {
    test('delivers in order, exactly once', () {
      final b = ReorderBuffer();
      expect(b.add(1, 'B'), '');
      expect(b.hasGap, isTrue);
      expect(b.add(0, 'A'), 'AB');
      expect(b.add(0, 'A'), '', reason: 'duplicate');
      expect(b.add(1, 'B'), '', reason: 'duplicate');
      expect(b.add(3, 'D'), '');
      expect(b.add(2, 'C'), 'CD');
      expect(b.isCompleteUpTo(3), isTrue);
      expect(b.isCompleteUpTo(4), isFalse);
    });
  });

  group('RequestAssembler', () {
    test('joins parts in any order and drops stale partials', () {
      var now = DateTime(2026);
      final a = RequestAssembler(clock: () => now);
      final parts = AiRequestPart.split(Uint8List(7000));
      expect(parts, hasLength(3));
      expect(a.add('k', parts[2]), isNull);
      expect(a.add('k', parts[0]), isNull);
      expect(a.add('k', parts[1])!.length, 7000);

      expect(a.add('k2', parts[0]), isNull);
      now = now.add(const Duration(seconds: 30));
      expect(a.add('k2', parts[1]), isNull);
      expect(a.add('k2', parts[2]), isNull, reason: 'part 0 expired');
    });
  });

  group('RateLimiter', () {
    test('burst, then refill', () {
      var now = DateTime(2026);
      final r = RateLimiter(clock: () => now, burst: 2, refill: const Duration(minutes: 1));
      expect(r.tryAcquire('x'), isTrue);
      expect(r.tryAcquire('x'), isTrue);
      expect(r.tryAcquire('x'), isFalse);
      expect(r.tryAcquire('y'), isTrue, reason: 'per origin');
      now = now.add(const Duration(minutes: 1));
      expect(r.tryAcquire('x'), isTrue);
    });
  });

  group('TokenBatcher', () {
    test('one chunk per interval, not one per token', () {
      fakeAsync((async) {
        final out = <String>[];
        final b = TokenBatcher(onFlush: out.add, interval: const Duration(milliseconds: 200));
        for (var i = 0; i < 10; i++) {
          b.add('t$i ');
          async.elapse(const Duration(milliseconds: 30)); // 30 tok/s
        }
        b.flush();
        expect(out.length, lessThan(4));
        expect(out.join(), 't0 t1 t2 t3 t4 t5 t6 t7 t8 t9 ');
      });
    });

    test('flushes early when a lot of text is waiting', () {
      fakeAsync((async) {
        final out = <String>[];
        final b = TokenBatcher(onFlush: out.add, maxBytes: 10);
        b.add('0123456789AB');
        expect(out, ['0123456789AB']);
        b.dispose();
      });
    });
  });

  group('RemoteInferenceClient', () {
    const timeouts = RemoteTimeouts(
      firstToken: Duration(seconds: 5),
      perQueuedJob: Duration(seconds: 10),
      inactivity: Duration(seconds: 3),
      gap: Duration(seconds: 1),
      overall: Duration(seconds: 60),
    );

    late FakePort port;
    late CapabilityTable table;
    late RemoteInferenceClient client;
    late List<MetricEvent> metrics;

    void setup(List<ProviderCapability> providers) {
      port = FakePort();
      table = CapabilityTable();
      providers.forEach(table.upsert);
      metrics = [];
      client = RemoteInferenceClient(
        port: port,
        providers: table,
        timeouts: timeouts,
        onMetric: metrics.add,
      );
    }

    test('first-token timeout → failover to the next provider', () {
      fakeAsync((async) {
        setup([provider('a', hops: 0), provider('b', hops: 1)]);
        final events = <RemoteEvent>[];
        client.ask(req(), first: table.get('a')!).listen(events.add);
        async.flushMicrotasks();
        expect(port.to('a'), isNotEmpty);

        async.elapse(const Duration(seconds: 6)); // a never answers
        expect(port.to('a').last.message, isA<AiCancel>(), reason: 'cancel sent to a');
        final toB = port.to('b').single;
        expect(toB.attempt, 2);
        expect(events.whereType<RemoteProviderChosen>().last.switched, isTrue);
        expect(metrics.single.kind, MetricKind.failover);
        expect(metrics.single.note, 'first_token_timeout');

        port.reply('b', toB, const AiChunk(seq: 0, text: 'hi'));
        port.reply('b', toB, const AiEnd(lastSeq: 0, outputTokens: 1, ttftMs: 1, generationMs: 1, queueMs: 0, modelId: 'm'));
        async.flushMicrotasks();
        final done = events.whereType<RemoteDone>().single;
        expect(done.failovers, 1);
        expect(done.text, 'hi');
      });
    });

    test('ACCEPTED with a queue position extends the first-token timeout', () {
      fakeAsync((async) {
        setup([provider('a'), provider('b', hops: 2)]);
        final events = <RemoteEvent>[];
        client.ask(req(), first: table.get('a')!).listen(events.add);
        async.flushMicrotasks();
        port.reply('a', port.to('a').first, const AiAccepted(queuePosition: 2));
        async.elapse(const Duration(seconds: 20)); // > 5 s, < 5 + 2·10 s
        expect(port.to('b'), isEmpty);
        expect(events.whereType<RemoteQueued>().single.position, 2);
      });
    });

    test('packets from a stale attempt or another node are ignored', () {
      fakeAsync((async) {
        setup([provider('a'), provider('b', hops: 2)]);
        final events = <RemoteEvent>[];
        client.ask(req(), first: table.get('a')!).listen(events.add);
        async.flushMicrotasks();
        final r = port.to('a').first;
        port.reply('a', r, const AiChunk(seq: 0, text: 'old'), attempt: 7);
        port.reply('b', r, const AiChunk(seq: 0, text: 'spoof'));
        async.flushMicrotasks();
        expect(events.whereType<RemoteText>(), isEmpty);
      });
    });

    test('a gap triggers RESUME, then the answer completes in order', () {
      fakeAsync((async) {
        setup([provider('a')]);
        final events = <RemoteEvent>[];
        client.ask(req(), first: table.get('a')!).listen(events.add);
        async.flushMicrotasks();
        final r = port.to('a').first;
        port.reply('a', r, const AiChunk(seq: 0, text: 'A'));
        port.reply('a', r, const AiChunk(seq: 2, text: 'C'));
        port.reply('a', r, const AiEnd(lastSeq: 2, outputTokens: 3, ttftMs: 1, generationMs: 1, queueMs: 0, modelId: 'm'));
        async.elapse(const Duration(milliseconds: 1100));
        final resume = port.to('a').last.message as AiResume;
        expect(resume.fromSeq, 1);
        port.reply('a', r, const AiChunk(seq: 1, text: 'B'));
        async.flushMicrotasks();
        expect(events.whereType<RemoteDone>().single.text, 'ABC');
      });
    });

    test('non-retryable error fails without failover', () {
      fakeAsync((async) {
        setup([provider('a'), provider('b')]);
        final events = <RemoteEvent>[];
        client.ask(req(), first: table.get('a')!).listen(events.add);
        async.flushMicrotasks();
        port.reply('a', port.to('a').first, const AiErrorMsg(code: AiErrorCode.tooLarge, message: 'too large'));
        async.flushMicrotasks();
        expect(events.last, isA<RemoteFailed>());
        expect(port.to('b'), isEmpty);
      });
    });

    test('gives up after maxAttempts providers', () {
      fakeAsync((async) {
        setup([provider('a'), provider('b'), provider('c'), provider('d')]);
        final events = <RemoteEvent>[];
        client.ask(req(), first: table.get('a')!).listen(events.add);
        async.elapse(const Duration(seconds: 30));
        expect(events.last, isA<RemoteFailed>());
        expect(port.to('d'), isEmpty, reason: 'max 3 attempts');
      });
    });

    test('no route at all → immediate failover', () {
      fakeAsync((async) {
        setup([provider('a')]);
        port.routeAvailable = 0;
        final events = <RemoteEvent>[];
        client.ask(req(), first: table.get('a')!).listen(events.add);
        async.flushMicrotasks();
        expect((events.last as RemoteFailed).reason, contains('Nobody in range'));
      });
    });
  });
}
