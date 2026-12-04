import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mesh_chat_app/features/chat/data/transfer/transfer_stats.dart';
import 'package:mesh_chat_app/features/chat/presentation/pages/transfer_stats_page.dart';

TransferStat _stat({bool out = false, int hops = 0, int bytes = 102400, int ms = 10000}) => TransferStat(
      outgoing: out,
      kind: 'image',
      bytes: bytes,
      chunks: 50,
      elapsedMs: ms,
      hops: out ? -1 : hops,
      requests: 0,
      extraChunks: 0,
      finishedAt: DateTime(2026, 12, 4, 12),
    );

void main() {
  test('KB/s is payload bytes over elapsed time', () {
    expect(_stat(bytes: 102400, ms: 10000).kbPerSecond, 10);
    expect(_stat(ms: 0).kbPerSecond, 0);
  });

  test('the log keeps only the newest entries', () async {
    final dir = await Directory.systemTemp.createTemp('stats');
    addTearDown(() => dir.delete(recursive: true));
    final log = TransferStatsLog(File('${dir.path}/s.jsonl'), capacity: 3);
    for (var i = 1; i <= 5; i++) {
      await log.add(_stat(bytes: i * 1024));
    }
    final again = TransferStatsLog(log.file, capacity: 3);
    expect((await again.recent()).map((s) => s.bytes), [5120, 4096, 3072]);
  });

  test('summary takes the median per direction and hop count', () {
    final rows = summarize([
      _stat(ms: 10000), // 10 KB/s direct
      _stat(ms: 5000), // 20
      _stat(ms: 2500), // 40
      _stat(hops: 2, ms: 20000), // 5, two relays
      _stat(out: true, ms: 4000), // 25
      _stat(out: true, ms: 10000), // 10
    ]);
    expect(rows.map((r) => (r.label, r.count, r.medianKbps)), [
      ('Received, 2 relays', 1, 5.0),
      ('Received, direct', 3, 20.0),
      ('Sent', 2, 17.5),
    ]);
  });
}
