import '../../domain/entities/metric_event.dart';

/// Pure functions that turn raw metric rows into the CSV export and the
/// tables used in the README. Unit tested.

const _csvHeader =
    'timestamp,kind,model,hops,load_ms,queue_ms,ttft_ms,total_ms,output_tokens,'
    'tokens_per_s,failovers,battery_pct,charging,ok,benchmark_run,note';

String metricsToCsv(List<MetricEvent> events) {
  final b = StringBuffer()..writeln(_csvHeader);
  for (final e in events) {
    b.writeln(
      [
        e.at.toIso8601String(),
        e.kind.name,
        _csv(e.modelId),
        e.hops,
        e.loadMs,
        e.queueMs,
        e.ttftMs,
        e.totalMs,
        e.outputTokens,
        e.tokensPerSecond.toStringAsFixed(2),
        e.failovers,
        e.batteryPercent ?? '',
        e.charging ? 1 : 0,
        e.ok ? 1 : 0,
        _csv(e.benchmarkRun ?? ''),
        _csv(e.note),
      ].join(','),
    );
  }
  return b.toString();
}

String _csv(String v) => v.contains(RegExp('[,"\n]')) ? '"${v.replaceAll('"', '""')}"' : v;

/// Battery percentage points used per 10 answered requests, measured only
/// over stretches where the phone was not charging. `null` without enough
/// data (fewer than 10 consecutive non-charging answers).
double? batteryDropPer10(List<MetricEvent> events) {
  final answers = events
      .where(
        (e) =>
            e.ok && e.batteryPercent != null && (e.kind == MetricKind.localAnswer || e.kind == MetricKind.providerJob),
      )
      .toList();
  var windows = 0;
  var totalDrop = 0.0;
  var start = 0;
  for (var i = 1; i <= answers.length; i++) {
    final broken = i == answers.length || answers[i].charging || answers[i - 1].charging;
    if (!broken) continue;
    // [start, i) is a non-charging run; count whole windows of 10.
    for (var w = start; w + 10 <= i; w += 10) {
      totalDrop += (answers[w].batteryPercent! - answers[w + 9].batteryPercent!).toDouble();
      windows++;
    }
    start = i;
  }
  return windows == 0 ? null : totalDrop / windows;
}

class BenchmarkRow {
  const BenchmarkRow({
    required this.mode,
    required this.hops,
    required this.runs,
    required this.ok,
    required this.medianTtftMs,
    required this.medianTotalMs,
    required this.meanTokensPerSecond,
    required this.failovers,
  });

  final String mode;
  final int hops;
  final int runs;
  final int ok;
  final int medianTtftMs;
  final int medianTotalMs;
  final double meanTokensPerSecond;
  final int failovers;
}

/// Groups answers by (local / remote, hops).
List<BenchmarkRow> benchmarkRows(List<MetricEvent> events, {String? run}) {
  final answers = events.where(
    (e) =>
        (e.kind == MetricKind.localAnswer || e.kind == MetricKind.remoteAnswer) &&
        (run == null || e.benchmarkRun == run),
  );
  final groups = <(String, int), List<MetricEvent>>{};
  for (final e in answers) {
    final key = e.kind == MetricKind.localAnswer ? ('local', 0) : ('mesh', e.hops + 1);
    groups.putIfAbsent(key, () => []).add(e);
  }
  final keys = groups.keys.toList()..sort((a, b) => a.$1 != b.$1 ? (a.$1 == 'local' ? -1 : 1) : a.$2.compareTo(b.$2));
  return [
    for (final k in keys)
      () {
        final g = groups[k]!;
        final ok = g.where((e) => e.ok).toList();
        final tps = ok.map((e) => e.tokensPerSecond).where((t) => t > 0).toList();
        return BenchmarkRow(
          mode: k.$1,
          hops: k.$2,
          runs: g.length,
          ok: ok.length,
          medianTtftMs: _median(ok.map((e) => e.ttftMs).toList()),
          medianTotalMs: _median(ok.map((e) => e.totalMs).toList()),
          meanTokensPerSecond: tps.isEmpty ? 0 : tps.reduce((a, b) => a + b) / tps.length,
          failovers: g.fold(0, (n, e) => n + e.failovers),
        );
      }(),
  ];
}

int _median(List<int> v) {
  if (v.isEmpty) return 0;
  final s = [...v]..sort();
  final m = s.length ~/ 2;
  return s.length.isOdd ? s[m] : ((s[m - 1] + s[m]) / 2).round();
}

/// Markdown table for the README.
String benchmarkMarkdown(List<BenchmarkRow> rows, {String? model, double? batteryPer10}) {
  final b = StringBuffer();
  if (model != null) b.writeln('Model: `$model`\n');
  b
    ..writeln('| Path | Hops | Runs (ok) | Median TTFT | Median total | Tokens/s | Failovers |')
    ..writeln('|---|---|---|---|---|---|---|');
  for (final r in rows) {
    b.writeln(
      '| ${r.mode == 'local' ? 'On this phone' : 'Via mesh'} '
      '| ${r.mode == 'local' ? '–' : r.hops} '
      '| ${r.runs} (${r.ok}) '
      '| ${(r.medianTtftMs / 1000).toStringAsFixed(2)} s '
      '| ${(r.medianTotalMs / 1000).toStringAsFixed(2)} s '
      '| ${r.meanTokensPerSecond.toStringAsFixed(1)} '
      '| ${r.failovers} |',
    );
  }
  if (batteryPer10 != null) {
    b.writeln('\nBattery: ${batteryPer10.toStringAsFixed(1)} % per 10 answers (not charging).');
  }
  return b.toString();
}
