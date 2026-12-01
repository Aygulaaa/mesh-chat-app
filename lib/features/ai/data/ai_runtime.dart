import 'dart:async';

import '../../../core/constants/ai_constants.dart';
import '../../../core/utils/serial_queue.dart';
import '../../contacts/domain/entities/contact.dart';
import '../domain/entities/ai_model_spec.dart';
import '../domain/entities/ai_settings.dart';
import '../domain/entities/provider.dart';
import '../domain/model_catalog.dart';
import '../domain/repositories/ai_repositories.dart';
import '../domain/services/ai_services.dart';
import 'engine/edge_ai_engine.dart';
import 'knowledge/knowledge_repository_impl.dart';
import 'mesh/ai_mesh_data_source.dart';
import 'mesh/provider_selection.dart';
import 'mesh/provider_service.dart';
import 'mesh/remote_inference_client.dart';
import 'models/model_repository_impl.dart';
import 'scheduler/inference_scheduler.dart';

/// Starts and stops every AI component from the user's settings.
///
/// ```
/// AI off                → nothing loaded, no AI packets sent or answered
/// AI on                 → knowledge base parsed; index built if the
///                         embedding model is imported
/// + model imported      → local answers (model loads on first question)
/// + "Use nearby AI"     → listen to capability ads, mesh client ready
/// + "Share my AI"       → provider: ads + answering nearby questions
/// ```
/// Reconciliation is serialized, so rapid toggles cannot interleave.
class AiRuntime implements NearbyAiRepository {
  AiRuntime({
    required AiSettingsRepository settings,
    required ModelRepositoryImpl models,
    required DeviceProbe device,
    required EdgeAiBootstrap bootstrap,
    required InferenceEngine engine,
    required InferenceScheduler scheduler,
    required KnowledgeRepositoryImpl knowledge,
    required AiMeshPort port,
    required CapabilityTable providers,
    required ProviderService provider,
    required RemoteInferenceClient client,
    required Stream<List<Contact>> contacts,
    Stream<bool>? foreground,
    bool Function()? isForeground,
  })  : _foregroundChanges = foreground ?? const Stream.empty(),
        _isForeground = isForeground ?? (() => true), _settings = settings,
        _models = models,
        _device = device,
        _bootstrap = bootstrap,
        _engine = engine,
        _scheduler = scheduler,
        _knowledge = knowledge,
        _port = port,
        _table = providers,
        _provider = provider,
        _client = client,
        _contacts = contacts;

  final AiSettingsRepository _settings;
  final ModelRepositoryImpl _models;
  final DeviceProbe _device;
  final EdgeAiBootstrap _bootstrap;
  final InferenceEngine _engine;
  final InferenceScheduler _scheduler;
  final KnowledgeRepositoryImpl _knowledge;
  final AiMeshPort _port;
  final CapabilityTable _table;
  final ProviderService _provider;
  final RemoteInferenceClient _client;
  final Stream<List<Contact>> _contacts;
  final Stream<bool> _foregroundChanges;
  final bool Function() _isForeground;
  Timer? _idleTimer;

  final _queue = SerialQueue();
  final List<StreamSubscription<dynamic>> _subs = [];
  StreamSubscription<InboundCaps>? _capsSub;
  LocalAiSupport _support = LocalAiSupport.supported;
  Map<String, Contact> _contactsById = {};
  Embedder? _embedder;
  String? _kbFor; // which embedder state the knowledge base was set up for

  LocalAiSupport get support => _support;

  /// The model that answers on this phone, or `null`.
  AiModelSpec? get localModel {
    final s = _settings.current;
    if (!s.enabled || _support != LocalAiSupport.supported) return null;
    final spec = ModelCatalog.byId(s.languageModelId);
    if (spec == null || !_models.isInstalled(spec.id)) return null;
    return spec;
  }

  Future<void> start() async {
    _support = localAiSupport(await _device.profile());
    _subs
      ..add(_settings.watch().listen((_) => _reconcileSoon()))
      ..add(_models.watchStates().listen((_) => _reconcileSoon()))
      ..add(_scheduler.changes.listen((_) => _scheduleIdleUnload()))
      ..add(_foregroundChanges.listen((fg) {
        // Off screen: suggestions are pointless, and the model should not
        // sit in memory (Android kills big background apps, which would
        // also stop the mesh relay).
        if (!fg) unawaited(_scheduler.cancelPriority(JobPriority.background, 'App in background'));
        _scheduleIdleUnload();
      }))
      ..add(_contacts.listen((list) {
        _contactsById = {for (final c in list) c.id: c};
        for (final p in _table.live) {
          final c = _contactsById[p.nodeId];
          if (c != null) _table.setContact(p.nodeId, c.displayName, verified: c.isVerified);
        }
      }));
  }

  void _reconcileSoon() => unawaited(_queue.run(_reconcile));

  Future<void> _reconcile() async {
    final s = _settings.current;
    if (!s.enabled) {
      await _shutdown();
      return;
    }
    await _setUpKnowledge();
    await _setUpNearby(s);
    if (s.shareMyAi && localModel != null) {
      await _provider.start();
    } else {
      await _provider.stop();
    }
    // A different model was selected: free the old one's memory.
    final loaded = _engine.loadedModelId;
    if (loaded != null && loaded != localModel?.id) {
      await _scheduler.cancelAll('The model was changed');
      await _engine.unload();
    }
  }

  Future<void> _setUpKnowledge() async {
    final embedderSpec = ModelCatalog.embeddingGemma;
    final usable = _support == LocalAiSupport.supported && _models.isInstalled(embedderSpec.id);
    final key = usable ? embedderSpec.id : 'none';
    if (_kbFor == key) return;
    _kbFor = key;
    if (!usable) {
      await _closeEmbedder();
    }
    await _knowledge.initialize();
  }

  /// Opened lazily by the knowledge repository (see DI).
  Future<Embedder?> openEmbedder() async {
    final spec = ModelCatalog.embeddingGemma;
    if (!_settings.current.enabled ||
        _support != LocalAiSupport.supported ||
        !_models.isInstalled(spec.id)) {
      return null;
    }
    try {
      return _embedder ??= await EdgeAiEmbedder.open(
        bootstrap: _bootstrap,
        spec: spec,
        path: _models.pathOf(spec),
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _closeEmbedder() async {
    final e = _embedder;
    _embedder = null;
    await _knowledge.detachEmbedder();
    if (e != null) await e.close();
  }

  Future<void> _setUpNearby(AiSettings s) async {
    // Ads are useful to requesters; a provider-only phone ignores them.
    if (s.useNearbyAi) {
      _capsSub ??= _port.caps.listen((c) {
        if (c.senderId == _port.myNodeId) return;
        final contact = _contactsById[c.senderId];
        _table.upsert(capabilityFrom(
          c,
          DateTime.now(),
          name: contact?.displayName,
          verified: contact?.isVerified ?? false,
        ));
      });
      _client.start();
    } else {
      await _capsSub?.cancel();
      _capsSub = null;
      await _client.stop();
      _table.clear();
    }
  }

  Future<void> _shutdown() async {
    await _provider.stop();
    await _capsSub?.cancel();
    _capsSub = null;
    await _client.stop();
    _table.clear();
    await _scheduler.cancelAll();
    await _engine.unload();
    await _closeEmbedder();
    _kbFor = null;
  }

  /// Called before a model file is deleted.
  Future<void> beforeDelete(AiModelSpec spec) => _queue.run(() async {
        if (spec.role == AiModelRole.embedder) {
          await _closeEmbedder();
          _kbFor = null;
        } else if (_engine.loadedModelId == spec.id) {
          await _provider.stop();
          await _scheduler.cancelAll('The model was deleted');
          await _engine.unload();
        }
        await _bootstrap.unregister(spec);
      });

  // NearbyAiRepository
  @override
  List<ProviderCapability> get providers => _table.live;

  @override
  Stream<List<ProviderCapability>> watchProviders() async* {
    yield _table.live;
    yield* _table.changes;
  }

  // ---------------------------------------------------------------- battery

  /// Smart replies never load the model just for themselves: they run when
  /// it is already in memory (the user used AI recently) or the phone is
  /// charging — and never on a low battery.
  Future<bool> smartRepliesAllowed() async {
    final b = await _device.battery();
    final low = !b.charging && (b.percent ?? 100) < AiConstants.minProviderBattery;
    if (low || !_isForeground()) return false;
    return _engine.loadedModelId != null || b.charging;
  }

  /// Frees the model after a quiet period: [AiConstants.modelIdleUnload] on
  /// screen, [AiConstants.modelIdleUnloadBackground] in the background. A
  /// phone that shares its AI keeps it loaded to answer quickly.
  void _scheduleIdleUnload() {
    _idleTimer?.cancel();
    if (_engine.loadedModelId == null || _scheduler.isBusy || _scheduler.pendingCount > 0) return;
    if (_provider.isRunning) return;
    final wait = _isForeground() ? AiConstants.modelIdleUnload : AiConstants.modelIdleUnloadBackground;
    _idleTimer = Timer(wait, () => unawaited(_queue.run(() async {
          if (_scheduler.isBusy || _scheduler.pendingCount > 0 || _provider.isRunning) return;
          await _engine.unload();
        })));
  }

  Future<void> dispose() async {
    _idleTimer?.cancel();
    for (final s in _subs) {
      await s.cancel();
    }
    await _shutdown();
  }
}
