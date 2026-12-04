import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/ui/widgets/common.dart';
import '../../data/transfer/transfer_stats.dart';

/// Measured file-transfer speed on this phone: a median per direction and
/// hop count, and every recent transfer. "Copy CSV" puts the raw numbers on
/// the clipboard for a spreadsheet.
class TransferStatsPage extends StatefulWidget {
  const TransferStatsPage({super.key, required this.log});

  final TransferStatsLog log;

  static Route<void> route(TransferStatsLog log) =>
      MaterialPageRoute(builder: (_) => TransferStatsPage(log: log));

  @override
  State<TransferStatsPage> createState() => _TransferStatsPageState();
}

class _TransferStatsPageState extends State<TransferStatsPage> {
  List<TransferStat>? _stats;
  StreamSubscription<List<TransferStat>>? _sub;

  @override
  void initState() {
    super.initState();
    widget.log.recent().then((s) {
      if (mounted) setState(() => _stats = s);
    });
    _sub = widget.log.changes.listen((s) => setState(() => _stats = s));
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _copyCsv() async {
    await Clipboard.setData(ClipboardData(text: await widget.log.csv()));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('CSV copied')));
    }
  }

  Future<void> _clear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Clear measurements?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Clear')),
        ],
      ),
    );
    if (ok == true) await widget.log.clear();
  }

  @override
  Widget build(BuildContext context) {
    final stats = _stats;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Transfer speed'),
        actions: [
          IconButton(
            tooltip: 'Copy CSV',
            onPressed: stats == null || stats.isEmpty ? null : _copyCsv,
            icon: const Icon(Icons.copy_all_rounded),
          ),
          IconButton(
            tooltip: 'Clear',
            onPressed: stats == null || stats.isEmpty ? null : _clear,
            icon: const Icon(Icons.delete_outline_rounded),
          ),
        ],
      ),
      body: stats == null
          ? const Center(child: CircularProgressIndicator())
          : stats.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(
                      'No transfers measured yet. Send or receive a photo, voice note or file '
                      'and its speed appears here.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                  children: [
                    Text('Median by path', style: theme.textTheme.titleSmall),
                    const SizedBox(height: 8),
                    for (final row in summarize(stats)) _SummaryRow(row),
                    const SizedBox(height: 20),
                    Text('Recent transfers', style: theme.textTheme.titleSmall),
                    for (final s in stats) _StatTile(s),
                    const SizedBox(height: 12),
                    Text(
                      'Received: first chunk to verified file. Sent: first chunk to the '
                      "recipient's confirmation. Only sizes and timings are stored.",
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
    );
  }
}

/// Median throughput for one direction and hop count.
typedef SummaryRow = ({String label, int count, double medianKbps});

/// Groups by direction and hops (sent transfers cannot see hops) and
/// takes the median KB/s of each group.
@visibleForTesting
List<SummaryRow> summarize(List<TransferStat> stats) {
  final groups = <String, List<double>>{};
  for (final s in stats) {
    final label = s.outgoing
        ? 'Sent'
        : s.hops == 0
            ? 'Received, direct'
            : 'Received, ${s.hops} relay${s.hops == 1 ? '' : 's'}';
    groups.putIfAbsent(label, () => []).add(s.kbPerSecond);
  }
  final rows = [
    for (final e in groups.entries)
      (label: e.key, count: e.value.length, medianKbps: _median(e.value)),
  ]..sort((a, b) => a.label.compareTo(b.label));
  return rows;
}

double _median(List<double> v) {
  final s = [...v]..sort();
  final m = s.length ~/ 2;
  return s.length.isOdd ? s[m] : (s[m - 1] + s[m]) / 2;
}

class _SummaryRow extends StatelessWidget {
  const _SummaryRow(this.row);
  final SummaryRow row;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '${row.label} (${row.count})',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 12),
          Text(
            '${row.medianKbps.toStringAsFixed(1)} KB/s',
            style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile(this.s);
  final TransferStat s;

  @override
  Widget build(BuildContext context) {
    final path = s.outgoing
        ? 'sent'
        : s.hops == 0
            ? 'direct'
            : '${s.hops} relay${s.hops == 1 ? '' : 's'}';
    final t = s.finishedAt;
    final time = '${t.month}/${t.day} ${t.hour.toString().padLeft(2, '0')}:'
        '${t.minute.toString().padLeft(2, '0')}';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(s.outgoing ? Icons.north_east_rounded : Icons.south_west_rounded),
      title: Text(
        '${s.kind} · ${formatBytes(s.bytes)} · ${s.kbPerSecond.toStringAsFixed(1)} KB/s',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        '$time · $path · ${(s.elapsedMs / 1000).toStringAsFixed(1)} s · '
        '${s.requests} requests · ${s.extraChunks} extra chunks',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}
