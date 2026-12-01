import 'dart:async';
import 'dart:io';

import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:flutter_edge_ai_litertlm/flutter_edge_ai_litertlm.dart';
import 'package:flutter_edge_ai_rag/flutter_edge_ai_rag.dart';
import 'package:flutter_edge_ai_sqlite/flutter_edge_ai_sqlite.dart';

import '../../domain/entities/ai_model_spec.dart';
import '../../domain/entities/inference.dart';
import '../../domain/services/ai_services.dart';

// The only files that import flutter_edge_ai. Everything above depends on
// the interfaces in domain/services, which tests replace with fakes.

/// One-time plugin setup. Only called on phones that can run models
/// (Android 11+ arm64, iOS): older phones never load the native library.
class EdgeAiBootstrap {
  bool _done = false;
  Future<void>? _running;

  Future<void> ensureInitialized() {
    if (_done) return Future.value();
    return _running ??= () async {
      await FlutterEdgeAi.initialize(
        // No Hugging Face token and no network sources: models are imported
        // from files the user downloaded (docs/ai/PLAN.md §0).
        inferenceEngines: const [LiteRtLmEngine()],
        embeddingBackends: const [LiteRtEmbeddingBackend()],
      );
      _done = true;
    }();
  }

  /// Forgets an imported model in the plugin's registry (the file itself is
  /// deleted by the model repository). Never fails: the model may never
  /// have been registered.
  Future<void> unregister(AiModelSpec spec) async {
    if (!_done) return;
    try {
      if (spec.role == AiModelRole.embedder) {
        await FlutterEdgeAi.uninstallEmbedder();
      } else {
        await FlutterEdgeAi.uninstallModel(spec.fileName);
      }
    } catch (_) {
      // not registered
    }
  }
}

/// [InferenceEngine] over a LiteRT-LM `.litertlm` model.
class EdgeAiInferenceEngine implements InferenceEngine {
  EdgeAiInferenceEngine({
    required EdgeAiBootstrap bootstrap,
    required String Function(AiModelSpec spec) pathOf,
  })  : _bootstrap = bootstrap,
        _pathOf = pathOf;

  final EdgeAiBootstrap _bootstrap;
  final String Function(AiModelSpec spec) _pathOf;
  InferenceModel? _model;
  String? _loadedId;
  InferenceChat? _chat;

  @override
  String? get loadedModelId => _loadedId;

  @override
  Future<Duration> ensureLoaded(AiModelSpec spec) async {
    if (_loadedId == spec.id && _model != null) return Duration.zero;
    final sw = Stopwatch()..start();
    await _bootstrap.ensureInitialized();
    await unload();
    // Registers the imported file (in place, no copy) and makes it active.
    await FlutterEdgeAi.installModel(
      modelType: spec.family == AiModelFamily.gemma4 ? ModelType.gemma4 : ModelType.gemmaIt,
      fileType: ModelFileType.litertlm,
    ).fromFile(_pathOf(spec)).install();
    // GPU first; the LiteRT-LM engine falls back to CPU by itself.
    _model = await FlutterEdgeAi.getActiveModel(
      maxTokens: spec.contextTokens,
      preferredBackend: PreferredBackend.gpu,
    );
    _loadedId = spec.id;
    return sw.elapsed;
  }

  @override
  Stream<String> generate(InferencePrompt prompt) async* {
    final model = _model;
    if (model == null) throw StateError('Model not loaded');
    final chat = await model.openChat(
      systemInstruction: prompt.system,
      maxOutputTokens: prompt.maxOutputTokens,
      temperature: prompt.temperature,
    );
    _chat = chat;
    try {
      // History is folded into one user turn: small models handle a plain
      // transcript more reliably than replayed model turns.
      await chat.addQueryChunk(Message.text(text: _flatten(prompt.turns), isUser: true));
      await for (final r in chat.generateChatResponseAsync()) {
        if (r is TextResponse) yield r.token;
      }
    } finally {
      _chat = null;
      await chat.close();
    }
  }

  static String _flatten(List<PromptTurn> turns) {
    if (turns.length == 1) return turns.single.text;
    final b = StringBuffer('Earlier in this conversation:\n');
    for (final t in turns.take(turns.length - 1)) {
      b.writeln('${t.isUser ? 'User' : 'Assistant'}: ${t.text}');
    }
    b
      ..writeln()
      ..write(turns.last.text);
    return b.toString();
  }

  @override
  Future<void> stop() async => _chat?.stopGeneration();

  @override
  Future<void> unload() async {
    final m = _model;
    _model = null;
    _loadedId = null;
    if (m != null) await m.close();
  }
}

/// [Embedder] over EmbeddingGemma (`.litertlm`, tokenizer included).
class EdgeAiEmbedder implements Embedder {
  EdgeAiEmbedder._(this._model, this.modelId);

  static Future<EdgeAiEmbedder> open({
    required EdgeAiBootstrap bootstrap,
    required AiModelSpec spec,
    required String path,
  }) async {
    await bootstrap.ensureInitialized();
    await FlutterEdgeAi.installEmbedder().modelFromFile(path).install();
    final model = await FlutterEdgeAi.getActiveEmbedder();
    return EdgeAiEmbedder._(model, spec.id);
  }

  final EmbeddingModel _model;

  @override
  final String modelId;

  @override
  int get dimension => _model.dimension;

  @override
  Future<List<double>> embedQuery(String text) =>
      _model.embed(EmbeddingInput.text(text), taskType: TaskType.retrievalQuery);

  @override
  Future<List<double>> embedDocument(String text) =>
      _model.embed(EmbeddingInput.text(text), taskType: TaskType.retrievalDocument);

  @override
  Future<void> close() => _model.close();
}

/// [VectorStore] over the flutter_edge_ai SQLite (sqlite-vec) store.
class SqliteVectorStore implements VectorStore {
  SqliteVectorStore({required String databasePath}) : _path = databasePath;

  final String _path;
  // Lazy: nothing of the plugin is touched until the index is first opened.
  late final _rag = FlutterEdgeAiRag(providers: const [SqliteVectorStoreProvider()]);
  RagIndex? _index;

  RagIndex get _i {
    final i = _index;
    if (i == null) throw StateError('Vector store not open');
    return i;
  }

  @override
  Future<void> open({required String profileId, required int dimension}) async {
    await close();
    final profile = EmbeddingProfile(id: profileId, dimension: dimension);
    final spec = VectorStoreSpec(
      providerId: SqliteVectorStoreProvider.providerId,
      location: _path,
    );
    try {
      _index = await _rag.openVectors(spec: spec, profile: profile);
    } catch (_) {
      // The index was built by another embedder (different profile):
      // it is only a cache of the bundled files, so rebuild it from scratch.
      for (final suffix in const ['', '-wal', '-shm', '-journal']) {
        final f = File('$_path$suffix');
        if (f.existsSync()) await f.delete();
      }
      _index = await _rag.openVectors(spec: spec, profile: profile);
    }
  }

  @override
  Future<void> add({
    required String id,
    required List<double> vector,
    required String content,
  }) =>
      _i.addVector(id: id, embedding: vector, content: content);

  @override
  Future<List<VectorHit>> search(
    List<double> vector, {
    required int topK,
    required double threshold,
  }) async {
    final hits = await _i.searchVector(embedding: vector, topK: topK, threshold: threshold);
    return [for (final h in hits) VectorHit(h.id, h.similarity)];
  }

  @override
  Future<void> clear() => _i.clear();

  @override
  Future<int> count() async => (await _i.stats()).documentCount;

  @override
  Future<void> close() async {
    final i = _index;
    _index = null;
    if (i != null) await i.dispose();
  }
}
