import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/ui/theme/app_theme.dart';
import '../../../../core/ui/widgets/common.dart';
import '../../domain/entities/provider.dart';
import '../../data/metrics/eval_set.dart';
import '../cubit/ai_debug_cubit.dart';
import '../widgets/ai_widgets.dart';
import '../widgets/settings_group.dart';

/// Metrics, CSV export, benchmark mode, retrieval calibration and (debug /
/// profile builds only) the topology switch.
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
        final palette = context.palette;
        final scheme = Theme.of(context).colorScheme;
        final mono = TextStyle(fontFamily: 'monospace', fontSize: 12, color: scheme.onSurface);
        final running = s.running;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Performance'),
            actions: [
              IconButton(tooltip: 'Refresh', onPressed: cubit.refresh, icon: const Icon(Icons.refresh_rounded)),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.only(top: 4, bottom: 32),
            children: [
              SettingsGroup(
                header: 'Measured on this phone',
                footer: 'Recorded locally: timings and sizes only, never questions or answers.',
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    child: Column(
                      children: [
                        InfoRow('Events', '${s.events.length}'),
                        InfoRow(
                          'Battery per 10 answers',
                          s.batteryPer10 == null ? 'not enough data yet' : '${s.batteryPer10!.toStringAsFixed(1)} %',
                        ),
                      ],
                    ),
                  ),
                  if (s.rows.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                      child: Text('No answers measured yet.', style: TextStyle(color: palette.subtle)),
                    )
                  else
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: DataTable(
                        headingTextStyle: TextStyle(fontWeight: FontWeight.w700, color: palette.subtle, fontSize: 12.5),
                        columnSpacing: 18,
                        columns: const [
                          DataColumn(label: Text('Path')),
                          DataColumn(label: Text('Hops'), numeric: true),
                          DataColumn(label: Text('Runs'), numeric: true),
                          DataColumn(label: Text('First token'), numeric: true),
                          DataColumn(label: Text('Total'), numeric: true),
                          DataColumn(label: Text('tok/s'), numeric: true),
                          DataColumn(label: Text('Failovers'), numeric: true),
                        ],
                        rows: [
                          for (final r in s.rows)
                            DataRow(
                              cells: [
                                DataCell(Text(r.mode == 'local' ? 'This phone' : 'Mesh')),
                                DataCell(Text(r.mode == 'local' ? '–' : '${r.hops}')),
                                DataCell(Text('${r.runs} (${r.ok} ok)')),
                                DataCell(Text('${(r.medianTtftMs / 1000).toStringAsFixed(2)} s')),
                                DataCell(Text('${(r.medianTotalMs / 1000).toStringAsFixed(2)} s')),
                                DataCell(Text(r.meanTokensPerSecond.toStringAsFixed(1))),
                                DataCell(Text('${r.failovers}')),
                              ],
                            ),
                        ],
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                    child: Wrap(
                      spacing: 8,
                      children: [
                        FilledButton.tonalIcon(
                          style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                          onPressed: cubit.exportCsv,
                          icon: const Icon(Icons.download_rounded, size: 18),
                          label: const Text('Export CSV'),
                        ),
                        OutlinedButton(onPressed: cubit.copyTable, child: const Text('Copy table')),
                        TextButton(onPressed: cubit.clearMetrics, child: const Text('Clear')),
                      ],
                    ),
                  ),
                ],
              ),
              SettingsGroup(
                header: 'Benchmark',
                footer:
                    'Runs the same fixed questions twice each, so this phone and 1–3 hops compare '
                    'directly. Unplug the phone to measure battery.',
                children: [
                  if (running != null)
                    SettingsRow(
                      leading: const IconTile(Icons.timer_outlined),
                      title: 'Running ${running.done} of ${running.total}',
                      below: ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: running.total == 0 ? null : running.done / running.total,
                          minHeight: 4,
                        ),
                      ),
                      trailing: TextButton(onPressed: cubit.stopBenchmark, child: const Text('Stop')),
                    )
                  else ...[
                    SettingsRow(
                      leading: const IconTile(Icons.phone_android_rounded),
                      title: 'On this phone',
                      subtitle: widget.hasLocalModel ? null : 'Needs a model on this phone',
                      enabled: widget.hasLocalModel,
                      trailing: Icon(Icons.play_arrow_rounded, color: scheme.primary),
                      onTap: () => cubit.runBenchmark(),
                    ),
                    SettingsRow(
                      leading: const IconTile(Icons.fact_check_outlined),
                      title: 'Accuracy test',
                      subtitle: widget.hasLocalModel
                          ? '${evalSet.length} questions: the guide, plus exam-style math, science, '
                                'geography, language and logic'
                          : 'Needs a model on this phone',
                      enabled: widget.hasLocalModel,
                      trailing: Icon(Icons.play_arrow_rounded, color: scheme.primary),
                      onTap: cubit.runAccuracy,
                    ),
                    for (final p in widget.providers)
                      SettingsRow(
                        leading: GradientAvatar(name: p.displayName, seed: p.nodeId, size: 34),
                        title: 'Via ${p.displayName}',
                        subtitle: '${p.hops + 1} hop${p.hops == 0 ? '' : 's'} · ${p.modelId}',
                        trailing: Icon(Icons.play_arrow_rounded, color: scheme.primary),
                        onTap: () => cubit.runBenchmark(provider: p),
                      ),
                  ],
                  if (s.lastRunTable != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SelectableText(s.lastRunTable!, style: mono),
                          TextButton.icon(
                            onPressed: () => copyWithToast(context, s.lastRunTable!, 'Table'),
                            icon: const Icon(Icons.copy_rounded, size: 18),
                            label: const Text('Copy for README'),
                          ),
                          if (s.lastEvalCsv != null)
                            TextButton.icon(
                              onPressed: () => copyWithToast(context, s.lastEvalCsv!, 'Answers (CSV)'),
                              icon: const Icon(Icons.table_rows_outlined, size: 18),
                              label: const Text('Copy every answer (CSV)'),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
              SettingsGroup(
                header: 'Search test',
                footer: 'Shows similarity scores without the threshold, to calibrate it per language.',
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                    child: TextField(
                      controller: _probe,
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        hintText: 'Type a question',
                        suffixIcon: IconButton(
                          icon: const Icon(Icons.search_rounded),
                          onPressed: () => cubit.probeRetrieval(_probe.text),
                        ),
                      ),
                      onSubmitted: cubit.probeRetrieval,
                    ),
                  ),
                  for (final r in s.probe)
                    SettingsRow(
                      title: r.chunk.label,
                      trailing: Text(r.similarity.toStringAsFixed(3), style: mono),
                    ),
                ],
              ),
              // Benchmark tooling only: in a release build, unticking a
              // neighbour would quietly cut this phone off from the mesh.
              if (!kReleaseMode)
                SettingsGroup(
                  header: 'Debug · mesh topology',
                  footer:
                      'To measure 1/2/3 hops on one desk, untick neighbours so the phones form a line '
                      '(A–B–C–D). Applies to this phone only and resets on restart.',
                  children: [
                    if (s.linkedPeers.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text('No phones in range.', style: TextStyle(color: palette.subtle)),
                      ),
                    for (final id in s.linkedPeers)
                      CheckboxListTile(
                        dense: true,
                        title: Text(id, style: mono),
                        value: s.allowlist == null || s.allowlist!.contains(id),
                        onChanged: (_) => cubit.toggleAllowed(id),
                      ),
                    if (s.allowlist != null) SettingsRow(title: 'Use all neighbours again', onTap: cubit.resetTopology),
                  ],
                ),
            ],
          ),
        );
      },
    );
  }
}
