import 'package:equatable/equatable.dart';

/// User choices for the AI features. Everything is **off** by default:
/// with [enabled] false the app behaves exactly like before AI existed.
class AiSettings extends Equatable {
  const AiSettings({
    this.enabled = false,
    this.languageModelId = defaultLanguageModelId,
    this.smartReplies = true,
    this.useNearbyAi = false,
    this.shareMyAi = false,
  });

  static const String defaultLanguageModelId = 'gemma-3-1b-it';

  /// Master switch.
  final bool enabled;

  /// Which catalog model answers on this phone.
  final String languageModelId;

  /// Suggested replies above the chat input.
  final bool smartReplies;

  /// Requester opt-in: send assistant questions to a nearby phone that
  /// shares its model (after a confirmation naming that phone).
  final bool useNearbyAi;

  /// Provider opt-in: answer questions from nearby phones with this phone's
  /// model. Can be switched off at any time.
  final bool shareMyAi;

  AiSettings copyWith({
    bool? enabled,
    String? languageModelId,
    bool? smartReplies,
    bool? useNearbyAi,
    bool? shareMyAi,
  }) =>
      AiSettings(
        enabled: enabled ?? this.enabled,
        languageModelId: languageModelId ?? this.languageModelId,
        smartReplies: smartReplies ?? this.smartReplies,
        useNearbyAi: useNearbyAi ?? this.useNearbyAi,
        shareMyAi: shareMyAi ?? this.shareMyAi,
      );

  @override
  List<Object?> get props =>
      [enabled, languageModelId, smartReplies, useNearbyAi, shareMyAi];
}
