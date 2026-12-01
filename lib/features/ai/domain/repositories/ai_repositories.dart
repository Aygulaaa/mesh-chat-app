import '../../../../core/utils/result.dart';
import '../entities/ai_model_spec.dart';
import '../entities/ai_settings.dart';
import '../entities/assistant_message.dart';
import '../entities/knowledge.dart';
import '../entities/metric_event.dart';
import '../entities/provider.dart';
import '../model_catalog.dart';
import '../services/ai_services.dart';

abstract interface class AiSettingsRepository {
  AiSettings get current;
  Stream<AiSettings> watch();
  Future<void> update(AiSettings settings);
}

/// Importing, verifying and deleting model files.
abstract interface class ModelRepository {
  Map<String, ModelInstallState> get states;
  Stream<Map<String, ModelInstallState>> watchStates();

  Future<DeviceProfile> deviceProfile();
  Future<LocalAiSupport> localSupport();

  /// Copies the file at [path] into app storage, verifies size + SHA-256
  /// against the catalog and registers it with the engine.
  Future<Result<void>> importModel(AiModelSpec spec, String path);
  void cancelImport(String modelId);
  Future<Result<void>> deleteModel(AiModelSpec spec);
  bool isInstalled(String modelId);
}

/// The offline knowledge base (RAG).
abstract interface class KnowledgeRepository {
  KnowledgeState get current;
  Stream<KnowledgeState> watch();

  /// Parses the bundled files; (re)indexes when an embedder is installed
  /// and the content hash or embedder changed.
  Future<void> initialize();
  Future<void> reindex();

  /// Top-k chunks above the similarity threshold (empty when the index is
  /// not ready or nothing is relevant).
  Future<List<RetrievedChunk>> retrieve(String query);
  List<KnowledgeChunk> chunksByIds(List<String> ids);
  KnowledgeChunk? chunk(String id);
  List<KnowledgeChunk> chunksOf(String docPath);
}

/// How a question is going to be answered (shown to the user first when
/// it leaves the phone).
sealed class AnswerPlan {
  const AnswerPlan();
}

class AnswerLocally extends AnswerPlan {
  const AnswerLocally();
}

class AnswerRemotely extends AnswerPlan {
  const AnswerRemotely(this.provider);
  final ProviderCapability provider;
}

class CannotAnswer extends AnswerPlan {
  const CannotAnswer(this.reason);
  final String reason;
}

/// The AI Assistant conversation (stored on this phone only).
abstract interface class AssistantRepository {
  Stream<List<AssistantMessage>> watchMessages();
  Future<AnswerPlan> plan();

  /// Adds [question] and streams the answer into the conversation.
  /// Completes when the answer is finished, stopped or failed.
  Future<void> ask(String question, AnswerPlan plan);
  Future<void> stop();
  Future<void> clear();
}

/// Nearby phones that share their model.
abstract interface class NearbyAiRepository {
  List<ProviderCapability> get providers;
  Stream<List<ProviderCapability>> watchProviders();
}

abstract interface class MetricsRepository {
  Future<void> record(MetricEvent event);
  Future<List<MetricEvent>> all();
  Future<String> exportCsv();
  Future<void> clear();
}
