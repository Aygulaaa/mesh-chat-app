import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesh_chat_app/core/mesh/protocol/ai_payloads.dart';
import 'package:mesh_chat_app/features/ai/data/assistant/assistant_repository_impl.dart';
import 'package:mesh_chat_app/features/ai/data/knowledge/knowledge_repository_impl.dart';
import 'package:mesh_chat_app/features/ai/data/local/ai_local_data_source.dart';
import 'package:mesh_chat_app/features/ai/data/mesh/provider_selection.dart';
import 'package:mesh_chat_app/features/ai/data/mesh/remote_inference_client.dart';
import 'package:mesh_chat_app/features/ai/data/metrics/benchmark_runner.dart';
import 'package:mesh_chat_app/features/ai/data/scheduler/inference_scheduler.dart';
import 'package:mesh_chat_app/features/ai/data/settings/ai_settings_repository_impl.dart';
import 'package:mesh_chat_app/features/ai/domain/entities/ai_model_spec.dart';
import 'package:mesh_chat_app/features/ai/domain/entities/ai_settings.dart';
import 'package:mesh_chat_app/features/ai/domain/entities/assistant_message.dart';
import 'package:mesh_chat_app/features/ai/domain/entities/knowledge.dart';
import 'package:mesh_chat_app/features/ai/domain/entities/metric_event.dart';
import 'package:mesh_chat_app/features/ai/domain/repositories/ai_repositories.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'distributed_logic_test.dart' show FakePort, provider;
import 'helpers/ai_fakes.dart';

class FakeAssistantLocal implements AssistantLocalDataSource {
  final Map<String, AssistantMessage> rows = {};
  @override
  Future<List<AssistantMessage>> all() async => rows.values.toList();
  @override
  Future<void> upsert(AssistantMessage m) async => rows[m.id] = m;
  @override
  Future<void> clear() async => rows.clear();
}

class FakeMetrics implements MetricsRepository {
  final events = <MetricEvent>[];
  @override
  Future<void> record(MetricEvent e) async => events.add(e);
  @override
  Future<List<MetricEvent>> all() async => events;
  @override
  Future<String> exportCsv() async => '';
  @override
  Future<void> clear() async => events.clear();
}

/// [FakeEmbedder] is a bag of words: short questions against long chunks
/// score lower than with EmbeddingGemma, so the production threshold
/// (calibrated for the real embedder) is replaced here.
const _fakeThreshold = 0.1;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferencesAsync prefs;
  late FakeEmbedder embedder;
  late InMemoryVectorStore store;
  late KnowledgeRepositoryImpl kb;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    prefs = SharedPreferencesAsync();
    embedder = FakeEmbedder();
    store = InMemoryVectorStore();
    kb = KnowledgeRepositoryImpl(
      bundle: rootBundle, // the real bundled assets/knowledge/
      store: store,
      embedder: () async => embedder,
      prefs: prefs,
      similarityThreshold: _fakeThreshold,
    );
  });

  group('knowledge base', () {
    test('loads the bundled documents (README skipped) and indexes them', () async {
      await kb.initialize();
      final s = kb.current;
      expect(s.docs.map((d) => d.title), containsAll(['First aid basics', 'Heat illness and dehydration']));
      expect(s.docs, hasLength(9));
      expect(s.status, KnowledgeIndexStatus.ready);
      expect(s.contentHash, hasLength(16));
      final total = s.docs.fold<int>(0, (n, d) => n + d.chunkCount);
      expect(await store.count(), total);
      expect(embedder.documents, total);
    });

    test('retrieves the right section with its title', () async {
      await kb.initialize();
      final hits = await kb.retrieve('How do I cool a burn? Should I use butter or ice?');
      expect(hits, isNotEmpty);
      expect(hits.first.chunk.label, 'First aid basics › Burns');
      final heat = await kb.retrieve('heat stroke confusion hot skin');
      expect(heat.first.chunk.title, 'Heat illness and dehydration');
    });

    test('does not re-embed on restart when nothing changed', () async {
      await kb.initialize();
      final first = embedder.documents;
      final again = KnowledgeRepositoryImpl(
        bundle: rootBundle,
        store: store,
        embedder: () async => embedder,
        prefs: prefs,
        similarityThreshold: _fakeThreshold,
      );
      await again.initialize();
      expect(embedder.documents, first, reason: 'index key matched');
      expect(again.current.status, KnowledgeIndexStatus.ready);
    });

    test('without an embedder: documents listed, retrieval off', () async {
      final noEmb = KnowledgeRepositoryImpl(bundle: rootBundle, store: store, embedder: () async => null, prefs: prefs);
      await noEmb.initialize();
      expect(noEmb.current.status, KnowledgeIndexStatus.noEmbedder);
      expect(noEmb.current.docs, hasLength(9));
      expect(await noEmb.retrieve('burn'), isEmpty);
      // Chunks can still be resolved by id (needed by a provider).
      final any = noEmb.chunksOf('first_aid_basics.md').first;
      expect(noEmb.chunksByIds([any.id]).single.id, any.id);
    });
  });

  group('assistant', () {
    late FakeInferenceEngine engine;
    late InferenceScheduler scheduler;
    late FakeAssistantLocal local;
    late FakeMetrics metrics;
    late AiSettingsRepositoryImpl settings;
    late FakePort port;
    late CapabilityTable table;
    AiModelSpec? model;

    AssistantRepositoryImpl repo() => AssistantRepositoryImpl(
      local: local,
      scheduler: scheduler,
      engine: engine,
      knowledge: kb,
      settings: settings,
      remote: RemoteInferenceClient(port: port, providers: table),
      metrics: MetricsSink(metrics),
      device: FakeDeviceProbe(),
      localModel: () => model,
    );

    setUp(() async {
      engine = FakeInferenceEngine(
        tokens: ['Cool', ' it', ' under', ' water.'],
        tokenDelay: const Duration(milliseconds: 2),
      );
      model = testModel();
      scheduler = InferenceScheduler(engine: engine, activeModel: () => model);
      local = FakeAssistantLocal();
      metrics = FakeMetrics();
      settings = await AiSettingsRepositoryImpl.load(prefs);
      await settings.update(const AiSettings(enabled: true));
      port = FakePort();
      table = CapabilityTable();
      await kb.initialize();
    });

    tearDown(() => scheduler.dispose());

    test('answers locally with sources from the knowledge base', () async {
      final r = repo();
      await r.ask('How do I treat a burn?', await r.plan());
      final answer = local.rows.values.last;
      expect(answer.role, AssistantRole.assistant);
      expect(answer.status, AnswerStatus.done);
      expect(answer.text, 'Cool it under water.');
      expect(answer.fromKnowledgeBase, isTrue);
      expect(answer.sources.first.label, 'First aid basics › Burns');
      expect(answer.emergency, isFalse);
      // The excerpt and its title went into the prompt.
      expect(engine.prompts.single.turns.last.text, contains('[First aid basics › Burns]'));
      expect(metrics.events.map((e) => e.kind), contains(MetricKind.localAnswer));
    });

    test('emergency questions are flagged independently of the model', () async {
      final r = repo();
      await r.ask('My friend is unconscious and not breathing', await r.plan());
      expect(local.rows.values.last.emergency, isTrue);
    });

    test('dose-like answers get a warning', () async {
      engine.tokens = ['Take', ' 500', ' mg', ' twice.'];
      final r = repo();
      await r.ask('headache', await r.plan());
      expect(local.rows.values.last.doseWarning, isTrue);
    });

    test('stop marks the answer as stopped', () async {
      engine
        ..tokens = List.filled(100, 'x ')
        ..tokenDelay = const Duration(milliseconds: 10);
      final r = repo();
      final done = r.ask('long question', await r.plan());
      await Future<void>.delayed(const Duration(milliseconds: 60));
      await r.stop();
      await done;
      expect(local.rows.values.last.status, AnswerStatus.stopped);
    });

    test('plans: local, nearby, or a clear reason', () async {
      expect(await repo().plan(), isA<AnswerLocally>());
      model = null;
      expect(await repo().plan(), isA<CannotAnswer>());
      await settings.update(const AiSettings(enabled: true, useNearbyAi: true));
      expect(await repo().plan(), isA<CannotAnswer>(), reason: 'nobody nearby');
      table.upsert(provider('aaaaaaaaaaaaaaaa'));
      final plan = await repo().plan();
      expect(plan, isA<AnswerRemotely>());
      await settings.update(const AiSettings());
      expect(await repo().plan(), isA<CannotAnswer>(), reason: 'AI off');
    });

    test('a remote question carries only the question and chunk ids', () async {
      model = null;
      await settings.update(const AiSettings(enabled: true, useNearbyAi: true));
      final r = repo();
      // An earlier conversation exists on this phone…
      local.rows['old'] = AssistantMessage(
        id: 'old',
        role: AssistantRole.user,
        text: 'my secret earlier question',
        createdAt: DateTime(2026),
      );
      // …and the provider bundles the same knowledge base.
      table.upsert(provider('bbbbbbbbbbbbbbbb', contentHash: kb.contentHash));
      unawaited(r.ask('How do I treat a burn?', AnswerRemotely(table.live.single)));
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final part = port.sent.first.env.message as AiRequestPart;
      final req = AiRequest.decode(part.bytes)!;
      expect(req.prompt, 'How do I treat a burn?');
      expect(req.ragMode, AiRagMode.refs, reason: 'same KB → ids, not text');
      expect(req.chunkIds, isNotEmpty);
      expect(String.fromCharCodes(part.bytes).contains('secret'), isFalse, reason: 'history never leaves the phone');
      await r.stop();
    });
  });
}
