import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mesh_chat_app/core/crypto/crypto_service.dart';
import 'package:mesh_chat_app/core/mesh/mesh_node.dart';
import 'package:mesh_chat_app/core/mesh/protocol/ai_payloads.dart';
import 'package:mesh_chat_app/core/mesh/protocol/packet_payloads.dart';
import 'package:mesh_chat_app/core/utils/bytes.dart';
import 'package:mesh_chat_app/features/ai/data/mesh/ai_mesh_data_source.dart';
import 'package:mesh_chat_app/features/ai/data/mesh/provider_selection.dart';
import 'package:mesh_chat_app/features/ai/data/mesh/provider_service.dart';
import 'package:mesh_chat_app/features/ai/data/mesh/remote_inference_client.dart';
import 'package:mesh_chat_app/features/ai/data/scheduler/inference_scheduler.dart';
import 'package:mesh_chat_app/features/ai/domain/services/ai_services.dart';

import '../../helpers/fake_network.dart';
import 'helpers/ai_fakes.dart';

/// One simulated phone: real crypto, real MeshNode + router on a fake
/// radio, real AI protocol code. Only the LLM is fake.
class AiPhone {
  AiPhone._(this.name, this.crypto, this.transport, this.node, this.port);

  final String name;
  final CryptoService crypto;
  final FakeTransport transport;
  final MeshNode node;
  final AiMeshDataSource port;
  final table = CapabilityTable();
  late final RemoteInferenceClient client;
  FakeInferenceEngine? engine;
  InferenceScheduler? scheduler;
  ProviderService? provider;
  StreamSubscription<InboundCaps>? _capsSub;

  String get id => bytesToHex(crypto.myNodeId);

  static Future<AiPhone> create(String name, FakeRadio radio) async {
    final crypto = CryptoService();
    crypto.useIdentity(await crypto.generateIdentityKeys());
    final transport = FakeTransport(name, radio);
    final node = MeshNode(transport: transport);
    final phone = AiPhone._(
      name,
      crypto,
      transport,
      node,
      AiMeshDataSource(node: node, crypto: crypto),
    );
    phone.client = RemoteInferenceClient(
      port: phone.port,
      providers: phone.table,
      timeouts: const RemoteTimeouts(
        firstToken: Duration(seconds: 2),
        perQueuedJob: Duration(seconds: 1),
        inactivity: Duration(milliseconds: 600),
        gap: Duration(milliseconds: 300),
        overall: Duration(seconds: 20),
      ),
    );
    phone._capsSub = phone.port.caps
        .listen((c) => phone.table.upsert(capabilityFrom(c, DateTime.now())));
    await node.start(
      localNodeId: crypto.myNodeId,
      announcePayload: AnnouncePayload(
        publicKey: crypto.myPublicKey,
        displayName: name,
      ).encode(),
    );
    return phone;
  }

  /// Turns on "Share my AI" with a fake model.
  Future<void> shareAi({
    required List<String> tokens,
    Duration tokenDelay = const Duration(milliseconds: 20),
    BatteryInfo battery = const BatteryInfo(percent: 90, charging: true),
  }) async {
    engine = FakeInferenceEngine(tokens: tokens, tokenDelay: tokenDelay, name: name);
    scheduler = InferenceScheduler(engine: engine!, activeModel: testModel);
    provider = ProviderService(
      port: port,
      scheduler: scheduler!,
      model: testModel,
      knowledge: FakeKnowledge(),
      device: FakeDeviceProbe(battery_: battery),
      capsInterval: () => const Duration(seconds: 1),
    );
    await provider!.start();
  }

  Future<void> dispose() async {
    await provider?.stop();
    await scheduler?.dispose();
    await client.stop();
    await _capsSub?.cancel();
    await node.stop();
  }
}

AiRequest question(String text) => AiRequest(
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
      maxTokens: 256,
      hopLimit: 3,
      prompt: text,
    );

Future<List<RemoteEvent>> collect(Stream<RemoteEvent> s) => s.toList();

void main() {
  late FakeRadio radio;
  late AiPhone a, b, c, relay;

  setUp(() async {
    radio = FakeRadio(mtu: 185); // realistic negotiated MTU
    a = await AiPhone.create('a-provider', radio);
    b = await AiPhone.create('b-requester', radio);
    c = await AiPhone.create('c-provider', radio);
    relay = await AiPhone.create('relay', radio);
    // b ── relay ── a
    //        └───── c        (b reaches both providers in 2 hops)
    radio
      ..link(b.transport, relay.transport)
      ..link(relay.transport, a.transport)
      ..link(relay.transport, c.transport);
    await settle();
  });

  tearDown(() async {
    for (final p in [a, b, c, relay]) {
      await p.dispose();
    }
  });

  test('a phone without a model gets an answer over two hops', () async {
    await a.shareAi(tokens: ['Press', ' firmly', ' on', ' the', ' wound', '.']);
    await settle();

    final best = b.client.bestProvider();
    expect(best?.nodeId, a.id);
    expect(best?.hops, 1, reason: 'one relay between b and a');

    final events = await collect(b.client.ask(question('Severe bleeding?'), first: best!));
    final done = events.whereType<RemoteDone>().single;
    expect(done.text, 'Press firmly on the wound.');
    expect(done.failovers, 0);
    expect(done.end.outputTokens, 6);
    expect(a.engine!.generations, 1);

    // The relay forwarded encrypted packets but could not read them, and
    // nothing AI-related was buffered for store-carry-forward.
    expect(relay.node.currentStatus.bufferedPackets, 0);
  });

  test('provider dies mid-answer → requester fails over and C finishes it',
      () async {
    // A is charging (preferred); C has a lower battery (second choice).
    await a.shareAi(
      tokens: [for (var i = 0; i < 40; i++) 'a$i '],
      tokenDelay: const Duration(milliseconds: 50),
    );
    await c.shareAi(
      tokens: ['and', ' the', ' rest', ' from', ' C.'],
      battery: const BatteryInfo(percent: 60, charging: false),
    );
    await settle();
    expect(b.client.bestProvider()?.nodeId, a.id);

    final events = <RemoteEvent>[];
    final gotText = Completer<void>();
    final done = Completer<void>();
    b.client.ask(question('Tell me everything'), first: b.client.bestProvider()!).listen((e) {
      events.add(e);
      if (e is RemoteText && e.text.length > 10 && !gotText.isCompleted) {
        gotText.complete();
      }
    }, onDone: done.complete);

    await gotText.future.timeout(const Duration(seconds: 5));
    // Kill A: it walks out of range in the middle of the answer.
    radio.unlink(relay.transport, a.transport);

    await done.future.timeout(const Duration(seconds: 10));
    final chosen = events.whereType<RemoteProviderChosen>().toList();
    expect(chosen.map((e) => e.provider.nodeId), [a.id, c.id]);
    expect(chosen.last.switched, isTrue, reason: 'UI is told it switched');

    final result = events.whereType<RemoteDone>().single;
    expect(result.provider.nodeId, c.id);
    expect(result.failovers, 1);
    // C continued A's partial answer instead of starting over.
    expect(result.text, startsWith('a0 a1 '));
    expect(result.text, endsWith('and the rest from C.'));
    final cPrompt = c.engine!.prompts.single.turns.last.text;
    expect(cPrompt, contains('a0 a1 '), reason: 'continuation sent to C');
    expect(c.engine!.generations, 1);
  });

  test('cancel propagates to the provider and stops its model', () async {
    await a.shareAi(
      tokens: [for (var i = 0; i < 100; i++) 'x '],
      tokenDelay: const Duration(milliseconds: 30),
    );
    await settle();

    String? requestId;
    final events = <RemoteEvent>[];
    final firstText = Completer<void>();
    final sub = b.client
        .ask(question('long'), first: b.client.bestProvider()!, onRequestId: (id) => requestId = id)
        .listen((e) {
      events.add(e);
      if (e is RemoteText && !firstText.isCompleted) firstText.complete();
    });
    await firstText.future.timeout(const Duration(seconds: 5));
    await b.client.cancel(requestId!);
    await Future<void>.delayed(const Duration(milliseconds: 300));

    expect(events.last, isA<RemoteFailed>());
    expect((events.last as RemoteFailed).cancelled, isTrue);
    expect(a.engine!.stops, greaterThanOrEqualTo(1), reason: 'provider stopped generating');
    expect(a.provider!.activeJobs, 0);
    await sub.cancel();
  });

  test('provider answers each requestId at most once (idempotent)', () async {
    await a.shareAi(tokens: ['ok']);
    await settle();
    final cap = b.client.bestProvider()!;

    // Send the very same request (same id, same attempt) three times, as a
    // flaky link with retransmissions would.
    final id = randomBytes(16);
    final req = question('dup').encode();
    for (var i = 0; i < 3; i++) {
      await b.port.send(
        recipientId: cap.nodeId,
        recipientPublicKey: cap.publicKey,
        envelope: AiEnvelope(
          requestId: id,
          attempt: 1,
          message: AiRequestPart(index: 0, count: 1, bytes: req),
        ),
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(a.engine!.generations, 1);
  });

  test('provider turning sharing off fails the request over to C', () async {
    await a.shareAi(
      tokens: [for (var i = 0; i < 40; i++) 'a '],
      tokenDelay: const Duration(milliseconds: 50),
    );
    await c.shareAi(
      tokens: ['done'],
      battery: const BatteryInfo(percent: 70, charging: false),
    );
    await settle();

    final events = <RemoteEvent>[];
    final started = Completer<void>();
    final done = Completer<void>();
    b.client.ask(question('q'), first: b.client.bestProvider()!).listen((e) {
      events.add(e);
      if (e is RemoteText && !started.isCompleted) started.complete();
    }, onDone: done.complete);
    await started.future.timeout(const Duration(seconds: 5));
    await a.provider!.stop(); // user flips "Share my AI" off
    await done.future.timeout(const Duration(seconds: 10));

    expect(events.whereType<RemoteDone>().single.provider.nodeId, c.id);
  });
}
