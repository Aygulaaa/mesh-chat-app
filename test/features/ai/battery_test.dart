import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mesh_chat_app/core/mesh/protocol/ai_payloads.dart';
import 'package:mesh_chat_app/features/ai/data/mesh/ai_mesh_data_source.dart';
import 'package:mesh_chat_app/features/ai/data/mesh/provider_selection.dart';
import 'package:mesh_chat_app/features/ai/data/mesh/provider_service.dart';
import 'package:mesh_chat_app/features/ai/data/scheduler/inference_scheduler.dart';
import 'package:mesh_chat_app/features/ai/domain/entities/inference.dart';
import 'package:mesh_chat_app/features/ai/domain/services/ai_services.dart';

import 'distributed_logic_test.dart' show FakePort;
import 'helpers/ai_fakes.dart';

/// Port that also records capability ads and lets the test inject requests.
class CapsPort extends FakePort {
  final ads = <AiCapsPayload>[];
  final _inbox = StreamController<InboundAi>.broadcast();

  @override
  Future<int> sendCaps(AiCapsPayload caps) async {
    ads.add(caps);
    return 1;
  }

  @override
  Stream<InboundAi> get messages => _inbox.stream;

  void request(String text, {String from = 'aaaaaaaaaaaaaaaa'}) => _inbox.add(
    InboundAi(
      senderId: from,
      senderPublicKey: Uint8List(32),
      hops: 0,
      envelope: AiEnvelope(
        requestId: Uint8List.fromList(List.filled(16, text.length)),
        attempt: 1,
        message: AiRequestPart(
          index: 0,
          count: 1,
          bytes: AiRequest(
            createdAtMs: DateTime.now().millisecondsSinceEpoch,
            maxTokens: 64,
            hopLimit: 3,
            prompt: text,
          ).encode(),
        ),
      ),
    ),
  );
}

void main() {
  test('ads state their own lifetime; old ads without it still decode', () {
    final ad = AiCapsPayload(
      publicKey: Uint8List(32),
      modelId: 'm',
      maxContext: 1,
      batteryPercent: 50,
      isCharging: false,
      accepting: true,
      queueLength: 0,
      queueCapacity: 3,
      kbHash: Uint8List(8),
      canRetrieve: false,
      adSeq: 1,
      ttlSeconds: 300,
    );
    final bytes = ad.encode();
    expect(AiCapsPayload.decode(bytes)!.ttlSeconds, 300);
    // An ad from a version without the field (2 bytes shorter).
    expect(AiCapsPayload.decode(Uint8List.sublistView(bytes, 0, bytes.length - 2))!.ttlSeconds, 0);
  });

  test('a background provider (long-lived ad) does not expire between ads', () {
    var now = DateTime(2026, 12, 2);
    final table = CapabilityTable(clock: () => now);
    InboundCaps inbound(int ttl) => InboundCaps(
      senderId: 'bbbbbbbbbbbbbbbb',
      hops: 1,
      payload: AiCapsPayload(
        publicKey: Uint8List(32),
        modelId: 'm',
        maxContext: 1,
        batteryPercent: 80,
        isCharging: false,
        accepting: true,
        queueLength: 0,
        queueCapacity: 3,
        kbHash: Uint8List(8),
        canRetrieve: false,
        adSeq: 1,
        ttlSeconds: ttl,
      ),
    );
    table.upsert(capabilityFrom(inbound(300), now));
    now = now.add(const Duration(minutes: 2, seconds: 30)); // > old 75 s TTL
    expect(table.live, hasLength(1));
    now = now.add(const Duration(minutes: 3));
    expect(table.live, isEmpty);
  });

  group('provider', () {
    late CapsPort port;
    late FakeInferenceEngine engine;
    late InferenceScheduler scheduler;
    late FakeDeviceProbe device;
    var working = 0;

    ProviderService service({Duration interval = const Duration(seconds: 30)}) => ProviderService(
      port: port,
      scheduler: scheduler,
      model: testModel,
      knowledge: FakeKnowledge(),
      device: device,
      capsInterval: () => interval,
      onWorking: () => working++,
    );

    setUp(() {
      port = CapsPort();
      engine = FakeInferenceEngine(tokens: ['a', 'b', 'c'], tokenDelay: const Duration(milliseconds: 5));
      scheduler = InferenceScheduler(engine: engine, activeModel: testModel);
      device = FakeDeviceProbe();
      working = 0;
    });

    tearDown(() => scheduler.dispose());

    test('ad lifetime = 2.5 × interval (background ads last longer)', () async {
      final p = service(interval: const Duration(minutes: 2));
      await p.start();
      expect(port.ads.last.ttlSeconds, 300);
      await p.stop();
    });

    test('low battery and not charging: stops accepting, refuses work', () async {
      device.battery_ = const BatteryInfo(percent: 12, charging: false);
      final p = service();
      await p.start();
      expect(port.ads.last.accepting, isFalse);
      port.request('hi');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(engine.generations, 0);
      final err = port.sent.last.env.message as AiErrorMsg;
      expect(err.message, 'Battery low');
      await p.stop();
    });

    test('low battery but charging: keeps sharing', () async {
      device.battery_ = const BatteryInfo(percent: 12, charging: true);
      final p = service();
      await p.start();
      expect(port.ads.last.accepting, isTrue);
      await p.stop();
    });

    test('asks for a wake lock only while generating', () async {
      final p = service();
      await p.start();
      expect(working, 0, reason: 'idle sharing holds no wake lock');
      port.request('hello');
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(engine.generations, 1);
      expect(working, greaterThan(0));
      await p.stop();
    });
  });

  test('background jobs can be cancelled as a group', () async {
    final engine = FakeInferenceEngine(tokens: List.filled(50, 't'));
    final s = InferenceScheduler(engine: engine, activeModel: testModel);
    const prompt = InferencePrompt(
      system: '',
      turns: [PromptTurn(isUser: true, text: 'q')],
    );
    final bg1 = s.submit(prompt, priority: JobPriority.background);
    final bg2 = s.submit(prompt, priority: JobPriority.background);
    final ui = s.submit(prompt);
    final e1 = bg1.events.toList();
    final e2 = bg2.events.toList();
    await s.cancelPriority(JobPriority.background);
    expect((await e1).last, isA<GenerationFailed>());
    expect((await e2).last, isA<GenerationFailed>());
    expect(await ui.events.last, isA<GenerationDone>());
    await s.dispose();
  });
}
