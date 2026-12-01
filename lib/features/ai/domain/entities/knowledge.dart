import 'package:equatable/equatable.dart';

/// One Markdown file from `assets/knowledge/`.
class KnowledgeDoc extends Equatable {
  const KnowledgeDoc({
    required this.path,
    required this.title,
    required this.language,
    required this.category,
    required this.lastReviewed,
    required this.sources,
    required this.chunkCount,
  });

  final String path;
  final String title;
  final String language;
  final String category;
  final String lastReviewed;
  final List<String> sources;
  final int chunkCount;

  @override
  List<Object?> get props => [path, title, chunkCount];
}

/// A retrievable piece of a document: one heading section (or part of one).
///
/// [id] is `sha256(path | headingPath | text)[0..8]` in hex. It is stable
/// across phones that bundle the same files, which lets a question travel
/// over the mesh with chunk *ids* instead of chunk text.
class KnowledgeChunk extends Equatable {
  const KnowledgeChunk({
    required this.id,
    required this.docPath,
    required this.title,
    required this.headingPath,
    required this.text,
    required this.language,
  });

  final String id;
  final String docPath;
  final String title;

  /// e.g. `["First aid basics", "Burns"]`.
  final List<String> headingPath;
  final String text;
  final String language;

  /// The most specific heading, shown as "Title › Section".
  String get section => headingPath.isEmpty ? '' : headingPath.last;

  String get label => section.isEmpty || section == title ? title : '$title › $section';

  @override
  List<Object?> get props => [id];
}

class RetrievedChunk extends Equatable {
  const RetrievedChunk(this.chunk, this.similarity);
  final KnowledgeChunk chunk;
  final double similarity;

  @override
  List<Object?> get props => [chunk, similarity];
}

/// State of the on-device index.
enum KnowledgeIndexStatus {
  /// No embedding model imported: retrieval is off.
  noEmbedder,
  indexing,
  ready,
  failed,
}

class KnowledgeState extends Equatable {
  const KnowledgeState({
    this.docs = const [],
    this.status = KnowledgeIndexStatus.noEmbedder,
    this.progress = 0,
    this.error,
    this.contentHash = '',
  });

  final List<KnowledgeDoc> docs;
  final KnowledgeIndexStatus status;
  final double progress;
  final String? error;

  /// Hash of the bundled files + chunker version (hex, 16 chars).
  final String contentHash;

  bool get canRetrieve => status == KnowledgeIndexStatus.ready;

  KnowledgeState copyWith({
    List<KnowledgeDoc>? docs,
    KnowledgeIndexStatus? status,
    double? progress,
    String? error,
    bool clearError = false,
    String? contentHash,
  }) =>
      KnowledgeState(
        docs: docs ?? this.docs,
        status: status ?? this.status,
        progress: progress ?? this.progress,
        error: clearError ? null : (error ?? this.error),
        contentHash: contentHash ?? this.contentHash,
      );

  @override
  List<Object?> get props => [docs, status, progress, error, contentHash];
}
