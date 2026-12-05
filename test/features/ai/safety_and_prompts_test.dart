import 'package:flutter_test/flutter_test.dart';
import 'package:mesh_chat_app/features/ai/data/assistant/prompt_builder.dart';
import 'package:mesh_chat_app/features/ai/domain/entities/inference.dart';
import 'package:mesh_chat_app/features/ai/domain/entities/knowledge.dart';
import 'package:mesh_chat_app/features/ai/domain/model_catalog.dart';
import 'package:mesh_chat_app/features/ai/domain/prompts/ai_prompts.dart';
import 'package:mesh_chat_app/features/ai/domain/safety/safety.dart';
import 'package:mesh_chat_app/features/ai/domain/services/ai_services.dart';

KnowledgeChunk chunk(String id, String text) => KnowledgeChunk(
  id: id,
  docPath: 'd.md',
  title: 'First aid basics',
  headingPath: const ['First aid basics', 'Burns'],
  text: text,
  language: 'en',
);

void main() {
  group('emergency detector', () {
    test('detects emergencies in all four languages', () {
      expect(detectEmergency('My friend is unconscious and not breathing'), contains(EmergencyKind.medical));
      expect(detectEmergency('Человек без сознания, что делать?'), contains(EmergencyKind.medical));
      expect(detectEmergency('Сильное кровотечение из руки'), contains(EmergencyKind.medical));
      expect(detectEmergency('Arkadaşım nefes alamıyor'), contains(EmergencyKind.medical));
      expect(detectEmergency('Dostum huşsuz ýatyr'), contains(EmergencyKind.medical));
      expect(detectEmergency('There is a fire in the kitchen'), contains(EmergencyKind.fire));
      expect(detectEmergency('В квартире пожар'), contains(EmergencyKind.fire));
      expect(detectEmergency('Mutfakta yangın var'), contains(EmergencyKind.fire));
      expect(detectEmergency('I smell gas in the flat'), contains(EmergencyKind.gas));
      expect(detectEmergency('Пахнет газом в подъезде'), contains(EmergencyKind.gas));
    });

    test('ordinary questions are not emergencies', () {
      expect(detectEmergency('How do I save battery on a trip?'), isEmpty);
      expect(detectEmergency('Firefox is slow'), isEmpty, reason: 'whole word for short keywords');
      expect(detectEmergency('Как работает mesh-сеть?'), isEmpty);
    });

    test('the emergency line has every number', () {
      for (final n in ['03', '003', '01', '001', '02', '002', '04', '004', 'mesh chat']) {
        expect(EmergencyNumbers.line, contains(n));
      }
    });
  });

  group('dose detector', () {
    test('flags doses in several languages', () {
      expect(mentionsDose('Take 500 mg of paracetamol'), isTrue);
      expect(mentionsDose('Примите 2 таблетки'), isTrue);
      expect(mentionsDose('по 10 мл три раза'), isTrue);
      expect(mentionsDose('The usual dose is'), isTrue);
      expect(mentionsDose('Cool the burn for 20 minutes'), isFalse);
      expect(mentionsDose('Call 003 from a mobile'), isFalse);
    });
  });

  group('system prompt', () {
    test('contains every required rule', () {
      const p = AiPrompts.assistantSystem;
      expect(p, contains("I don't know"));
      expect(p, contains('same language'));
      expect(p, contains('FIRST line'));
      expect(p, contains('003'));
      expect(p, contains('mesh chat'));
      expect(p, contains('dose'));
      expect(p, contains('title'));
    });
  });

  group('PromptBuilder', () {
    const b = PromptBuilder();

    test('puts knowledge chunks with their titles into the question', () {
      final built = b.local(
        question: 'How to treat a burn?',
        chunks: [chunk('1', 'Cool the burn under running water for 20 minutes.')],
        history: const [],
        contextTokens: 4096,
      );
      final q = built.prompt.turns.last.text;
      expect(q, contains('[First aid basics › Burns]'));
      expect(q, contains('Cool the burn'));
      expect(q, endsWith('Question: How to treat a burn?'));
      expect(built.usedChunks, hasLength(1));
    });

    test('without relevant chunks it says so', () {
      final built = b.local(question: 'q', chunks: const [], history: const [], contextTokens: 4096);
      expect(built.prompt.turns.last.text, contains('not from the knowledge base'));
    });

    test('respects the context window: drops chunks and old history', () {
      final big = 'x' * 3000; // ~1000 tokens each
      final built = b.local(
        question: 'q',
        chunks: [chunk('1', big), chunk('2', big), chunk('3', big)],
        history: [for (var i = 0; i < 6; i++) PromptTurn(isUser: i.isEven, text: 'turn $i ${'y' * 600}')],
        contextTokens: 2048,
      );
      final total = built.prompt.approxChars / 3;
      expect(total + built.prompt.maxOutputTokens, lessThanOrEqualTo(2048));
      expect(built.usedChunks.length, lessThan(3));
      if (built.prompt.turns.length > 1) {
        expect(
          built.prompt.turns[built.prompt.turns.length - 2].text,
          startsWith('turn 5'),
          reason: 'newest history kept first',
        );
      }
    });

    test('remote prompts never contain history and carry the continuation', () {
      final built = b.remote(
        question: 'q',
        chunks: const [],
        contextTokens: 4096,
        maxAnswerTokens: 256,
        continuation: 'First, call 003.',
      );
      expect(built.prompt.turns, hasLength(1));
      expect(built.prompt.turns.single.text, contains('First, call 003.'));
    });

    test('truncateUtf8 cuts at a character boundary', () {
      final t = PromptBuilder.truncateUtf8('ппппп', 5);
      expect(t.length, lessThanOrEqualTo(2));
    });
  });

  group('device policy', () {
    DeviceProfile android(int sdk, int ram, {bool arm64 = true}) =>
        DeviceProfile(ramMb: ram, freeDiskBytes: 1 << 34, androidSdk: sdk, isArm64: arm64, isIos: false);

    test('local AI needs Android 11+, arm64 and enough RAM', () {
      expect(localAiSupport(android(29, 8000)), LocalAiSupport.androidTooOld);
      expect(localAiSupport(android(34, 8000, arm64: false)), LocalAiSupport.not64BitArm);
      expect(localAiSupport(android(34, 2000)), LocalAiSupport.tooLittleRam);
      expect(localAiSupport(android(30, 4000)), LocalAiSupport.supported);
    });

    test('suggests the small model for low RAM and nearby AI below that', () {
      expect(suggestedModel(android(34, 4000)), ModelCatalog.gemma3Small);
      expect(suggestedModel(android(34, 8000)), ModelCatalog.gemma3);
      expect(suggestedModel(android(28, 8000)), isNull);
    });

    test('catalog: default model and verified metadata', () {
      expect(ModelCatalog.byId('gemma-3-1b-it'), ModelCatalog.gemma3);
      for (final m in ModelCatalog.all) {
        expect(m.sha256, hasLength(64));
        expect(m.sizeBytes, greaterThan(100000000));
        expect(m.downloadUrl, startsWith('https://huggingface.co/'));
      }
    });
  });
}
