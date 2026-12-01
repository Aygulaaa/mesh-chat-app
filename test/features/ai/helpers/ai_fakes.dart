import 'package:mesh_chat_app/features/ai/data/mesh/provider_service.dart';
import 'package:mesh_chat_app/features/ai/domain/entities/ai_model_spec.dart';
import 'package:mesh_chat_app/features/ai/domain/entities/inference.dart';
import 'package:mesh_chat_app/features/ai/domain/entities/knowledge.dart';
import 'package:mesh_chat_app/features/ai/domain/model_catalog.dart';
import 'package:mesh_chat_app/features/ai/domain/services/ai_services.dart';

/// Deterministic stand-in for the LLM: streams [tokens] with [tokenDelay]
/// between them. No model is ever loaded in tests.
class FakeInferenceEngine implements InferenceEngine {
  FakeInferenceEngine({
    List<String>? tokens,
    this.tokenDelay = const Duration(milliseconds: 20),
    this.loadDelay = Duration.zero,
    this.name = 'engine',
  }) : tokens = tokens ?? ['Hello', ' from', ' the', ' fake', ' model', '.'];

  List<String> tokens;
  Duration tokenDelay;
  Duration loadDelay;
  final String name;

  /// Every prompt this engine was asked to run.
  final List<InferencePrompt> prompts = [];
  int generations = 0;
  int stops = 0;
  String? _loaded;
  bool _stopRequested = false;

  /// When true, generation never produces tokens (a hung provider).
  bool hang = false;

  @override
  String? get loadedModelId => _loaded;

  @override
  Future<Duration> ensureLoaded(AiModelSpec spec) async {
    if (_loaded == spec.id) return Duration.zero;
    if (loadDelay > Duration.zero) await Future<void>.delayed(loadDelay);
    _loaded = spec.id;
    return loadDelay;
  }

  @override
  Stream<String> generate(InferencePrompt prompt) async* {
    prompts.add(prompt);
    generations++;
    _stopRequested = false;
    if (hang) {
      while (!_stopRequested) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      return;
    }
    for (final t in tokens) {
      if (_stopRequested) return;
      await Future<void>.delayed(tokenDelay);
      if (_stopRequested) return;
      yield t;
    }
  }

  @override
  Future<void> stop() async {
    stops++;
    _stopRequested = true;
  }

  @override
  Future<void> unload() async => _loaded = null;
}

class FakeDeviceProbe implements DeviceProbe {
  FakeDeviceProbe({
    this.battery_ = const BatteryInfo(percent: 80, charging: false),
    this.profile_ = const DeviceProfile(
      ramMb: 8000,
      freeDiskBytes: 20000000000,
      androidSdk: 34,
      isArm64: true,
      isIos: false,
    ),
  });

  BatteryInfo battery_;
  DeviceProfile profile_;

  @override
  Future<BatteryInfo> battery() async => battery_;

  @override
  Future<DeviceProfile> profile() async => profile_;
}

class FakeKnowledge implements KnowledgeAccess {
  FakeKnowledge({this.chunks = const [], this.canRetrieve = false, this.contentHash = '0011223344556677'});

  final List<KnowledgeChunk> chunks;

  @override
  final bool canRetrieve;

  @override
  final String contentHash;

  @override
  List<KnowledgeChunk> chunksByIds(List<String> ids) =>
      [for (final c in chunks) if (ids.contains(c.id)) c];

  @override
  Future<List<RetrievedChunk>> retrieve(String query) async =>
      [for (final c in chunks) RetrievedChunk(c, 0.9)];
}

AiModelSpec testModel() => ModelCatalog.gemma3;
