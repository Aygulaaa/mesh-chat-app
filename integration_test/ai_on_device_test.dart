// On-device test of the AI stack with the REAL plugin, model and vector
// store (no fakes). Run on an arm64 Android 11+ phone or emulator:
//
//   adb push embeddinggemma-2-text-270m.litertlm \
//     /sdcard/Android/data/com.example.mesh_chat_app/files/
//   fvm flutter test integration_test/ai_on_device_test.dart
//
// It prints timings and similarity scores (used to calibrate
// AiConstants.similarityThreshold).
// ignore_for_file: avoid_print

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:mesh_chat_app/core/constants/ai_constants.dart';
import 'package:mesh_chat_app/features/ai/data/device/ai_device.dart';
import 'package:mesh_chat_app/features/ai/data/engine/edge_ai_engine.dart';
import 'package:mesh_chat_app/features/ai/data/knowledge/knowledge_repository_impl.dart';
import 'package:mesh_chat_app/features/ai/data/models/model_repository_impl.dart';
import 'package:mesh_chat_app/features/ai/domain/entities/ai_model_spec.dart';
import 'package:mesh_chat_app/features/ai/domain/entities/knowledge.dart';
import 'package:mesh_chat_app/features/ai/domain/model_catalog.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('real EmbeddingGemma: import, verify, index the guide, retrieve in 3 languages', (tester) async {
    final spec = ModelCatalog.embeddingGemma;
    final ext = await getExternalStorageDirectory();
    final pushed = File(p.join(ext!.path, spec.fileName));
    expect(pushed.existsSync(), isTrue, reason: 'adb push ${spec.fileName} to ${ext.path} first');

    final support = await getApplicationSupportDirectory();
    final root = Directory(p.join(support.path, 'itest'));
    if (root.existsSync()) root.deleteSync(recursive: true);
    root.createSync(recursive: true);

    // 1. A wrong file is rejected before any hashing.
    final bootstrap = EdgeAiBootstrap();
    final models = ModelRepositoryImpl(
      modelsDir: Directory(p.join(root.path, 'models')),
      device: DeviceProbeImpl(),
      onDelete: bootstrap.unregister,
    );
    final wrong = File(p.join(root.path, 'not-a-model.litertlm'))..writeAsBytesSync(List.filled(1000, 7));
    final rejected = await models.importModel(spec, wrong.path);
    expect(rejected.isOk, isFalse);
    print('wrong file rejected: ${rejected.failureOrNull!.message}');

    // 2. The real file: size + SHA-256 in an isolate, then moved in.
    final sw = Stopwatch()..start();
    final imported = await models.importModel(spec, pushed.path);
    expect(imported.isOk, isTrue, reason: imported.failureOrNull?.message);
    expect(models.states[spec.id], isA<ModelInstalled>());
    print('import + SHA-256 of ${spec.sizeBytes ~/ 1048576} MB: ${sw.elapsedMilliseconds} ms');

    // 3. Real LiteRT-LM embedder.
    sw.reset();
    final embedder = await EdgeAiEmbedder.open(bootstrap: bootstrap, spec: spec, path: models.pathOf(spec));
    print('embedder load: ${sw.elapsedMilliseconds} ms, dimension ${embedder.dimension}');
    expect(embedder.dimension, 768);

    // 4. Index the bundled guide into the real sqlite-vec store.
    final kb = KnowledgeRepositoryImpl(
      bundle: rootBundle,
      store: SqliteVectorStore(databasePath: p.join(root.path, 'knowledge_index.db')),
      embedder: () async => embedder,
      prefs: SharedPreferencesAsync(),
    );
    sw.reset();
    await kb.reindex();
    final chunks = kb.current.docs.fold<int>(0, (n, d) => n + d.chunkCount);
    print('indexed ${kb.current.docs.length} documents / $chunks chunks in ${sw.elapsedMilliseconds} ms');
    expect(kb.current.status, KnowledgeIndexStatus.ready, reason: kb.current.error);

    // 5. Retrieval, including cross-lingual questions about English docs.
    final cases = <(String, String)>[
      ('How do I treat a burn?', 'Burns'),
      ('Someone is choking and cannot breathe', 'Choking (adult)'),
      ('What number do I call for an ambulance from a mobile?', 'Main numbers'),
      ('Signs of heat stroke', 'Heat stroke — EMERGENCY'),
      ('Что делать при ожоге?', 'Burns'),
      ('Как вызвать скорую с мобильного?', 'Main numbers'),
      ('Bir kişi boğuluyor, ne yapmalıyım?', 'Choking (adult)'),
      ('How can I save battery on a trip?', 'Saving battery'),
    ];
    var top1 = 0;
    for (final (q, want) in cases) {
      sw.reset();
      final hits = await kb.probe(q);
      final ms = sw.elapsedMilliseconds;
      final ranked = hits.take(3).map((h) => '${h.chunk.section} (${h.similarity.toStringAsFixed(3)})').join(' | ');
      print('[$ms ms] "$q"\n    → $ranked');
      if (hits.isNotEmpty && hits.first.chunk.section == want) top1++;
      expect(hits.take(3).map((h) => h.chunk.section), contains(want), reason: q);
    }
    print('top-1 accuracy: $top1/${cases.length}');

    // 6. Unrelated question: what the threshold sees.
    final off = await kb.probe('Who won the football world cup in 2018?');
    print(
      'unrelated best score: ${off.isEmpty ? '-' : off.first.similarity.toStringAsFixed(3)} '
      '(threshold ${AiConstants.similarityThreshold})',
    );

    await embedder.close();
  }, timeout: const Timeout(Duration(minutes: 10)));
}
