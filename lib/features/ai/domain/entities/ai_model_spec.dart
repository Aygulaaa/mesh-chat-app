import 'package:equatable/equatable.dart';

enum AiModelRole { languageModel, embedder }

/// Which prompt format / engine family a language model uses.
enum AiModelFamily { gemma3, gemma4 }

/// One model the app knows how to import and run.
///
/// The app never downloads anything (it has no internet permission): the
/// user downloads [fileName] from [downloadUrl] in a browser and imports it.
/// [sha256] and [sizeBytes] are checked on import, so a wrong or corrupted
/// file is rejected before the engine ever sees it.
class AiModelSpec extends Equatable {
  const AiModelSpec({
    required this.id,
    required this.displayName,
    required this.description,
    required this.role,
    required this.repo,
    required this.revision,
    required this.fileName,
    required this.sha256,
    required this.sizeBytes,
    required this.gated,
    this.family = AiModelFamily.gemma3,
    this.contextTokens = 1024,
    this.minRamMb = 3000,
  });

  final String id;
  final String displayName;
  final String description;
  final AiModelRole role;

  /// Hugging Face repository and pinned revision.
  final String repo;
  final String revision;
  final String fileName;
  final String sha256;
  final int sizeBytes;

  /// The user must sign in and accept the license on Hugging Face first.
  final bool gated;
  final AiModelFamily family;

  /// Context window the app runs the model with.
  final int contextTokens;
  final int minRamMb;

  String get modelPageUrl => 'https://huggingface.co/$repo';

  String get downloadUrl =>
      'https://huggingface.co/$repo/resolve/$revision/$fileName?download=true';

  @override
  List<Object?> get props => [id];
}

/// What is known about one catalog model on this phone.
sealed class ModelInstallState extends Equatable {
  const ModelInstallState();
  @override
  List<Object?> get props => [];
}

class ModelNotInstalled extends ModelInstallState {
  const ModelNotInstalled();
}

/// Copying the picked file into app storage (0.0–1.0).
class ModelImporting extends ModelInstallState {
  const ModelImporting(this.progress);
  final double progress;
  @override
  List<Object?> get props => [progress];
}

/// Checking SHA-256 and registering with the engine.
class ModelVerifying extends ModelInstallState {
  const ModelVerifying();
}

class ModelInstalled extends ModelInstallState {
  const ModelInstalled();
}

class ModelImportFailed extends ModelInstallState {
  const ModelImportFailed(this.message);
  final String message;
  @override
  List<Object?> get props => [message];
}
