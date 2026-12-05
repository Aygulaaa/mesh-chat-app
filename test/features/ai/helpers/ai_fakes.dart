import 'dart:math' as math;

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
  List<KnowledgeChunk> chunksByIds(List<String> ids) => [
    for (final c in chunks)
      if (ids.contains(c.id)) c,
  ];

  @override
  Future<List<RetrievedChunk>> retrieve(String query) async => [for (final c in chunks) RetrievedChunk(c, 0.9)];
}

AiModelSpec testModel() => ModelCatalog.gemma3;

/// Deterministic "embedding": hashed bag of word stems (lower-case,
/// letters only, stop words dropped, first 5 letters kept), L2-normalised.
/// Good enough to check that retrieval wiring finds the obviously right
/// section.
class FakeEmbedder implements Embedder {
  int documents = 0;
  int queries = 0;

  static const _stop = {
    'the',
    'and',
    'for',
    'you',
    'your',
    'with',
    'how',
    'should',
    'use',
    'not',
    'are',
    'can',
    'this',
    'that',
    'from',
    'into',
    'out',
    'any',
    'all',
    'has',
    'have',
    'its',
    'but',
    'what',
    'when',
    'then',
    'them',
    'they',
    'there',
    'their',
    'who',
    'was',
    'were',
    'will',
    'about',
  };

  @override
  String get modelId => 'fake-embedder';

  @override
  int get dimension => 2048;

  List<double> _vec(String text) {
    final v = List<double>.filled(dimension, 0);
    for (final w in text.toLowerCase().split(RegExp(r'[^\p{L}]+', unicode: true))) {
      if (w.length < 3 || _stop.contains(w)) continue;
      final stem = w.length > 5 ? w.substring(0, 5) : w;
      v[stem.hashCode % dimension] += 1;
    }
    final norm = v.fold<double>(0, (s, x) => s + x * x);
    if (norm == 0) return v;
    final n = math.sqrt(norm);
    return [for (final x in v) x / n];
  }

  @override
  Future<List<double>> embedDocument(String text) async {
    documents++;
    return _vec(text);
  }

  @override
  Future<List<double>> embedQuery(String text) async {
    queries++;
    return _vec(text);
  }

  @override
  Future<void> close() async {}
}

/// Brute-force cosine store (vectors are normalised, so dot product).
class InMemoryVectorStore implements VectorStore {
  final Map<String, List<double>> _v = {};
  String? profile;

  @override
  Future<void> open({required String profileId, required int dimension}) async {
    if (profile != null && profile != profileId) _v.clear();
    profile = profileId;
  }

  @override
  Future<void> add({required String id, required List<double> vector, required String content}) async =>
      _v[id] = vector;

  @override
  Future<List<VectorHit>> search(List<double> vector, {required int topK, required double threshold}) async {
    final hits = <VectorHit>[];
    _v.forEach((id, x) {
      var dot = 0.0;
      for (var i = 0; i < x.length; i++) {
        dot += x[i] * vector[i];
      }
      if (dot >= threshold) hits.add(VectorHit(id, dot));
    });
    hits.sort((a, b) => b.similarity.compareTo(a.similarity));
    return hits.take(topK).toList();
  }

  @override
  Future<void> clear() async => _v.clear();

  @override
  Future<int> count() async => _v.length;

  @override
  Future<void> close() async {}
}
