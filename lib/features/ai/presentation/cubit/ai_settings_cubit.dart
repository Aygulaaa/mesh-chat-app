import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../data/device/ai_device.dart';
import '../../domain/entities/ai_model_spec.dart';
import '../../domain/entities/ai_settings.dart';
import '../../domain/entities/knowledge.dart';
import '../../domain/entities/provider.dart';
import '../../domain/model_catalog.dart';
import '../../domain/repositories/ai_repositories.dart';
import '../../domain/services/ai_services.dart';

class AiSettingsState extends Equatable {
  const AiSettingsState({
    this.settings = const AiSettings(),
    this.models = const {},
    this.support = LocalAiSupport.supported,
    this.device,
    this.knowledge = const KnowledgeState(),
    this.providers = const [],
    this.message,
  });

  final AiSettings settings;
  final Map<String, ModelInstallState> models;
  final LocalAiSupport support;
  final DeviceProfile? device;
  final KnowledgeState knowledge;
  final List<ProviderCapability> providers;

  /// One-off message for a snackbar.
  final String? message;

  bool get enabled => settings.enabled;
  bool get canRunLocally => support == LocalAiSupport.supported;

  AiModelSpec get selectedModel =>
      ModelCatalog.byId(settings.languageModelId) ?? ModelCatalog.gemma3;

  bool installed(String id) => models[id] is ModelInstalled;

  /// This phone can answer by itself right now.
  bool get hasLocalModel => enabled && canRunLocally && installed(selectedModel.id);

  /// Some way to answer exists (local model or nearby AI switched on).
  bool get assistantAvailable => enabled && (hasLocalModel || settings.useNearbyAi);

  AiModelSpec? get suggested => device == null ? null : suggestedModel(device!);

  AiSettingsState copyWith({
    AiSettings? settings,
    Map<String, ModelInstallState>? models,
    LocalAiSupport? support,
    DeviceProfile? device,
    KnowledgeState? knowledge,
    List<ProviderCapability>? providers,
    String? message,
    bool clearMessage = false,
  }) =>
      AiSettingsState(
        settings: settings ?? this.settings,
        models: models ?? this.models,
        support: support ?? this.support,
        device: device ?? this.device,
        knowledge: knowledge ?? this.knowledge,
        providers: providers ?? this.providers,
        message: clearMessage ? null : (message ?? this.message),
      );

  @override
  List<Object?> get props => [settings, models, support, device, knowledge, providers, message];
}

/// App-wide: the AI master switch, models and sharing options.
class AiSettingsCubit extends Cubit<AiSettingsState> {
  AiSettingsCubit({
    required AiSettingsRepository settings,
    required ModelRepository models,
    required KnowledgeRepository knowledge,
    required NearbyAiRepository nearby,
    required ModelFilePicker picker,
  })  : _settings = settings,
        _models = models,
        _picker = picker,
        super(AiSettingsState(settings: settings.current, models: models.states)) {
    _subs
      ..add(settings.watch().listen((s) => emit(state.copyWith(settings: s))))
      ..add(models.watchStates().listen((m) => emit(state.copyWith(models: m))))
      ..add(knowledge.watch().listen((k) => emit(state.copyWith(knowledge: k))))
      ..add(nearby.watchProviders().listen((p) => emit(state.copyWith(providers: p))));
    unawaited(_probe());
  }

  final AiSettingsRepository _settings;
  final ModelRepository _models;
  final ModelFilePicker _picker;
  final List<StreamSubscription<dynamic>> _subs = [];

  Future<void> _probe() async {
    final device = await _models.deviceProfile();
    if (isClosed) return;
    emit(state.copyWith(device: device, support: localAiSupport(device)));
  }

  void clearMessage() => emit(state.copyWith(clearMessage: true));

  Future<void> _update(AiSettings s) => _settings.update(s);

  Future<void> setEnabled(bool v) async {
    var s = state.settings.copyWith(enabled: v);
    // First time on a phone that can't run models: point at nearby AI.
    if (v && !state.canRunLocally && !s.useNearbyAi) s = s.copyWith(useNearbyAi: true);
    // First time on a weak phone: preselect the small model.
    final suggested = state.suggested;
    if (v && suggested != null && !state.installed(s.languageModelId) &&
        state.models.values.whereType<ModelInstalled>().isEmpty) {
      s = s.copyWith(languageModelId: suggested.id);
    }
    await _update(s);
  }

  Future<void> selectModel(AiModelSpec m) => _update(state.settings.copyWith(languageModelId: m.id));
  Future<void> setSmartReplies(bool v) => _update(state.settings.copyWith(smartReplies: v));
  Future<void> setUseNearby(bool v) => _update(state.settings.copyWith(useNearbyAi: v));
  Future<void> setShare(bool v) => _update(state.settings.copyWith(shareMyAi: v));

  /// Pick the downloaded file and import it (verified against the catalog).
  Future<void> importModel(AiModelSpec spec) async {
    final String? path;
    try {
      path = await _picker.pick();
    } catch (e) {
      emit(state.copyWith(message: 'Could not open the file picker: $e'));
      return;
    }
    if (path == null) return;
    final r = await _models.importModel(spec, path);
    await _picker.cleanup();
    final failure = r.failureOrNull;
    if (failure != null) {
      if (failure.message != 'Import cancelled') emit(state.copyWith(message: failure.message));
      return;
    }
    if (spec.role == AiModelRole.languageModel) await selectModel(spec);
    emit(state.copyWith(message: '${spec.displayName} is ready ✓'));
  }

  void cancelImport(AiModelSpec spec) => _models.cancelImport(spec.id);

  Future<void> deleteModel(AiModelSpec spec) async {
    final r = await _models.deleteModel(spec);
    emit(state.copyWith(
      message: r.failureOrNull?.message ?? '${spec.displayName} deleted',
    ));
  }

  @override
  Future<void> close() async {
    for (final s in _subs) {
      await s.cancel();
    }
    return super.close();
  }
}
