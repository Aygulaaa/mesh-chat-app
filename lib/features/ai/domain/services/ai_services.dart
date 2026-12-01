import 'package:equatable/equatable.dart';

import '../entities/ai_model_spec.dart';
import '../entities/inference.dart';

/// Runs a language model. Implemented over flutter_edge_ai in
/// `data/engine/`, and by a fake in tests (no real model in tests).
abstract interface class InferenceEngine {
  /// Catalog id of the loaded model, or `null`.
  String? get loadedModelId;

  /// Loads [spec] if it isn't loaded yet. Returns how long loading took
  /// ([Duration.zero] when it was already loaded).
  Future<Duration> ensureLoaded(AiModelSpec spec);

  /// Streams text deltas. Ends normally when generation is complete, or
  /// early after [stop].
  Stream<String> generate(InferencePrompt prompt);

  /// Stops the running generation (no-op when idle).
  Future<void> stop();

  /// Frees the model's memory.
  Future<void> unload();
}

/// Text embeddings for retrieval (EmbeddingGemma).
abstract interface class Embedder {
  String get modelId;
  int get dimension;

  Future<List<double>> embedQuery(String text);
  Future<List<double>> embedDocument(String text);
  Future<void> close();
}

class VectorHit extends Equatable {
  const VectorHit(this.id, this.similarity);
  final String id;
  final double similarity;

  @override
  List<Object?> get props => [id, similarity];
}

/// Nearest-neighbour index over chunk embeddings.
abstract interface class VectorStore {
  /// Opens (or creates) the index for embeddings of [profileId]
  /// (embedder id) with [dimension] floats per vector.
  Future<void> open({required String profileId, required int dimension});
  Future<void> clear();
  Future<void> add({
    required String id,
    required List<double> vector,
    required String content,
  });
  Future<List<VectorHit>> search(
    List<double> vector, {
    required int topK,
    required double threshold,
  });
  Future<int> count();
  Future<void> close();
}

class DeviceProfile extends Equatable {
  const DeviceProfile({
    required this.ramMb,
    required this.freeDiskBytes,
    required this.androidSdk,
    required this.isArm64,
    required this.isIos,
  });

  final int ramMb;
  final int freeDiskBytes;

  /// `null` on iOS.
  final int? androidSdk;
  final bool isArm64;
  final bool isIos;

  @override
  List<Object?> get props => [ramMb, freeDiskBytes, androidSdk, isArm64, isIos];
}

class BatteryInfo extends Equatable {
  const BatteryInfo({required this.percent, required this.charging});

  /// 0–100 or `null` when unknown.
  final int? percent;
  final bool charging;

  @override
  List<Object?> get props => [percent, charging];
}

abstract interface class DeviceProbe {
  Future<DeviceProfile> profile();
  Future<BatteryInfo> battery();
}
