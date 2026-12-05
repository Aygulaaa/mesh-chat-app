import 'package:flutter_test/flutter_test.dart';
import 'package:mesh_chat_app/features/ai/data/scheduler/inference_scheduler.dart';
import 'package:mesh_chat_app/features/ai/domain/entities/inference.dart';

import 'helpers/ai_fakes.dart';

const _prompt = InferencePrompt(
  system: 's',
  turns: [PromptTurn(isUser: true, text: 'q')],
);

void main() {
  late FakeInferenceEngine engine;
  late InferenceScheduler scheduler;

  setUp(() {
    engine = FakeInferenceEngine(tokens: ['a', 'b', 'c'], tokenDelay: const Duration(milliseconds: 10));
    scheduler = InferenceScheduler(engine: engine, activeModel: testModel);
  });

  tearDown(() => scheduler.dispose());

  test('streams deltas and reports stats', () async {
    final events = await scheduler.submit(_prompt).events.toList();
    expect(events.first, isA<GenerationStarted>());
    expect(events.whereType<GenerationDelta>().map((d) => d.text).join(), 'abc');
    final stats = (events.last as GenerationDone).stats;
    expect(stats.outputTokens, 3);
    expect(stats.modelId, testModel().id);
    expect(stats.ttftMs, greaterThanOrEqualTo(0));
  });

  test('runs one job at a time, by priority', () async {
    final order = <String>[];
    final bg = scheduler.submit(_prompt, priority: JobPriority.background);
    final mesh = scheduler.submit(_prompt, priority: JobPriority.mesh);
    final ui = scheduler.submit(_prompt);
    await Future.wait([
      bg.events.last.then((_) => order.add('background')),
      mesh.events.last.then((_) => order.add('mesh')),
      ui.events.last.then((_) => order.add('interactive')),
    ]);
    expect(order, ['interactive', 'mesh', 'background']);
  });

  test('an interactive job preempts a running background job', () async {
    engine.tokens = List.filled(50, 't');
    final bg = scheduler.submit(_prompt, priority: JobPriority.background);
    final bgEvents = bg.events.toList();
    await Future<void>.delayed(const Duration(milliseconds: 40));
    final ui = scheduler.submit(_prompt);
    final last = (await bgEvents).last;
    expect(last, isA<GenerationFailed>());
    expect((last as GenerationFailed).cancelled, isTrue);
    expect(await ui.events.last, isA<GenerationDone>());
  });

  test('cancel a queued job and a running job', () async {
    engine.tokens = List.filled(50, 't');
    final running = scheduler.submit(_prompt);
    final queued = scheduler.submit(_prompt);
    await Future<void>.delayed(Duration.zero); // first job starts
    expect(scheduler.positionOf(running), 0);
    expect(scheduler.positionOf(queued), 1);
    final queuedEvents = queued.events.toList();
    await scheduler.cancel(queued);
    expect((await queuedEvents).single, isA<GenerationFailed>());
    final runningEvents = running.events.toList();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    await scheduler.cancel(running);
    expect((await runningEvents).last, isA<GenerationFailed>());
    expect(engine.stops, 1);
    expect(scheduler.isBusy, isFalse);
  });

  test('fails cleanly without a model', () async {
    final s = InferenceScheduler(engine: engine, activeModel: () => null);
    final last = await s.submit(_prompt).events.last;
    expect(last, isA<GenerationFailed>());
    await s.dispose();
  });
}
