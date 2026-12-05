import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mesh_chat_app/features/ai/data/knowledge/markdown_chunker.dart';

const _doc = '''---
title: Test doc
language: en
category: test
last_reviewed: 2026-12-01
sources:
  - https://example.org
---

# Test doc

Intro paragraph.

## Burns

Cool the burn for 20 minutes.

### Children

Call an ambulance.

```
# not a heading inside a code fence
```

## Empty

## Bleeding
Press on the wound.
''';

void main() {
  const chunker = MarkdownChunker();

  test('front matter is parsed', () {
    final (meta, body) = MarkdownChunker.parseFrontMatter(_doc)!;
    expect(meta.title, 'Test doc');
    expect(meta.language, 'en');
    expect(meta.lastReviewed, '2026-12-01');
    expect(meta.sources, ['https://example.org']);
    expect(body.trimLeft(), startsWith('# Test doc'));
  });

  test('files without front matter (README.md) are skipped', () {
    expect(chunker.parse('README.md', '# Knowledge base\n\nHow to add files.'), isNull);
    expect(chunker.parse('x.md', '---\nlanguage: en\n---\nno title'), isNull);
  });

  test('splits by headings and keeps the heading path', () {
    final parsed = chunker.parse('test.md', _doc)!;
    final paths = parsed.chunks.map((c) => c.headingPath.join(' › ')).toList();
    expect(paths, [
      'Test doc',
      'Test doc › Burns',
      'Test doc › Burns › Children',
      'Test doc › Bleeding',
    ], reason: 'empty sections are dropped; code fences are not headings');
    final children = parsed.chunks[2];
    expect(children.section, 'Children');
    expect(children.label, 'Test doc › Children');
    expect(children.text, contains('# not a heading inside a code fence'));
    expect(parsed.doc.chunkCount, 4);
  });

  test('chunk ids are stable and content-addressed', () {
    final a = chunker.parse('test.md', _doc)!.chunks;
    final b = chunker.parse('test.md', _doc)!.chunks;
    expect(a.map((c) => c.id), b.map((c) => c.id));
    expect(a.first.id, hasLength(16));
    final changed = chunker.parse('test.md', _doc.replaceFirst('20 minutes', '15 minutes'))!.chunks;
    expect(changed[1].id, isNot(a[1].id));
    expect(changed[0].id, a[0].id, reason: 'other chunks keep their ids');
  });

  test('long sections are split with overlap, within the size limit', () {
    final para = List.generate(12, (i) => 'Step $i: ${'word ' * 60}').join('\n\n');
    final doc = '---\ntitle: Long\n---\n# Long\n\n$para\n';
    final chunks = chunker.parse('long.md', doc)!.chunks;
    expect(chunks.length, greaterThan(2));
    for (final c in chunks) {
      expect(chunker.estimateTokens(c.text), lessThanOrEqualTo(chunker.maxTokens));
    }
    // The second chunk starts with the end of the first (overlap).
    final lastParaOfFirst = chunks[0].text.split('\n\n').last;
    expect(chunks[1].text, startsWith(lastParaOfFirst.length < 160 ? lastParaOfFirst : '…'));
  });

  test('content hash changes with any file and with the chunker version', () {
    final h1 = MarkdownChunker.contentHash({'a.md': 'x', 'b.md': 'y'});
    final h2 = MarkdownChunker.contentHash({'b.md': 'y', 'a.md': 'x'});
    final h3 = MarkdownChunker.contentHash({'a.md': 'x', 'b.md': 'z'});
    expect(h1, h2, reason: 'order independent');
    expect(h1, isNot(h3));
    expect(h1, hasLength(16));
  });

  test('the bundled knowledge base parses into sensible chunks', () {
    final dir = Directory('assets/knowledge');
    final files = dir.listSync().whereType<File>().where((f) => f.path.endsWith('.md'));
    var docs = 0;
    for (final f in files) {
      final parsed = chunker.parse(f.uri.pathSegments.last, f.readAsStringSync());
      if (f.path.endsWith('README.md')) {
        expect(parsed, isNull);
        continue;
      }
      docs++;
      expect(parsed, isNotNull, reason: f.path);
      expect(parsed!.chunks, isNotEmpty);
      for (final c in parsed.chunks) {
        expect(chunker.estimateTokens(c.text), lessThanOrEqualTo(chunker.maxTokens), reason: c.label);
        expect(c.text.trim(), isNotEmpty);
      }
    }
    expect(docs, 9);
    final firstAid = chunker.parse(
      'first_aid_basics.md',
      File('assets/knowledge/first_aid_basics.md').readAsStringSync(),
    )!;
    expect(firstAid.chunks.map((c) => c.section), contains('Burns'));
    expect(firstAid.chunks.map((c) => c.section), contains('Choking (adult)'));
  });
}
