import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// One finished file transfer, measured on this phone.
///
/// * **Incoming**: from the first chunk to the verified file, so the time
///   the sender spent compressing is not counted.
/// * **Outgoing**: from the first chunk sent to the recipient's ACK, so it
///   includes their hash check and the ACK's way back.
///
/// Only sizes and timings are kept, never names or content.
@immutable
class TransferStat {
  const TransferStat({
    required this.outgoing,
    required this.kind,
    required this.bytes,
    required this.chunks,
    required this.elapsedMs,
    required this.hops,
    required this.requests,
    required this.extraChunks,
    required this.finishedAt,
  });

  final bool outgoing;

  /// `image`, `video`, `audio` or `file`.
  final String kind;
  final int bytes;
  final int chunks;
  final int elapsedMs;

  /// Most relays seen on a chunk (0 = direct neighbour). Incoming only;
  /// the sender cannot see the path, so it records -1.
  final int hops;

  /// Chunk requests for missing pieces (sent by the receiver, served by
  /// the sender).
  final int requests;

  /// Chunks beyond the minimum: duplicates received, or resends sent.
  final int extraChunks;
  final DateTime finishedAt;

  /// Useful payload throughput in KB/s (1 KB = 1024 bytes).
  double get kbPerSecond => elapsedMs <= 0 ? 0 : bytes / 1024 / (elapsedMs / 1000);

  Map<String, Object> toJson() => {
        'out': outgoing,
        'kind': kind,
        'bytes': bytes,
        'chunks': chunks,
        'ms': elapsedMs,
        'hops': hops,
        'req': requests,
        'extra': extraChunks,
        'at': finishedAt.millisecondsSinceEpoch,
      };

  static TransferStat? fromJson(Object? j) {
    if (j is! Map) return null;
    try {
      return TransferStat(
        outgoing: j['out'] as bool,
        kind: j['kind'] as String,
        bytes: j['bytes'] as int,
        chunks: j['chunks'] as int,
        elapsedMs: j['ms'] as int,
        hops: j['hops'] as int,
        requests: j['req'] as int,
        extraChunks: j['extra'] as int,
        finishedAt: DateTime.fromMillisecondsSinceEpoch(j['at'] as int),
      );
    } catch (_) {
      return null;
    }
  }

  static const csvHeader =
      'finished_at,direction,kind,bytes,chunks,elapsed_ms,kb_per_s,hops,requests,extra_chunks';

  String toCsvRow() => [
        finishedAt.toIso8601String(),
        outgoing ? 'out' : 'in',
        kind,
        bytes,
        chunks,
        elapsedMs,
        kbPerSecond.toStringAsFixed(2),
        hops,
        requests,
        extraChunks,
      ].join(',');
}

/// The last [capacity] transfers, kept in a small JSON-lines file so the
/// numbers survive restarts and can be exported for a write-up.
class TransferStatsLog {
  TransferStatsLog(this.file, {this.capacity = 200});

  final File file;
  final int capacity;

  List<TransferStat>? _cache;
  final _changes = StreamController<List<TransferStat>>.broadcast();

  /// Newest first.
  Future<List<TransferStat>> recent() async => List.unmodifiable(await _load());

  /// Emits the new list (newest first) after every [add].
  Stream<List<TransferStat>> get changes => _changes.stream;

  Future<void> add(TransferStat stat) async {
    final list = await _load();
    list.insert(0, stat);
    if (list.length > capacity) list.removeRange(capacity, list.length);
    try {
      await file.parent.create(recursive: true);
      await file.writeAsString(
        list.reversed.map((s) => jsonEncode(s.toJson())).join('\n'),
        flush: true,
      );
    } catch (e) {
      debugPrint('[transfer] could not save stats: $e');
    }
    _changes.add(List.unmodifiable(list));
  }

  Future<void> clear() async {
    _cache = [];
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
    _changes.add(const []);
  }

  Future<String> csv() async =>
      [TransferStat.csvHeader, ...(await _load()).map((s) => s.toCsvRow())].join('\n');

  Future<List<TransferStat>> _load() async {
    final cached = _cache;
    if (cached != null) return cached;
    final list = <TransferStat>[];
    try {
      if (await file.exists()) {
        for (final line in await file.readAsLines()) {
          if (line.trim().isEmpty) continue;
          final s = TransferStat.fromJson(jsonDecode(line));
          if (s != null) list.insert(0, s);
        }
      }
    } catch (e) {
      debugPrint('[transfer] could not read stats: $e');
    }
    return _cache = list;
  }
}
