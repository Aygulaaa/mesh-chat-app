import '../../../core/constants/ai_constants.dart';
import 'entities/ai_model_spec.dart';
import 'services/ai_services.dart';

/// Models the app can import. File names, sizes, SHA-256 and pinned
/// revisions come from the `flutter_edge_ai_litertlm` 1.22.1 model catalog
/// (`litert_catalog.g.dart`), so an imported file is verified byte for byte.
abstract final class ModelCatalog {
  static const gemma3 = AiModelSpec(
    id: 'gemma-3-1b-it',
    displayName: 'Gemma 3 1B',
    description: 'Default. Small, multilingual, runs on most phones with 4 GB+ RAM.',
    role: AiModelRole.languageModel,
    repo: 'litert-community/Gemma3-1B-IT',
    revision: 'd448835d84411a08f577e25f3afebe528402d73b',
    fileName: 'Gemma3-1B-IT_multi-prefill-seq_q4_ekv4096.litertlm',
    sha256: '1325ae366d31950f137c9c357b9fa89448b176d76998180c08ceaca78bba98be',
    sizeBytes: 584417280,
    gated: true,
    contextTokens: 4096,
    minRamMb: 3000,
  );

  static const gemma3Small = AiModelSpec(
    id: 'gemma-3-270m-it',
    displayName: 'Gemma 3 270M',
    description: 'For weak phones. Fast, but answers are simpler.',
    role: AiModelRole.languageModel,
    repo: 'litert-community/gemma-3-270m-it',
    revision: '9d2093270fb5aa49a986b49b5779d763dde7b630',
    fileName: 'gemma3-270m-it-q8.litertlm',
    sha256: '757e9119fa5bd667a2774fb470ac4afcd3190a21c677f8e69a5d6bc908abdd63',
    sizeBytes: 304005120,
    gated: true,
    contextTokens: 1024,
    minRamMb: 2500,
  );

  static const gemma4E2b = AiModelSpec(
    id: 'gemma-4-e2b-it',
    displayName: 'Gemma 4 E2B',
    description: 'For strong phones (8 GB+ RAM). Best answers, 2.6 GB.',
    role: AiModelRole.languageModel,
    repo: 'litert-community/gemma-4-E2B-it-litert-lm',
    revision: 'b3ca0d2f076785a8f4b2219ddbd2bdb99954eae1',
    fileName: 'gemma-4-E2B-it.litertlm',
    sha256: '181938105e0eefd105961417e8da75903eacda102c4fce9ce90f50b97139a63c',
    sizeBytes: 2588147712,
    gated: false,
    family: AiModelFamily.gemma4,
    contextTokens: 4096,
    minRamMb: 7000,
  );

  static const gemma3nE2b = AiModelSpec(
    id: 'gemma-3n-e2b-it',
    displayName: 'Gemma 3n E2B',
    description: 'For strong phones (8 GB+ RAM). 3.7 GB.',
    role: AiModelRole.languageModel,
    repo: 'google/gemma-3n-E2B-it-litert-lm',
    revision: 'c03b6f60b8da6c5400b6838a2cf26420f80c0a01',
    fileName: 'gemma-3n-E2B-it-int4.litertlm',
    sha256: '2ed7bc3a0026c93d5b8a4544b352d9d00cd66ff0bac3ef6a20ac3d2cba4010d6',
    sizeBytes: 3655827456,
    gated: true,
    contextTokens: 4096,
    minRamMb: 7000,
  );

  /// EmbeddingGemma 2 (text, 270M): 768-dimensional, multilingual, public.
  static const embeddingGemma = AiModelSpec(
    id: 'embeddinggemma-2-text-270m',
    displayName: 'EmbeddingGemma 2',
    description: 'Search model for the offline knowledge base.',
    role: AiModelRole.embedder,
    repo: 'litert-community/embeddinggemma-2-text-270m-litert-lm',
    revision: '9be6e8b90982095dc05c2bd162e4b954ee4dbac7',
    fileName: 'embeddinggemma-2-text-270m.litertlm',
    sha256: '2d079ee2f6f066b1f368e8d7c819f55214eaef1d0513b312321901f30ab286fb',
    sizeBytes: 164626432,
    gated: false,
    contextTokens: 1024,
    minRamMb: 2500,
  );

  static const languageModels = [gemma3, gemma3Small, gemma4E2b, gemma3nE2b];
  static const all = [...languageModels, embeddingGemma];

  static AiModelSpec? byId(String id) {
    for (final m in all) {
      if (m.id == id) return m;
    }
    return null;
  }
}

enum LocalAiSupport { supported, androidTooOld, not64BitArm, tooLittleRam }

/// Can this phone run a model itself? Pure function, unit tested.
LocalAiSupport localAiSupport(DeviceProfile p) {
  if (!p.isIos) {
    if ((p.androidSdk ?? 0) < AiConstants.minAndroidSdkForLocalAi) {
      return LocalAiSupport.androidTooOld;
    }
    if (!p.isArm64) return LocalAiSupport.not64BitArm;
  }
  if (p.ramMb > 0 && p.ramMb < AiConstants.minRamMbForLocalAi) {
    return LocalAiSupport.tooLittleRam;
  }
  return LocalAiSupport.supported;
}

/// The model to suggest for this phone (`null` = suggest nearby AI).
AiModelSpec? suggestedModel(DeviceProfile p) {
  if (localAiSupport(p) != LocalAiSupport.supported) return null;
  if (p.ramMb > 0 && p.ramMb < AiConstants.smallModelRamMb) {
    return ModelCatalog.gemma3Small;
  }
  return ModelCatalog.gemma3;
}

String describeSupport(LocalAiSupport s) => switch (s) {
      LocalAiSupport.supported => 'This phone can run the AI model.',
      LocalAiSupport.androidTooOld =>
        'On-device AI needs Android 11 or newer. You can still use AI from a nearby phone.',
      LocalAiSupport.not64BitArm =>
        'On-device AI needs a 64-bit ARM processor. You can still use AI from a nearby phone.',
      LocalAiSupport.tooLittleRam =>
        'This phone has too little memory for an AI model. Use AI from a nearby phone instead.',
    };
