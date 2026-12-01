import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/ui/theme/app_theme.dart';
import '../../domain/entities/provider.dart';
import '../cubit/ai_debug_cubit.dart';
import '../widgets/ai_widgets.dart';

/// Metrics, CSV export, benchmark mode, retrieval calibration and the
/// debug topology switch.
class AiDebugPage extends StatefulWidget {
  const AiDebugPage({super.key, required this.providers, required this.hasLocalModel});

  final List<ProviderCapability> providers;
  final bool hasLocalModel;

  @override
  State<AiDebugPage> createState() => _AiDebugPageState();
}

class _AiDebugPageState extends State<AiDebugPage> {
  final _probe = TextEditingController();

  @override
  void dispose() {
    _probe.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<AiDebugCubit, AiDebugState>(
      listenWhen: (a, b) => b.message != null && a.message != b.message,
      listener: (context, s) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s.message!)));
        context.read<AiDebugCubit>().clearMessage();
      },
      builder: (context, s) {
        final cubit = context.read<AiDebugCubit>();
        final mono = TextStyle(fontFamily: 'monospace', fontSize: 12, color: Theme.of(context).colorScheme.onSurface);
        final running = s.running;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Metrics & benchmark'),
            actions: [IconButton(onPressed: cubit.refresh, icon: const Icon(Icons.refresh_rounded))],
          ),
          body: ListView(
            padding: const EdgeInsets.only(bottom: 32),
            children: [
              const SectionTitle('Summary'),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Column(
                  children: [
                    InfoRow('Recorded events', '${s.events.length}'),
                    InfoRow('Battery per 10 answers',
                        s.batteryPer10 == null ? 'not enough data' : '${s.batteryPer10!.toStringAsFixed(1)} %'),
                    const SizedBox(height: 8),
                    if (s.rows.isEmpty)
                      Text('No answers measured yet.', style: TextStyle(color: context.palette.subtle))
                    else
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: DataTable(
                          columnSpacing: 16,
                          columns: const [
                            DataColumn(label: Text('Path')),
                            DataColumn(label: Text('Hops'), numeric: true),
                            DataColumn(label: Text('Runs'), numeric: true),
                            DataColumn(label: Text('TTFT s'), numeric: true),
                            DataColumn(label: Text('Total s'), numeric: true),
                            DataColumn(label: Text('tok/s'), numeric: true),
                            DataColumn(label: Text('Failovers'), numeric: true),
                          ],
                          rows: [
                            for (final r in s.rows)
                              DataRow(cells: [
                                DataCell(Text(r.mode)),
                                DataCell(Text(r.mode == 'local' ? '–' : '${r.hops}')),
                                DataCell(Text('${r.runs} (${r.ok})')),
                                DataCell(Text((r.medianTtftMs / 1000).toStringAsFixed(2))),
                                DataCell(Text((r.medianTotalMs / 1000).toStringAsFixed(2))),
                                DataCell(Text(r.meanTokensPerSecond.toStringAsFixed(1))),
                                DataCell(Text('${r.failovers}')),
                              ]),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Wrap(
                  spacing: 8,
                  children: [
                    FilledButton.tonalIcon(onPressed: cubit.exportCsv, icon: const Icon(Icons.save_alt_rounded), label: const Text('Export CSV')),
                    OutlinedButton.icon(onPressed: cubit.copyTable, icon: const Icon(Icons.table_chart_rounded), label: const Text('Copy table')),
                    TextButton(onPressed: cubit.clearMetrics, child: const Text('Clear')),
                  ],
                ),
              ),
              const SectionTitle('Benchmark'),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Text(
                  'Runs the same fixed questions (2× each) so local and 1/2/3-hop results compare. '
                  'Keep the phone unplugged to measure battery.',
                  style: TextStyle(fontSize: 12.5, color: context.palette.subtle),
                ),
              ),
              if (running != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                  child: Row(
                    children: [
                      Expanded(child: LinearProgressIndicator(value: running.total == 0 ? null : running.done / running.total)),
                      const SizedBox(width: 10),
                      Text('${running.done}/${running.total}'),
                      TextButton(onPressed: cubit.stopBenchmark, child: const Text('Stop')),
                    ],
                  ),
                )
              else ...[
                ListTile(
                  leading: const Icon(Icons.phone_android_rounded),
                  title: const Text('Run on this phone'),
                  enabled: widget.hasLocalModel,
                  onTap: () => cubit.runBenchmark(),
                ),
                for (final p in widget.providers)
                  ListTile(
                    leading: const Icon(Icons.hub_rounded),
                    title: Text('Run via ${p.displayName}'),
                    subtitle: Text('${p.hops + 1} hop${p.hops == 0 ? '' : 's'} · ${p.modelId}'),
                    onTap: () => cubit.runBenchmark(provider: p),
                  ),
              ],
              if (s.lastRunTable != null)
                Container(
                  margin: const EdgeInsets.all(16),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SelectableText(s.lastRunTable!, style: mono),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          onPressed: () => copyWithToast(context, s.lastRunTable!, 'Table'),
                          icon: const Icon(Icons.copy_rounded, size: 18),
                          label: const Text('Copy'),
                        ),
                      ),
                    ],
                  ),
                ),
              const SectionTitle('Retrieval test (calibrate the threshold)'),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TextField(
                  controller: _probe,
                  decoration: InputDecoration(
                    hintText: 'Type a question…',
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.search_rounded),
                      onPressed: () => cubit.probeRetrieval(_probe.text),
                    ),
                  ),
                  onSubmitted: cubit.probeRetrieval,
                ),
              ),
              for (final r in s.probe)
                ListTile(
                  dense: true,
                  title: Text(r.chunk.label),
                  trailing: Text(r.similarity.toStringAsFixed(3), style: mono),
                ),
              // Benchmark tooling only: in a release build, unticking a
              // neighbour would quietly cut this phone off from the mesh.
              if (!kReleaseMode) ...[
                const SectionTitle('Debug: mesh topology'),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Text(
                    'To measure 1/2/3 hops on one desk, untick neighbours so the phones form a line '
                    '(A–B–C–D). Applies to this phone only and resets on restart.',
                    style: TextStyle(fontSize: 12.5, color: context.palette.subtle),
                  ),
                ),
                for (final id in s.linkedPeers)
                  CheckboxListTile(
                    dense: true,
                    title: Text(id, style: mono),
                    value: s.allowlist == null || s.allowlist!.contains(id),
                    onChanged: (_) => cubit.toggleAllowed(id),
                  ),
                if (s.allowlist != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: TextButton(onPressed: cubit.resetTopology, child: const Text('Use all neighbours again')),
                    ),
                  ),
              ],
            ],
          ),
        );
      },
    );
  }
}
