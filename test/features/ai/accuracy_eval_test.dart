import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mesh_chat_app/features/ai/data/metrics/accuracy_eval.dart';
import 'package:mesh_chat_app/features/ai/data/metrics/eval_set.dart';

const _q = EvalCase.choice(
  id: 't',
  category: 'math',
  question: 'What is 7 × 8?',
  choices: ['54', '56', '58', '64'],
  answer: 'B',
);

void main() {
  group('multiple choice', () {
    for (final (answer, want) in [
      ('B', 'B'),
      ('B) 56', 'B'),
      ('(B)', 'B'),
      ('**B**', 'B'),
      ('The answer is B.', 'B'),
      ('Answer: b', 'B'),
      ('Ответ: В', 'B'), // Cyrillic В
      ('В', 'B'),
      ('7 × 8 = 56', 'B'), // option text, no letter
      ('A good question! I think it is C) 58', 'C'), // leading article ignored
      ('I am not sure.', null),
      ('54 or 56', null), // two options named: unclear
    ]) {
      test('"$answer" → $want', () => expect(EvalScorer.pickedLetter(_q, answer), want));
    }

    test('prompt lists the options and asks for a letter', () {
      expect(_q.prompt, contains('B) 56'));
      expect(_q.prompt, contains('letter'));
    });
  });

  test('free text scores the share of required facts', () {
    const c = EvalCase.facts(
      id: 'f',
      category: 'knowledge',
      question: 'q',
      facts: [
        ['back blow'],
        ['abdominal thrust', 'heimlich'],
      ],
    );
    expect(EvalScorer.score(c, 'Give 5 back blows, then the Heimlich manoeuvre.'), 1);
    expect(EvalScorer.score(c, 'Give back blows.'), 0.5);
    expect(EvalScorer.score(c, 'Call a doctor.'), 0);
  });

  group('the question set', () {
    test('ids are unique, choices well formed, patterns compile', () {
      expect(evalSet.map((c) => c.id).toSet(), hasLength(evalSet.length));
      for (final c in evalSet) {
        if (c.isChoice) {
          expect(c.choices, hasLength(4), reason: c.id);
          expect(['A', 'B', 'C', 'D'], contains(c.answer), reason: c.id);
          expect(c.usesKnowledge, isFalse, reason: c.id);
        } else {
          expect(c.facts, isNotEmpty, reason: c.id);
          for (final p in c.facts.expand((g) => g)) {
            expect(() => RegExp(p, unicode: true), returnsNormally, reason: '${c.id}: $p');
          }
        }
      }
    });

    test('the guide itself passes every English knowledge question', () {
      // Proves the expected facts come from assets/knowledge/: a model
      // that repeats the right section scores 1.
      final guide = Directory('assets/knowledge')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.md') && !f.path.endsWith('README.md'))
          .map((f) => f.readAsStringSync())
          .join('\n');
      for (final c in evalSet.where((c) => c.usesKnowledge && c.language == 'en')) {
        expect(EvalScorer.score(c, guide), 1, reason: c.id);
      }
    });
  });

  test('runner asks each question once, with the guide only for knowledge', () async {
    final asked = <(String, bool)>[];
    final eval = AccuracyEval(
      answer: (p, {required useKnowledge}) async {
        asked.add((p, useKnowledge));
        if (p.contains('7 × 8')) return 'B';
        if (p.contains('boom')) throw StateError('model crashed');
        return 'no idea';
      },
    );
    const cases = [
      _q,
      EvalCase.facts(
        id: 'k',
        category: 'knowledge',
        question: 'burn?',
        facts: [
          [r'\b20\b'],
        ],
      ),
      EvalCase.choice(id: 'x', category: 'logic', question: 'boom', choices: ['1', '2', '3', '4'], answer: 'A'),
    ];
    final last = await eval.run(cases).last;
    expect(asked.map((a) => a.$2), [false, true, false]);
    expect(last.results.map((r) => r.correct), [true, false, false]);
    expect(last.results.last.error, contains('model crashed'));

    final table = evalMarkdown(last.results, model: 'gemma');
    expect(table, contains('| **All** | 1 / 3 | 33 % |'));
    expect(table, contains('| knowledge | 0 / 1 |'));
    expect(evalCsv(last.results).split('\n'), hasLength(4));
  });
}
