import 'dart:async';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/constants/ai_constants.dart';
import '../../domain/entities/knowledge.dart';
import '../../domain/repositories/ai_repositories.dart';
import '../../domain/services/ai_services.dart';
import '../mesh/provider_service.dart';
import 'markdown_chunker.dart';

/// The offline knowledge base.
///
/// * Files: every `.md` under `assets/knowledge/` (found through the asset
///   manifest, so adding a file needs no code change). Files without front
///   matter (the folder's README) are skipped.
/// * Index: chunk embeddings in the SQLite vector store, rebuilt when the
///   content hash or the embedder changes. The index is a cache: it can
///   always be rebuilt from the bundled files.
/// * Without an embedding model the documents are still listed and their
///   chunks can be cited by id (for nearby phones), but nothing is searched.
class KnowledgeRepositoryImpl implements KnowledgeRepository, KnowledgeAccess {
  KnowledgeRepositoryImpl({
    required AssetBundle bundle,
    required VectorStore store,
    required Future<Embedder?> Function() embedder,
    required SharedPreferencesAsync prefs,
    MarkdownChunker chunker = const MarkdownChunker(),
    double similarityThreshold = AiConstants.similarityThreshold,
  })  : _bundle = bundle,
        _threshold = similarityThreshold,
        _store = store,
        _embedder = embedder,
        _prefs = prefs,
        _chunker = chunker;

  final AssetBundle _bundle;
  final VectorStore _store;
  final Future<Embedder?> Function() _embedder;
  final SharedPreferencesAsync _prefs;
  final MarkdownChunker _chunker;

  /// Minimum cosine similarity for a chunk to count as relevant. Calibrated
  /// for the shipped embedder; injectable so tests can use a simpler one.
  final double _threshold;

  static const _indexKey = 'ai.kbIndexKey';

  KnowledgeState _state = const KnowledgeState();
  final _changes = StreamController<KnowledgeState>.broadcast();
  final Map<String, KnowledgeChunk> _chunks = {};
  final Map<String, List<KnowledgeChunk>> _byDoc = {};
  bool _loaded = false;
  Future<void>? _indexing;
  Embedder? _activeEmbedder;

  @override
  KnowledgeState get current => _state;

  @override
  Stream<KnowledgeState> watch() async* {
    yield _state;
    yield* _changes.stream;
  }

  void _emit(KnowledgeState s) {
    _state = s;
    if (!_changes.isClosed) _changes.add(s);
  }

  // KnowledgeAccess (provider side)
  @override
  String get contentHash => _state.contentHash;
  @override
  bool get canRetrieve => _state.canRetrieve;

  @override
  Future<void> initialize() async {
    await _loadFiles();
    final embedder = await _embedder();
    if (embedder == null) {
      _activeEmbedder = null;
      _emit(_state.copyWith(status: KnowledgeIndexStatus.noEmbedder, clearError: true));
      return;
    }
    final key = _keyFor(embedder);
    final stored = await _prefs.getString(_indexKey);
    try {
      await _store.open(profileId: embedder.modelId, dimension: embedder.dimension);
      if (stored == key && await _store.count() == _chunks.length) {
        _activeEmbedder = embedder;
        _emit(_state.copyWith(status: KnowledgeIndexStatus.ready, progress: 1, clearError: true));
        return;
      }
    } catch (_) {
      // fall through to a full rebuild
    }
    await _index(embedder);
  }

  @override
  Future<void> reindex() async {
    await _loadFiles(force: true);
    final embedder = await _embedder();
    if (embedder == null) {
      _emit(_state.copyWith(status: KnowledgeIndexStatus.noEmbedder));
      return;
    }
    await _index(embedder);
  }

  String _keyFor(Embedder e) =>
      '${_state.contentHash}:${e.modelId}:${e.dimension}:${AiConstants.chunkerVersion}';

  Future<void> _loadFiles({bool force = false}) async {
    if (_loaded && !force) return;
    final manifest = await AssetManifest.loadFromAssetBundle(_bundle);
    final paths = manifest
        .listAssets()
        .where((a) => a.startsWith(AiConstants.knowledgeAssetDir) && a.endsWith('.md'))
        .toList()
      ..sort();
    final raw = <String, String>{};
    for (final path in paths) {
      raw[path.substring(AiConstants.knowledgeAssetDir.length)] = await _bundle.loadString(path, cache: false);
    }
    final docs = <KnowledgeDoc>[];
    _chunks.clear();
    _byDoc.clear();
    for (final e in raw.entries) {
      final parsed = _chunker.parse(e.key, e.value);
      if (parsed == null) continue;
      docs.add(parsed.doc);
      _byDoc[e.key] = parsed.chunks;
      for (final c in parsed.chunks) {
        _chunks[c.id] = c;
      }
    }
    docs.sort((a, b) => a.title.compareTo(b.title));
    _loaded = true;
    _emit(_state.copyWith(docs: docs, contentHash: MarkdownChunker.contentHash(raw)));
  }

  Future<void> _index(Embedder embedder) => _indexing ??= () async {
        _activeEmbedder = null;
        _emit(_state.copyWith(status: KnowledgeIndexStatus.indexing, progress: 0, clearError: true));
        try {
          await _store.open(profileId: embedder.modelId, dimension: embedder.dimension);
          await _store.clear();
          final all = _chunks.values.toList();
          for (var i = 0; i < all.length; i++) {
            final c = all[i];
            // The label (title › section) is embedded with the text: a
            // question about "burns" should find the Burns section.
            final v = await embedder.embedDocument('${c.label}\n\n${c.text}');
            await _store.add(id: c.id, vector: v, content: c.text);
            _emit(_state.copyWith(progress: (i + 1) / all.length));
          }
          await _prefs.setString(_indexKey, _keyFor(embedder));
          _activeEmbedder = embedder;
          _emit(_state.copyWith(status: KnowledgeIndexStatus.ready, progress: 1));
        } catch (e) {
          _emit(_state.copyWith(status: KnowledgeIndexStatus.failed, error: 'Indexing failed: $e'));
        } finally {
          _indexing = null;
        }
      }();

  @override
  Future<List<RetrievedChunk>> retrieve(String query) async {
    final embedder = _activeEmbedder;
    if (embedder == null || !_state.canRetrieve || query.trim().isEmpty) return const [];
    final v = await embedder.embedQuery(query);
    final hits = await _store.search(
      v,
      topK: AiConstants.retrievalTopK,
      threshold: _threshold,
    );
    return [
      for (final h in hits)
        if (_chunks[h.id] case final c?) RetrievedChunk(c, h.similarity),
    ];
  }

  /// Like [retrieve] but without the threshold, for calibrating it from the
  /// debug screen.
  Future<List<RetrievedChunk>> probe(String query) async {
    final embedder = _activeEmbedder;
    if (embedder == null || !_state.canRetrieve) return const [];
    final hits = await _store.search(await embedder.embedQuery(query), topK: 8, threshold: 0);
    return [
      for (final h in hits)
        if (_chunks[h.id] case final c?) RetrievedChunk(c, h.similarity),
    ];
  }

  @override
  List<KnowledgeChunk> chunksByIds(List<String> ids) =>
      [for (final id in ids) ?_chunks[id]];

  @override
  KnowledgeChunk? chunk(String id) => _chunks[id];

  @override
  List<KnowledgeChunk> chunksOf(String docPath) => _byDoc[docPath] ?? const [];

  /// The embedder went away (deleted / AI off).
  Future<void> detachEmbedder() async {
    _activeEmbedder = null;
    await _store.close();
    _emit(_state.copyWith(status: KnowledgeIndexStatus.noEmbedder));
  }
}
