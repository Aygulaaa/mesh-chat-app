import 'dart:async';

import 'eval_set.dart';

/// One question with a way to score the model's answer automatically.
class EvalCase {
  const EvalCase.facts({
    required this.id,
    required this.category,
    required this.question,
    required List<List<String>> facts,
    this.language = 'en',
  }) : facts = facts,
       choices = const [],
       answer = null;

  const EvalCase.choice({
    required this.id,
    required this.category,
    required this.question,
    required List<String> choices,
    required String answer,
    this.language = 'en',
  }) : choices = choices,
       answer = answer,
       facts = const [];

  final String id;

  /// `knowledge` (answerable from the bundled guide) or a school subject.
  final String category;
  final String question;
  final String language;

  /// Free-text cases: every group must match; a group is a list of
  /// alternative regular expressions (case-insensitive).
  final List<List<String>> facts;

  /// Multiple-choice cases: four options and the correct letter.
  final List<String> choices;
  final String? answer;

  bool get isChoice => choices.isNotEmpty;

  /// Free-text cases are answered with the knowledge base; exam questions
  /// without it, to measure the model alone.
  bool get usesKnowledge => category == 'knowledge';

  /// What the model is asked.
  String get prompt {
    if (!isChoice) return question;
    const letters = ['A', 'B', 'C', 'D'];
    final lines = [for (var i = 0; i < choices.length; i++) '${letters[i]}) ${choices[i]}'];
    final instruction = language == 'ru'
        ? 'Ответьте только буквой правильного варианта (A, B, C или D).'
        : 'Answer with the letter of the correct option only (A, B, C or D).';
    return '$question\n${lines.join('\n')}\n$instruction';
  }
}

class EvalResult {
  const EvalResult(this.c, this.answer, this.score, this.ms, {this.error});

  final EvalCase c;
  final String answer;

  /// 0..1. Multiple choice is 0 or 1; free text is the share of facts found
  /// (a case counts as correct only at 1).
  final double score;
  final int ms;
  final String? error;

  bool get correct => score >= 1;
}

/// Scoring rules, kept pure so they can be unit-tested.
abstract final class EvalScorer {
  static const _letters = ['A', 'B', 'C', 'D'];

  /// Cyrillic look-alikes a Russian answer may use for the Latin letters.
  static const _cyrillic = {'А': 'A', 'В': 'B', 'С': 'C', 'Д': 'D'};

  static double score(EvalCase c, String answer) {
    if (c.isChoice) return pickedLetter(c, answer) == c.answer ? 1 : 0;
    if (c.facts.isEmpty) return 0;
    var found = 0;
    for (final group in c.facts) {
      if (group.any((p) => RegExp(p, caseSensitive: false, unicode: true).hasMatch(answer))) found++;
    }
    return found / c.facts.length;
  }

  /// The option the model chose, or `null` if it is unclear.
  ///
  /// Looks for, in order: a letter at the very start ("B", "(B)", "B) 56"),
  /// "answer is B" / "answer: B" / "ответ: B", then the text of exactly one
  /// option. A lone "A" inside a sentence is ignored: it is usually the
  /// English article.
  static String? pickedLetter(EvalCase c, String raw) {
    var s = raw.trim();
    _cyrillic.forEach((k, v) => s = s.replaceAll(RegExp('(?<![\\p{L}])$k(?![\\p{L}])', unicode: true), v));

    final lead = RegExp(r'^[\s*"(\[]*([ABCD])\s*(?:$|[).:*"\]\n])', unicode: true).firstMatch(s);
    if (lead != null) return lead.group(1);

    final said = RegExp(
      r'(?:answer|option|choice|ответ|вариант)\s*(?:is|:|—|-|–)?\s*\(?([ABCD])(?![\p{L}])',
      caseSensitive: false,
      unicode: true,
    ).firstMatch(s);
    if (said != null) return said.group(1)!.toUpperCase();

    final paren = RegExp(r'(?<![\p{L}])([ABCD])\)', unicode: true).firstMatch(s);
    if (paren != null) return paren.group(1);

    final lower = s.toLowerCase();
    final hits = [
      for (var i = 0; i < c.choices.length; i++)
        if (lower.contains(c.choices[i].toLowerCase())) _letters[i],
    ];
    return hits.length == 1 ? hits.single : null;
  }
}

class EvalProgress {
  const EvalProgress(this.done, this.total, this.results);
  final int done;
  final int total;
  final List<EvalResult> results;
}

/// Asks every question once and scores the answers.
///
/// [answer] generates the model's reply. The app wires it to the on-device
/// model ([BenchmarkRunner.answerLocally]); tests pass a fake.
class AccuracyEval {
  AccuracyEval({required this.answer});

  final Future<String> Function(String prompt, {required bool useKnowledge}) answer;
  bool _stop = false;

  void stop() => _stop = true;

  Stream<EvalProgress> run([List<EvalCase> cases = evalSet]) async* {
    _stop = false;
    final results = <EvalResult>[];
    for (final c in cases) {
      if (_stop) break;
      final sw = Stopwatch()..start();
      try {
        final a = await answer(c.prompt, useKnowledge: c.usesKnowledge);
        results.add(EvalResult(c, a, EvalScorer.score(c, a), sw.elapsedMilliseconds));
      } catch (e) {
        results.add(EvalResult(c, '', 0, sw.elapsedMilliseconds, error: '$e'));
      }
      yield EvalProgress(results.length, cases.length, List.unmodifiable(results));
    }
  }
}

/// Accuracy per category and language, as a Markdown table for the README.
String evalMarkdown(List<EvalResult> results, {String? model}) {
  if (results.isEmpty) return 'No results.';
  String row(String name, Iterable<EvalResult> rs) {
    final list = rs.toList();
    final ok = list.where((r) => r.correct).length;
    final pct = (100 * ok / list.length).toStringAsFixed(0);
    final ms = list.fold<int>(0, (s, r) => s + r.ms) ~/ list.length;
    return '| $name | $ok / ${list.length} | $pct % | ${(ms / 1000).toStringAsFixed(1)} s |';
  }

  final byCategory = <String, List<EvalResult>>{};
  final byLanguage = <String, List<EvalResult>>{};
  for (final r in results) {
    byCategory.putIfAbsent(r.c.category, () => []).add(r);
    byLanguage.putIfAbsent(r.c.language, () => []).add(r);
  }
  final exam = results.where((r) => !r.c.usesKnowledge);
  return [
    if (model != null) 'Model: `$model`',
    '',
    '| Set | Correct | Accuracy | Avg time |',
    '|---|---|---|---|',
    row('**All**', results),
    if (exam.isNotEmpty) row('Exam questions (no knowledge base)', exam),
    for (final e in byCategory.entries) row(e.key, e.value),
    for (final e in byLanguage.entries) row('language: ${e.key}', e.value),
  ].join('\n');
}

/// One row per question, for checking what the model actually said.
String evalCsv(List<EvalResult> results) {
  String q(String s) => '"${s.replaceAll('"', '""').replaceAll('\n', ' ')}"';
  return [
    'id,category,language,score,ms,question,answer,error',
    for (final r in results)
      [
        r.c.id,
        r.c.category,
        r.c.language,
        r.score.toStringAsFixed(2),
        r.ms,
        q(r.c.question),
        q(r.answer),
        q(r.error ?? ''),
      ].join(','),
  ].join('\n');
}
