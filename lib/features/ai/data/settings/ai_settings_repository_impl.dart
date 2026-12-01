import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/entities/ai_settings.dart';
import '../../domain/repositories/ai_repositories.dart';

class AiSettingsRepositoryImpl implements AiSettingsRepository {
  AiSettingsRepositoryImpl._(this._prefs, this._current);

  static const _enabled = 'ai.enabled';
  static const _model = 'ai.model';
  static const _smartReplies = 'ai.smartReplies';
  static const _useNearby = 'ai.useNearby';
  static const _share = 'ai.share';

  static Future<AiSettingsRepositoryImpl> load(SharedPreferencesAsync prefs) async {
    const d = AiSettings();
    return AiSettingsRepositoryImpl._(
      prefs,
      AiSettings(
        enabled: await prefs.getBool(_enabled) ?? d.enabled,
        languageModelId: await prefs.getString(_model) ?? d.languageModelId,
        smartReplies: await prefs.getBool(_smartReplies) ?? d.smartReplies,
        useNearbyAi: await prefs.getBool(_useNearby) ?? d.useNearbyAi,
        shareMyAi: await prefs.getBool(_share) ?? d.shareMyAi,
      ),
    );
  }

  final SharedPreferencesAsync _prefs;
  AiSettings _current;
  final _changes = StreamController<AiSettings>.broadcast();

  @override
  AiSettings get current => _current;

  @override
  Stream<AiSettings> watch() async* {
    yield _current;
    yield* _changes.stream;
  }

  @override
  Future<void> update(AiSettings s) async {
    _current = s;
    _changes.add(s);
    await _prefs.setBool(_enabled, s.enabled);
    await _prefs.setString(_model, s.languageModelId);
    await _prefs.setBool(_smartReplies, s.smartReplies);
    await _prefs.setBool(_useNearby, s.useNearbyAi);
    await _prefs.setBool(_share, s.shareMyAi);
  }
}
