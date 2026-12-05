import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:yaml/yaml.dart';

import '../../../../core/constants/ai_constants.dart';
import '../../domain/entities/knowledge.dart';

/// Front matter of a knowledge file.
class KnowledgeMeta {
  const KnowledgeMeta({
    required this.title,
    required this.language,
    required this.category,
    required this.lastReviewed,
    required this.sources,
  });

  final String title;
  final String language;
  final String category;
  final String lastReviewed;
  final List<String> sources;
}

/// A parsed file: metadata + chunks.
class ParsedKnowledgeFile {
  const ParsedKnowledgeFile(this.doc, this.chunks);
  final KnowledgeDoc doc;
  final List<KnowledgeChunk> chunks;
}

/// Splits Markdown knowledge files into retrievable chunks. Pure Dart and
/// deterministic: every phone with the same files produces the same chunk
/// ids, which is what lets questions reference chunks by id over the mesh.
///
/// Algorithm:
///  1. Parse YAML front matter (`title`, `language`, …). No front matter →
///     the file is skipped (that is how `README.md` is ignored).
///  2. Split the body at headings, tracking the heading path
///     (`First aid basics › Burns`). Code fences are not split.
///  3. A section up to [maxTokens] becomes one chunk. Small sections are
///     *not* merged, so every chunk cites exactly one heading.
///  4. Larger sections are packed paragraph by paragraph up to
///     [targetTokens]; each following chunk repeats about [overlapTokens]
///     of the previous one so a step list split in two keeps its context.
class MarkdownChunker {
  const MarkdownChunker({
    this.targetTokens = AiConstants.chunkTargetTokens,
    this.maxTokens = AiConstants.chunkMaxTokens,
    this.overlapTokens = AiConstants.chunkOverlapTokens,
    this.charsPerToken = AiConstants.charsPerToken,
  });

  final int targetTokens;
  final int maxTokens;
  final int overlapTokens;
  final double charsPerToken;

  int estimateTokens(String s) => (s.length / charsPerToken).ceil();

  // ------------------------------------------------------------ front matter

  static final _frontMatter = RegExp(r'^﻿?---\s*\r?\n(.*?)\r?\n---\s*(\r?\n|$)', dotAll: true);

  /// Returns `null` when the file has no usable front matter.
  static (KnowledgeMeta, String)? parseFrontMatter(String raw) {
    final m = _frontMatter.firstMatch(raw);
    if (m == null) return null;
    try {
      final y = loadYaml(m.group(1)!);
      if (y is! YamlMap) return null;
      final title = y['title']?.toString().trim() ?? '';
      if (title.isEmpty) return null;
      final sources = switch (y['sources']) {
        final YamlList l => [for (final s in l) s.toString()],
        final String s => [s],
        _ => const <String>[],
      };
      return (
        KnowledgeMeta(
          title: title,
          language: y['language']?.toString() ?? 'en',
          category: y['category']?.toString() ?? '',
          lastReviewed: y['last_reviewed']?.toString() ?? '',
          sources: sources,
        ),
        raw.substring(m.end),
      );
    } on YamlException {
      return null;
    }
  }

  // -------------------------------------------------------------- chunking

  /// Parses one file. `null` if it has no front matter.
  ParsedKnowledgeFile? parse(String path, String raw) {
    final fm = parseFrontMatter(raw);
    if (fm == null) return null;
    final (meta, body) = fm;
    final chunks = <KnowledgeChunk>[];
    for (final section in _sections(body, meta.title)) {
      for (final text in _pack(section.body)) {
        chunks.add(
          KnowledgeChunk(
            id: chunkId(path, section.path, text),
            docPath: path,
            title: meta.title,
            headingPath: section.path,
            text: text,
            language: meta.language,
          ),
        );
      }
    }
    return ParsedKnowledgeFile(
      KnowledgeDoc(
        path: path,
        title: meta.title,
        language: meta.language,
        category: meta.category,
        lastReviewed: meta.lastReviewed,
        sources: meta.sources,
        chunkCount: chunks.length,
      ),
      chunks,
    );
  }

  static final _heading = RegExp(r'^(#{1,6})\s+(.+?)\s*#*\s*$');

  List<({List<String> path, String body})> _sections(String body, String title) {
    final out = <({List<String> path, String body})>[];
    final stack = <int, String>{}; // level → heading
    var lines = <String>[];
    var inFence = false;

    List<String> currentPath() {
      final levels = stack.keys.toList()..sort();
      final p = [for (final l in levels) stack[l]!];
      return p.isEmpty ? [title] : p;
    }

    void flush() {
      final text = lines.join('\n').trim();
      if (text.isNotEmpty) out.add((path: currentPath(), body: text));
      lines = [];
    }

    for (final line in const LineSplitter().convert(body)) {
      if (line.trimLeft().startsWith('```')) inFence = !inFence;
      final m = inFence ? null : _heading.firstMatch(line);
      if (m != null) {
        flush();
        final level = m.group(1)!.length;
        stack.removeWhere((l, _) => l >= level);
        stack[level] = m.group(2)!.replaceAll(RegExp(r'[*_`]'), '').trim();
      } else {
        lines.add(line);
      }
    }
    flush();
    return out;
  }

  /// Splits a section into chunks (usually exactly one).
  List<String> _pack(String section) {
    if (estimateTokens(section) <= maxTokens) return [section];

    final paragraphs = _paragraphs(section);
    final chunks = <String>[];
    var current = <String>[];
    var currentTokens = 0;

    for (final p in paragraphs) {
      final t = estimateTokens(p);
      if (currentTokens > 0 && currentTokens + t > targetTokens) {
        chunks.add(current.join('\n\n'));
        current = _overlapFrom(current);
        currentTokens = estimateTokens(current.join('\n\n'));
      }
      current.add(p);
      currentTokens += t;
    }
    if (current.isNotEmpty) chunks.add(current.join('\n\n'));
    return chunks;
  }

  /// Paragraphs (blank-line separated); a paragraph longer than
  /// [maxTokens] is cut at sentence, then word boundaries.
  List<String> _paragraphs(String text) {
    final out = <String>[];
    for (final p in text.split(RegExp(r'\n\s*\n'))) {
      final para = p.trim();
      if (para.isEmpty) continue;
      if (estimateTokens(para) <= maxTokens) {
        out.add(para);
        continue;
      }
      // Lines first (lists), then sentences, then words.
      final pieces = para.contains('\n') ? para.split('\n') : para.split(RegExp(r'(?<=[.!?])\s+'));
      var buf = StringBuffer();
      for (final piece in pieces) {
        if (estimateTokens(piece) > targetTokens) {
          if (buf.isNotEmpty) {
            out.add(buf.toString().trim());
            buf = StringBuffer();
          }
          out.addAll(_byWords(piece));
          continue;
        }
        if (estimateTokens('$buf\n$piece') > targetTokens && buf.isNotEmpty) {
          out.add(buf.toString().trim());
          buf = StringBuffer();
        }
        buf.writeln(piece);
      }
      if (buf.isNotEmpty) out.add(buf.toString().trim());
    }
    return out;
  }

  List<String> _byWords(String text) {
    final words = text.split(RegExp(r'\s+'));
    final out = <String>[];
    var buf = <String>[];
    for (final w in words) {
      buf.add(w);
      if (estimateTokens(buf.join(' ')) >= targetTokens) {
        out.add(buf.join(' '));
        buf = [];
      }
    }
    if (buf.isNotEmpty) out.add(buf.join(' '));
    return out;
  }

  /// Trailing paragraphs of the previous chunk worth about [overlapTokens].
  List<String> _overlapFrom(List<String> previous) {
    final keep = <String>[];
    var tokens = 0;
    for (final p in previous.reversed) {
      final t = estimateTokens(p);
      if (tokens + t > overlapTokens) {
        if (keep.isEmpty) {
          // Last paragraph alone is too long: keep its tail, cut at a word.
          final maxChars = (overlapTokens * charsPerToken).floor();
          var tail = p.substring(p.length - maxChars.clamp(0, p.length));
          final space = tail.indexOf(' ');
          if (space > 0) tail = tail.substring(space + 1);
          if (tail.isNotEmpty) keep.add('…$tail');
        }
        break;
      }
      keep.insert(0, p);
      tokens += t;
    }
    return keep;
  }

  // ------------------------------------------------------------------ ids

  /// `sha256(path | heading path | text)`, first 8 bytes, hex.
  static String chunkId(String path, List<String> headingPath, String text) {
    final digest = sha256.convert(utf8.encode('$path|${headingPath.join('>')}|$text'));
    return digest.toString().substring(0, 16);
  }

  /// Hash of every file (sorted by path) + the chunker version. Two phones
  /// with the same hash have the same chunks and chunk ids.
  static String contentHash(Map<String, String> files) {
    final paths = files.keys.toList()..sort();
    final sink = StringBuffer('v${AiConstants.chunkerVersion}\n');
    for (final p in paths) {
      sink
        ..write(p)
        ..write('\n')
        ..write(sha256.convert(utf8.encode(files[p]!)))
        ..write('\n');
    }
    return sha256.convert(utf8.encode(sink.toString())).toString().substring(0, 16);
  }
}
