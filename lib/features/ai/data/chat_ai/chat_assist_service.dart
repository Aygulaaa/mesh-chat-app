import 'dart:async';

import '../../../../core/constants/ai_constants.dart';
import '../../domain/entities/inference.dart';
import '../../domain/entities/transcript.dart';
import '../../domain/prompts/ai_prompts.dart';
import '../scheduler/inference_scheduler.dart';

class ChatAssistCancelled implements Exception {
  const ChatAssistCancelled();
}

/// "What did I miss?" and smart replies.
///
/// **Local only**: this class talks to the on-device scheduler and nothing
/// else — it has no access to the mesh, so chat messages cannot leave the
/// phone through it (docs/ai/PLAN.md §0).
class ChatAssistService {
  ChatAssistService({
    required InferenceScheduler scheduler,
    double charsPerToken = AiConstants.charsPerToken,
  })  : _scheduler = scheduler,
        _charsPerToken = charsPerToken;

  final InferenceScheduler _scheduler;
  final double _charsPerToken;
  InferenceJob? _summaryJob;
  InferenceJob? _replyJob;

  int _tokens(String s) => (s.length / _charsPerToken).ceil();

  // ------------------------------------------------------------- summaries

  /// Map-reduce summary of [lines]:
  ///  1. pack messages into transcripts of ≤ [AiConstants.summaryChunkTokens];
  ///  2. summarize each (map);
  ///  3. merge the summaries in groups until one is left (reduce).
  /// [onProgress] reports finished steps / total steps.
  Future<String> summarize(
    List<TranscriptLine> lines, {
    void Function(double progress)? onProgress,
  }) async {
    if (lines.isEmpty) return '';
    final chunks = packTranscript(lines, AiConstants.summaryChunkTokens);
    var partials = <String>[];
    final totalSteps = chunks.length + (chunks.length > 1 ? 1 : 0);
    var step = 0;
    for (final c in chunks) {
      partials.add(await _summaryRun(AiPrompts.summarizeChunk(c)));
      onProgress?.call(++step / totalSteps);
    }
    while (partials.length > 1) {
      final groups = _groupTexts(partials, AiConstants.summaryChunkTokens);
      final merged = <String>[];
      for (final g in groups) {
        merged.add(g.length == 1 ? g.single : await _summaryRun(AiPrompts.combineSummaries(g)));
      }
      if (merged.length == partials.length) {
        // Could not shrink (each summary alone fills the budget): stop.
        partials = [merged.join('\n')];
        break;
      }
      partials = merged;
    }
    onProgress?.call(1);
    return partials.single.trim();
  }

  /// Splits lines into transcripts of at most [maxTokens] (a single very
  /// long message is cut).
  List<String> packTranscript(List<TranscriptLine> lines, int maxTokens) {
    final maxChars = (maxTokens * _charsPerToken).floor();
    final out = <String>[];
    final buf = StringBuffer();
    for (final l in lines) {
      var line = l.formatted;
      if (line.length > maxChars) line = '${line.substring(0, maxChars - 1)}…';
      if (buf.length + line.length + 1 > maxChars && buf.isNotEmpty) {
        out.add(buf.toString().trim());
        buf.clear();
      }
      buf.writeln(line);
    }
    if (buf.isNotEmpty) out.add(buf.toString().trim());
    return out;
  }

  List<List<String>> _groupTexts(List<String> texts, int maxTokens) {
    final groups = <List<String>>[];
    var current = <String>[];
    var tokens = 0;
    for (final t in texts) {
      final n = _tokens(t);
      if (current.isNotEmpty && tokens + n > maxTokens) {
        groups.add(current);
        current = [];
        tokens = 0;
      }
      current.add(t);
      tokens += n;
    }
    if (current.isNotEmpty) groups.add(current);
    return groups;
  }

  Future<String> _summaryRun(String userText) async {
    final job = _scheduler.submit(
      InferencePrompt(
        system: AiPrompts.summarySystem,
        turns: [PromptTurn(isUser: true, text: userText)],
        maxOutputTokens: AiConstants.summaryMaxTokens,
        temperature: 0.2,
      ),
    );
    _summaryJob = job;
    try {
      return await _collect(job);
    } finally {
      _summaryJob = null;
    }
  }

  Future<void> cancelSummary() async {
    final j = _summaryJob;
    if (j != null) await _scheduler.cancel(j);
  }

  // --------------------------------------------------------- smart replies

  /// Three short replies to the last message (background priority: any
  /// real request preempts it).
  Future<List<String>> suggestReplies(List<TranscriptLine> lines) async {
    await cancelReplies();
    final recent = lines.length > AiConstants.smartReplyContextMessages
        ? lines.sublist(lines.length - AiConstants.smartReplyContextMessages)
        : lines;
    final job = _scheduler.submit(
      InferencePrompt(
        system: AiPrompts.smartReplySystem,
        turns: [
          PromptTurn(isUser: true, text: AiPrompts.smartReplies(recent.map((l) => l.formatted).join('\n'))),
        ],
        maxOutputTokens: 48,
        temperature: 0.7,
      ),
      priority: JobPriority.background,
    );
    _replyJob = job;
    try {
      return parseReplies(await _collect(job));
    } finally {
      if (identical(_replyJob, job)) _replyJob = null;
    }
  }

  Future<void> cancelReplies() async {
    final j = _replyJob;
    _replyJob = null;
    if (j != null) await _scheduler.cancel(j);
  }

  /// Cleans model output into at most 3 distinct, short replies.
  static List<String> parseReplies(String raw) {
    final seen = <String>{};
    final out = <String>[];
    for (var line in raw.split('\n')) {
      line = line
          .trim()
          .replaceFirst(RegExp(r'^(\d+[.)]|[-*•])\s*'), '')
          .replaceAll(RegExp(r'^["“«]|["”»]$'), '')
          .trim();
      if (line.isEmpty || line.endsWith(':')) continue;
      if (line.length > 60) line = '${line.substring(0, 59).trimRight()}…';
      if (seen.add(line.toLowerCase())) out.add(line);
      if (out.length == 3) break;
    }
    return out;
  }

  static Future<String> _collect(InferenceJob job) async {
    final b = StringBuffer();
    await for (final e in job.events) {
      switch (e) {
        case GenerationDelta(:final text):
          b.write(text);
        case GenerationFailed(:final cancelled, :final reason):
          if (cancelled) throw const ChatAssistCancelled();
          throw Exception(reason);
        case GenerationStarted() || GenerationDone():
          break;
      }
    }
    return b.toString();
  }
}
