import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesh_chat_app/core/ui/theme/app_theme.dart';
import 'package:mesh_chat_app/core/utils/result.dart';
import 'package:mesh_chat_app/features/ai/data/chat_ai/chat_assist_service.dart';
import 'package:mesh_chat_app/features/ai/data/device/ai_device.dart';
import 'package:mesh_chat_app/features/ai/data/scheduler/inference_scheduler.dart';
import 'package:mesh_chat_app/features/ai/domain/entities/ai_model_spec.dart';
import 'package:mesh_chat_app/features/ai/domain/entities/ai_settings.dart';
import 'package:mesh_chat_app/features/ai/domain/entities/assistant_message.dart';
import 'package:mesh_chat_app/features/ai/domain/entities/knowledge.dart';
import 'package:mesh_chat_app/features/ai/domain/entities/provider.dart';
import 'package:mesh_chat_app/features/ai/domain/entities/transcript.dart';
import 'package:mesh_chat_app/features/ai/domain/model_catalog.dart';
import 'package:mesh_chat_app/features/ai/domain/repositories/ai_repositories.dart';
import 'package:mesh_chat_app/features/ai/domain/services/ai_services.dart';
import 'package:mesh_chat_app/features/ai/presentation/cubit/ai_settings_cubit.dart';
import 'package:mesh_chat_app/features/ai/presentation/cubit/assistant_cubit.dart';
import 'package:mesh_chat_app/features/ai/presentation/cubit/chat_ai_cubits.dart';
import 'package:mesh_chat_app/features/ai/presentation/pages/ai_settings_page.dart';
import 'package:mesh_chat_app/features/ai/presentation/pages/assistant_page.dart';
import 'package:mesh_chat_app/features/ai/presentation/pages/knowledge_pages.dart';
import 'package:mesh_chat_app/features/ai/presentation/widgets/chat_ai_widgets.dart';

import 'helpers/ai_fakes.dart';

// ------------------------------------------------------------------- fakes

class _Settings implements AiSettingsRepository {
  _Settings(this._s);
  AiSettings _s;
  final _c = StreamController<AiSettings>.broadcast();
  @override
  AiSettings get current => _s;
  @override
  Stream<AiSettings> watch() async* {
    yield _s;
    yield* _c.stream;
  }

  @override
  Future<void> update(AiSettings s) async {
    _s = s;
    _c.add(s);
  }
}

class _Models implements ModelRepository {
  _Models(this._states);
  final Map<String, ModelInstallState> _states;
  @override
  Map<String, ModelInstallState> get states => _states;
  @override
  Stream<Map<String, ModelInstallState>> watchStates() async* {
    yield _states;
  }

  @override
  Future<DeviceProfile> deviceProfile() async =>
      const DeviceProfile(ramMb: 5900, freeDiskBytes: 1 << 34, androidSdk: 34, isArm64: true, isIos: false);
  @override
  Future<LocalAiSupport> localSupport() async => LocalAiSupport.supported;
  @override
  Future<Result<void>> importModel(AiModelSpec spec, String path) async => const Result.ok(null);
  @override
  void cancelImport(String modelId) {}
  @override
  Future<Result<void>> deleteModel(AiModelSpec spec) async => const Result.ok(null);
  @override
  bool isInstalled(String modelId) => _states[modelId] is ModelInstalled;
}

KnowledgeChunk _chunk(String id, String section, String text) => KnowledgeChunk(
  id: id,
  docPath: 'first_aid_basics.md',
  title: 'First aid basics',
  headingPath: ['First aid basics', section],
  text: text,
  language: 'en',
);

final _chunks = [
  _chunk(
    '0000000000000001',
    'Choking (adult)',
    '- If the person can cough, encourage them to keep coughing.\n- Give up to **5 back blows**.',
  ),
  _chunk(
    '0000000000000002',
    'Burns',
    '1. Remove the person from the heat source.\n2. **Cool the burn for 20 minutes.**',
  ),
];

class _Knowledge implements KnowledgeRepository {
  @override
  KnowledgeState get current => const KnowledgeState(
    status: KnowledgeIndexStatus.ready,
    progress: 1,
    contentHash: '0123456789abcdef',
    docs: [
      KnowledgeDoc(
        path: 'first_aid_basics.md',
        title: 'First aid basics',
        language: 'en',
        category: 'first-aid',
        lastReviewed: '2026-12-01',
        sources: ['European Resuscitation Council'],
        chunkCount: 2,
      ),
      KnowledgeDoc(
        path: 'emergency_contacts.md',
        title: 'Emergency phone numbers (Turkmenistan)',
        language: 'en',
        category: 'emergency',
        lastReviewed: '2026-12-01',
        sources: [],
        chunkCount: 4,
      ),
    ],
  );
  @override
  Stream<KnowledgeState> watch() async* {
    yield current;
  }

  @override
  Future<void> initialize() async {}
  @override
  Future<void> reindex() async {}
  @override
  Future<List<RetrievedChunk>> retrieve(String query) async => const [];
  @override
  List<KnowledgeChunk> chunksByIds(List<String> ids) => [
    for (final c in _chunks)
      if (ids.contains(c.id)) c,
  ];
  @override
  KnowledgeChunk? chunk(String id) => _chunks.where((c) => c.id == id).firstOrNull;
  @override
  List<KnowledgeChunk> chunksOf(String docPath) => _chunks;
}

ProviderCapability _provider({String name = 'Aygul', bool verified = true}) => ProviderCapability(
  nodeId: 'aaaaaaaaaaaaaaaa',
  publicKey: Uint8List(32),
  modelId: 'gemma-3-1b-it',
  maxContext: 4096,
  batteryPercent: 76,
  isCharging: true,
  accepting: true,
  queueLength: 1,
  queueCapacity: 3,
  contentHash: '0123456789abcdef',
  canRetrieve: true,
  hops: 1,
  adSeq: 1,
  seenAt: DateTime.now(),
  name: name,
  isVerifiedContact: verified,
);

class _Nearby implements NearbyAiRepository {
  _Nearby(this.list);
  final List<ProviderCapability> list;
  @override
  List<ProviderCapability> get providers => list;
  @override
  Stream<List<ProviderCapability>> watchProviders() async* {
    yield list;
  }
}

class _Picker implements ModelFilePicker {
  @override
  Future<String?> pick() async => null;
  @override
  Future<void> cleanup() async {}
}

class _Assistant implements AssistantRepository {
  _Assistant(this.messages, {this.remote = false});
  List<AssistantMessage> messages;
  final bool remote;
  final asked = <String>[];
  final _c = StreamController<List<AssistantMessage>>.broadcast();

  @override
  Stream<List<AssistantMessage>> watchMessages() async* {
    yield messages;
    yield* _c.stream;
  }

  @override
  Future<AnswerPlan> plan() async => remote ? AnswerRemotely(_provider()) : const AnswerLocally();

  @override
  Future<void> ask(String question, AnswerPlan plan) async {
    asked.add(question);
    messages = [
      ...messages,
      AssistantMessage(
        id: 'q${asked.length}',
        role: AssistantRole.user,
        text: question,
        createdAt: DateTime(2026, 12, 2, 9),
      ),
      AssistantMessage(
        id: 'a${asked.length}',
        role: AssistantRole.assistant,
        text: 'Answer to $question',
        createdAt: DateTime(2026, 12, 2, 9),
      ),
    ];
    _c.add(messages);
  }

  @override
  Future<void> stop() async {}
  @override
  Future<void> clear() async {
    messages = [];
    _c.add(messages);
  }
}

final _conversation = [
  AssistantMessage(
    id: '1',
    role: AssistantRole.user,
    text: 'My friend collapsed and is not breathing',
    createdAt: DateTime(2026, 12, 2, 9, 41),
  ),
  AssistantMessage(
    id: '2',
    role: AssistantRole.assistant,
    text:
        'Call emergency services now: ambulance 03 (003 from a mobile).\n\n**Start CPR:**\n- Push hard and fast in the centre of the chest\n- 100–120 compressions per minute',
    createdAt: DateTime(2026, 12, 2, 9, 41),
    emergency: true,
    fromKnowledgeBase: true,
    sources: const [
      SourceRef(
        chunkId: '0000000000000001',
        title: 'First aid basics',
        section: 'Unconscious and not breathing normally — CPR (adult)',
      ),
      SourceRef(chunkId: '0000000000000002', title: 'Emergency phone numbers (Turkmenistan)', section: 'Main numbers'),
    ],
  ),
  AssistantMessage(
    id: '3',
    role: AssistantRole.user,
    text: 'What dose of paracetamol?',
    createdAt: DateTime(2026, 12, 2, 9, 43),
  ),
  AssistantMessage(
    id: '4',
    role: AssistantRole.assistant,
    text: 'I can\'t tell you a dose. A typical tablet is 500 mg but ask a pharmacist.',
    createdAt: DateTime(2026, 12, 2, 9, 43),
    doseWarning: true,
    servedBy: 'Aygul',
    notice: 'Switched to Aygul (Elif stopped responding)',
  ),
  AssistantMessage(
    id: '5',
    role: AssistantRole.user,
    text: 'How far does the mesh reach?',
    createdAt: DateTime(2026, 12, 2, 9, 45),
  ),
  AssistantMessage(
    id: '6',
    role: AssistantRole.assistant,
    text: '',
    createdAt: DateTime(2026, 12, 2, 9, 45),
    status: AnswerStatus.failed,
    error: 'No other nearby phone can answer right now.',
  ),
  AssistantMessage(id: '7', role: AssistantRole.user, text: 'And now?', createdAt: DateTime(2026, 12, 2, 9, 46)),
  AssistantMessage(
    id: '8',
    role: AssistantRole.assistant,
    text: '',
    createdAt: DateTime(2026, 12, 2, 9, 46),
    status: AnswerStatus.streaming,
    notice: 'Loading the AI model…',
  ),
];

// ------------------------------------------------------------------ harness

const _sizes = {'pixel 7 (411×914)': Size(1080, 2400), 'small (360×640)': Size(720, 1280)};

Future<void> _pump(
  WidgetTester tester,
  Widget page, {
  required Size size,
  required Brightness brightness,
  AiSettingsCubit? settings,
  AssistantCubit? assistant,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = size.width / (size.width == 1080 ? 411 : 360);
  addTearDown(tester.view.reset);
  final s = settings ?? _settingsCubit();
  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider.value(value: s),
        if (assistant != null) BlocProvider.value(value: assistant),
      ],
      child: MaterialApp(theme: brightness == Brightness.light ? AppTheme.light() : AppTheme.dark(), home: page),
    ),
  );
  await tester.pump(const Duration(milliseconds: 50));
  await tester.pump(const Duration(milliseconds: 300));
}

AiSettingsCubit _settingsCubit({bool enabled = true, List<ProviderCapability>? providers}) => AiSettingsCubit(
  settings: _Settings(AiSettings(enabled: enabled, useNearbyAi: true, shareMyAi: true)),
  models: _Models({
    ModelCatalog.gemma3.id: const ModelInstalled(),
    ModelCatalog.gemma3Small.id: const ModelImporting(0.42),
    ModelCatalog.gemma4E2b.id: const ModelImportFailed(
      'The file is damaged or a different version (checksum mismatch). Download it again from the link.',
    ),
    ModelCatalog.gemma3nE2b.id: const ModelNotInstalled(),
    ModelCatalog.embeddingGemma.id: const ModelNotInstalled(),
  }),
  knowledge: _Knowledge(),
  nearby: _Nearby(providers ?? [_provider(), _provider(name: 'Merdan', verified: false)]),
  picker: _Picker(),
);

void _noErrors(WidgetTester tester) => expect(tester.takeException(), isNull);

void main() {
  for (final entry in _sizes.entries) {
    for (final b in Brightness.values) {
      final label = '${entry.key}, ${b.name}';

      testWidgets('settings: everything on, all model states — $label', (tester) async {
        await _pump(
          tester,
          AiSettingsPage(onOpenKnowledge: () {}, onOpenDebug: () {}, onOpenAssistant: () {}),
          size: entry.value,
          brightness: b,
        );
        expect(find.text('Offline assistant'), findsOneWidget);
        expect(find.text('Gemma 3 1B'), findsOneWidget);
        await tester.scrollUntilVisible(find.text('Merdan'), 300, scrollable: find.byType(Scrollable).first);
        expect(find.textContaining('Aygul'), findsWidgets);
        _noErrors(tester);
      });

      testWidgets('assistant: emergency, sources, dose, failover, error, streaming — $label', (tester) async {
        final cubit = AssistantCubit(repository: _Assistant(_conversation));
        await _pump(
          tester,
          AssistantPage(onOpenSource: (_) {}, onOpenSettings: () {}),
          size: entry.value,
          brightness: b,
          assistant: cubit,
        );
        expect(find.text('Assistant'), findsOneWidget);
        // Oldest first at the top of a reversed list: drag down to reach it.
        for (var i = 0; i < 6 && find.text('Call for help first').evaluate().isEmpty; i++) {
          await tester.drag(find.byType(ListView), const Offset(0, 500));
          await tester.pump(const Duration(milliseconds: 300));
        }
        expect(find.text('Call for help first'), findsOneWidget);
        expect(find.textContaining('003', findRichText: true), findsWidgets);
        _noErrors(tester);
        unawaited(cubit.close());
      });

      testWidgets('assistant: welcome screen — $label', (tester) async {
        final cubit = AssistantCubit(repository: _Assistant([]));
        await _pump(
          tester,
          AssistantPage(onOpenSource: (_) {}, onOpenSettings: () {}),
          size: entry.value,
          brightness: b,
          assistant: cubit,
        );
        expect(find.text('Ask anything, offline'), findsOneWidget);
        _noErrors(tester);
        unawaited(cubit.close());
      });

      testWidgets('guide list and document viewer — $label', (tester) async {
        await _pump(
          tester,
          KnowledgePage(repository: _Knowledge()),
          size: entry.value,
          brightness: b,
        );
        expect(find.text('Ready to search'), findsOneWidget);
        await tester.tap(find.text('First aid basics'));
        await tester.pumpAndSettle();
        expect(find.text('Burns'), findsOneWidget);
        _noErrors(tester);
      });
    }
  }

  testWidgets('settings: AI off shows only the switch; turning it on reveals the rest', (tester) async {
    final s = _settingsCubit(enabled: false);
    await _pump(
      tester,
      AiSettingsPage(onOpenKnowledge: () {}, onOpenDebug: () {}, onOpenAssistant: () {}),
      size: const Size(1080, 2400),
      brightness: Brightness.light,
      settings: s,
    );
    expect(find.text('Model on this phone'.toUpperCase()), findsNothing);
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(find.text('Model on this phone'.toUpperCase()), findsOneWidget);
  });

  testWidgets('settings: "Add" opens the download + import sheet', (tester) async {
    await _pump(
      tester,
      AiSettingsPage(onOpenKnowledge: () {}, onOpenDebug: () {}, onOpenAssistant: () {}),
      size: const Size(1080, 2400),
      brightness: Brightness.light,
    );
    await tester.tap(find.text('Add').first);
    await tester.pumpAndSettle();
    expect(find.text('Copy download link'), findsOneWidget);
    expect(find.text('Choose file'), findsOneWidget);
    _noErrors(tester);
  });

  testWidgets('assistant: a question for a nearby phone asks for consent first', (tester) async {
    final repo = _Assistant([], remote: true);
    final cubit = AssistantCubit(repository: repo);
    await _pump(
      tester,
      AssistantPage(onOpenSource: (_) {}, onOpenSettings: () {}),
      size: const Size(1080, 2400),
      brightness: Brightness.light,
      assistant: cubit,
    );
    await tester.enterText(find.byType(TextField), 'Is heat stroke dangerous?');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Send to a nearby phone?'), findsOneWidget);
    expect(find.textContaining('Verified contact'), findsOneWidget);
    expect(find.text('Is heat stroke dangerous?'), findsOneWidget, reason: 'shows exactly what is sent');
    expect(repo.asked, isEmpty, reason: 'nothing sent before consent');
    await tester.tap(find.text('Send'));
    await tester.pumpAndSettle();
    expect(repo.asked, ['Is heat stroke dangerous?']);
    expect(find.text('Answer to Is heat stroke dangerous?'), findsOneWidget);
    unawaited(cubit.close());
  });

  testWidgets('assistant: declining consent sends nothing', (tester) async {
    final repo = _Assistant([], remote: true);
    final cubit = AssistantCubit(repository: repo);
    await _pump(
      tester,
      AssistantPage(onOpenSource: (_) {}, onOpenSettings: () {}),
      size: const Size(1080, 2400),
      brightness: Brightness.dark,
      assistant: cubit,
    );
    await tester.enterText(find.byType(TextField), 'secret question');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(repo.asked, isEmpty);
    unawaited(cubit.close());
  });

  testWidgets('chat: catch-up sheet summarises with the local model', (tester) async {
    final engine = FakeInferenceEngine(
      tokens: ['- Merdan', ' asked', ' about', ' Saturday.'],
      tokenDelay: const Duration(milliseconds: 5),
    );
    final scheduler = InferenceScheduler(engine: engine, activeModel: testModel);
    final service = ChatAssistService(scheduler: scheduler);
    final lines = [
      for (var i = 0; i < 5; i++)
        TranscriptLine(
          fromMe: i.isEven,
          author: 'Merdan',
          text: 'Message $i about the trip',
          at: DateTime(2026, 12, 2, 9, i),
        ),
    ];
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1080 / 411;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          appBar: AppBar(
            actions: [CatchUpButton(unread: lines.sublist(2), recent: lines, createCubit: () => CatchUpCubit(service))],
          ),
        ),
      ),
    );
    expect(find.text('3'), findsOneWidget, reason: 'unread badge');
    await tester.tap(find.byType(CatchUpButton));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Catching up'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(find.text('While you were away'), findsOneWidget);
    expect(find.textContaining('Merdan asked about Saturday'), findsOneWidget);
    expect(engine.generations, 1);
    _noErrors(tester);
    unawaited(scheduler.dispose());
  });

  testWidgets('chat: smart replies appear and send on tap', (tester) async {
    final engine = FakeInferenceEngine(
      tokens: ['Sounds good!\n', '1. See you there\n', '- Can\'t make it'],
      tokenDelay: const Duration(milliseconds: 5),
    );
    final scheduler = InferenceScheduler(engine: engine, activeModel: testModel);
    final cubit = SmartRepliesCubit(ChatAssistService(scheduler: scheduler), allowed: () async => true);
    final sent = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: BlocProvider.value(
            value: cubit,
            child: SmartReplyBar(
              onSend: (t) async {
                sent.add(t);
                return true;
              },
            ),
          ),
        ),
      ),
    );
    cubit.update([
      TranscriptLine(fromMe: false, author: 'Merdan', text: 'Meet at 8 tomorrow?', at: DateTime(2026)),
    ], lastKey: 'm1');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('Sounds good!'), findsOneWidget);
    expect(find.text('See you there'), findsOneWidget, reason: 'numbering stripped');
    await tester.tap(find.text('See you there'));
    await tester.pumpAndSettle();
    expect(sent, ['See you there']);
    expect(find.text('Sounds good!'), findsNothing, reason: 'bar hides after sending');
    unawaited(cubit.close());
    unawaited(scheduler.dispose());
  });

  testWidgets('chat: no smart replies when the battery gate says no', (tester) async {
    final engine = FakeInferenceEngine(tokens: ['Yes']);
    final scheduler = InferenceScheduler(engine: engine, activeModel: testModel);
    final cubit = SmartRepliesCubit(ChatAssistService(scheduler: scheduler), allowed: () async => false);
    cubit.update([TranscriptLine(fromMe: false, author: 'M', text: 'Hi?', at: DateTime(2026))], lastKey: 'x');
    await tester.pump(const Duration(seconds: 2));
    expect(engine.generations, 0, reason: 'the model is never started for suggestions');
    unawaited(cubit.close());
    unawaited(scheduler.dispose());
  });
}
