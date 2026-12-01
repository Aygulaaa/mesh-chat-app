import 'package:equatable/equatable.dart';

/// One turn replayed to the model.
class PromptTurn extends Equatable {
  const PromptTurn({required this.isUser, required this.text});
  final bool isUser;
  final String text;

  @override
  List<Object?> get props => [isUser, text];
}

/// Everything the engine needs for one generation. Engine-agnostic: the
/// data layer maps it onto flutter_edge_ai (or a fake in tests).
class InferencePrompt extends Equatable {
  const InferencePrompt({
    required this.system,
    required this.turns,
    this.maxOutputTokens = 512,
    this.temperature,
  });

  final String system;

  /// History followed by the final user turn.
  final List<PromptTurn> turns;
  final int maxOutputTokens;
  final double? temperature;

  /// Rough size, for budgeting (no tokenizer needed).
  int get approxChars =>
      system.length + turns.fold<int>(0, (n, t) => n + t.text.length);

  @override
  List<Object?> get props => [system, turns, maxOutputTokens, temperature];
}

/// Measured on the phone that ran the model.
class InferenceStats extends Equatable {
  const InferenceStats({
    required this.modelId,
    required this.loadMs,
    required this.queueMs,
    required this.ttftMs,
    required this.generationMs,
    required this.outputTokens,
  });

  final String modelId;

  /// 0 when the model was already loaded.
  final int loadMs;
  final int queueMs;
  final int ttftMs;
  final int generationMs;
  final int outputTokens;

  double get tokensPerSecond =>
      generationMs <= 0 ? 0 : outputTokens * 1000 / generationMs;

  @override
  List<Object?> get props =>
      [modelId, loadMs, queueMs, ttftMs, generationMs, outputTokens];
}

/// Events of one generation job.
sealed class GenerationEvent {
  const GenerationEvent();
}

/// The job left the queue and the model is (being) loaded.
class GenerationStarted extends GenerationEvent {
  const GenerationStarted();
}

class GenerationDelta extends GenerationEvent {
  const GenerationDelta(this.text);
  final String text;
}

class GenerationDone extends GenerationEvent {
  const GenerationDone(this.stats);
  final InferenceStats stats;
}

class GenerationFailed extends GenerationEvent {
  const GenerationFailed(this.reason, {this.cancelled = false});
  final String reason;

  /// Stopped by the user, by a higher-priority job or by a remote cancel.
  final bool cancelled;
}
