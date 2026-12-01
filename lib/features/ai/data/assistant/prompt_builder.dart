import 'dart:convert';

import '../../../../core/constants/ai_constants.dart';
import '../../domain/entities/inference.dart';
import '../../domain/entities/knowledge.dart';
import '../../domain/prompts/ai_prompts.dart';

/// A prompt plus the knowledge-base chunks that made it in.
class BuiltPrompt {
  const BuiltPrompt(this.prompt, this.usedChunks);
  final InferencePrompt prompt;
  final List<KnowledgeChunk> usedChunks;
}

/// Fits question, knowledge chunks and (local only) history into the
/// model's context window. Pure: no I/O.
///
/// Budget (tokens, estimated from characters):
/// ```
/// context = system + chunks + history + question + maxAnswerTokens
/// ```
/// Chunks are added in relevance order until the budget is used; history
/// fills what is left, newest turns first.
class PromptBuilder {
  const PromptBuilder({this.charsPerToken = AiConstants.charsPerToken});

  final double charsPerToken;

  int _tokens(String s) => (s.length / charsPerToken).ceil();

  /// A question asked on this phone.
  BuiltPrompt local({
    required String question,
    required List<KnowledgeChunk> chunks,
    required List<PromptTurn> history,
    required int contextTokens,
    int maxAnswerTokens = AiConstants.maxAnswerTokens,
  }) =>
      _build(
        question: question,
        chunks: chunks,
        history: history,
        contextTokens: contextTokens,
        maxAnswerTokens: maxAnswerTokens,
      );

  /// A question from a nearby phone. No history parameter exists on
  /// purpose: remote prompts can only contain what the requester sent.
  BuiltPrompt remote({
    required String question,
    required List<KnowledgeChunk> chunks,
    required int contextTokens,
    required int maxAnswerTokens,
    String continuation = '',
  }) =>
      _build(
        question: question,
        chunks: chunks,
        history: const [],
        contextTokens: contextTokens,
        maxAnswerTokens: maxAnswerTokens,
        continuation: continuation,
      );

  BuiltPrompt _build({
    required String question,
    required List<KnowledgeChunk> chunks,
    required List<PromptTurn> history,
    required int contextTokens,
    required int maxAnswerTokens,
    String continuation = '',
  }) {
    const system = AiPrompts.assistantSystem;
    final answerTokens = maxAnswerTokens.clamp(64, contextTokens ~/ 2);
    var budget = contextTokens -
        answerTokens -
        _tokens(system) -
        _tokens(question) -
        _tokens(continuation) -
        64; // template words, turn markers

    final used = <KnowledgeChunk>[];
    for (final c in chunks) {
      final cost = _tokens(c.text) + _tokens(c.label) + 4;
      if (cost > budget) continue;
      used.add(c);
      budget -= cost;
    }

    final kept = <PromptTurn>[];
    for (final t in history.reversed.take(AiConstants.maxHistoryTurns)) {
      final cost = _tokens(t.text) + 4;
      if (cost > budget) break;
      kept.insert(0, t);
      budget -= cost;
    }

    var text = used.isEmpty
        ? AiPrompts.withoutKnowledge(question)
        : AiPrompts.withKnowledge(
            question,
            [for (final c in used) (label: c.label, text: c.text)],
          );
    text = text.trimRight();
    if (continuation.isNotEmpty) {
      text = '$text\n\n${AiPrompts.continueAnswer(continuation)}';
    }

    return BuiltPrompt(
      InferencePrompt(
        system: system,
        turns: [...kept, PromptTurn(isUser: true, text: text)],
        maxOutputTokens: answerTokens,
      ),
      used,
    );
  }

  /// Truncates [text] to at most [maxBytes] UTF-8 bytes (at a character).
  static String truncateUtf8(String text, int maxBytes) {
    if (utf8.encode(text).length <= maxBytes) return text;
    var end = text.length;
    while (end > 0 && utf8.encode(text.substring(0, end)).length > maxBytes) {
      end = (end * 0.9).floor();
    }
    return text.substring(0, end);
  }
}
