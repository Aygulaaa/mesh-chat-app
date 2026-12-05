import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Source-level checks for the privacy invariants in docs/ai/PLAN.md §0.
/// They fail the build if someone wires chat data into the mesh path or
/// starts logging AI content.
void main() {
  Iterable<File> dartFiles(String dir) =>
      Directory(dir).listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'));

  test('the AI mesh code cannot reach chat data', () {
    for (final f in dartFiles('lib/features/ai/data/mesh')) {
      final src = f.readAsStringSync();
      expect(src.contains('features/chat'), isFalse, reason: '${f.path} imports the chat feature');
      expect(src.contains('/chat/'), isFalse, reason: f.path);
    }
  });

  test('the AI feature does not depend on the chat feature at all', () {
    // The app layer maps chat messages to plain transcript lines; the AI
    // feature never sees chat entities or repositories.
    for (final f in dartFiles('lib/features/ai')) {
      expect(f.readAsStringSync().contains("features/chat"), isFalse, reason: f.path);
    }
  });

  test('prompts and answers are never printed', () {
    for (final f in dartFiles('lib/features/ai')) {
      final src = f.readAsStringSync();
      expect(
        RegExp(r'\b(print|debugPrint)\(').hasMatch(src),
        isFalse,
        reason: '${f.path} logs; AI content must not reach logs',
      );
    }
  });

  test('the release app has no INTERNET permission', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    final declares = RegExp(
      r'<uses-permission[^>]*android\.permission\.INTERNET"(?![^>]*tools:node="remove")',
    ).hasMatch(manifest);
    expect(declares, isFalse);
    expect(manifest, contains('tools:node="remove"'), reason: 'plugins must not be able to merge INTERNET back in');
  });

  test('no network code in the app', () {
    for (final f in dartFiles('lib')) {
      final src = f.readAsStringSync();
      for (final banned in ['HttpClient(', "package:http/", 'fromNetwork(', 'installModelFromCatalog(']) {
        expect(src.contains(banned), isFalse, reason: '${f.path} uses $banned');
      }
    }
  });
}
