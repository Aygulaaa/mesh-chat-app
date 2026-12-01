import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/ui/theme/app_theme.dart';
import '../../../../core/ui/widgets/common.dart';
import '../../domain/entities/ai_model_spec.dart';
import '../../domain/entities/knowledge.dart';
import '../../domain/entities/provider.dart';
import '../../domain/model_catalog.dart';
import '../cubit/ai_settings_cubit.dart';
import '../widgets/ai_widgets.dart';

class AiSettingsPage extends StatelessWidget {
  const AiSettingsPage({
    super.key,
    required this.onOpenKnowledge,
    required this.onOpenDebug,
    required this.onOpenAssistant,
  });

  final VoidCallback onOpenKnowledge;
  final VoidCallback onOpenDebug;
  final VoidCallback onOpenAssistant;

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<AiSettingsCubit, AiSettingsState>(
      listenWhen: (a, b) => b.message != null && a.message != b.message,
      listener: (context, state) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(state.message!)));
        context.read<AiSettingsCubit>().clearMessage();
      },
      builder: (context, state) {
        final cubit = context.read<AiSettingsCubit>();
        return Scaffold(
          appBar: AppBar(title: const Text('AI assistant')),
          body: ListView(
            padding: const EdgeInsets.only(bottom: 32),
            children: [
              _MasterSwitch(enabled: state.enabled, onChanged: cubit.setEnabled),
              if (state.enabled) ...[
                if (state.assistantAvailable)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: GradientButton(
                      label: 'Open the AI Assistant',
                      icon: Icons.auto_awesome_rounded,
                      onPressed: onOpenAssistant,
                    ),
                  ),
                _DeviceCard(state: state),
                if (state.canRunLocally) ...[
                  const SectionTitle('AI model on this phone'),
                  for (final m in ModelCatalog.languageModels)
                    _ModelTile(
                      spec: m,
                      state: state.models[m.id] ?? const ModelNotInstalled(),
                      selected: state.settings.languageModelId == m.id,
                      suggested: state.suggested?.id == m.id,
                      ramMb: state.device?.ramMb ?? 0,
                      onSelect: () => cubit.selectModel(m),
                    ),
                  const SectionTitle('Offline knowledge base'),
                  _ModelTile(
                    spec: ModelCatalog.embeddingGemma,
                    state: state.models[ModelCatalog.embeddingGemma.id] ?? const ModelNotInstalled(),
                    selected: false,
                    suggested: false,
                    ramMb: state.device?.ramMb ?? 0,
                  ),
                  _KnowledgeTile(knowledge: state.knowledge, onTap: onOpenKnowledge),
                  const SectionTitle('In chats'),
                  SwitchListTile(
                    secondary: const Icon(Icons.quickreply_rounded),
                    title: const Text('Smart replies'),
                    subtitle: const Text('Three suggested replies above the message box. Runs on this phone only.'),
                    value: state.settings.smartReplies,
                    onChanged: state.hasLocalModel ? cubit.setSmartReplies : null,
                  ),
                ],
                const SectionTitle('Nearby phones'),
                SwitchListTile(
                  secondary: const Icon(Icons.travel_explore_rounded),
                  title: const Text('Use AI from nearby phones'),
                  subtitle: const Text(
                    'When this phone has no model, a question you type in the AI Assistant can be '
                    'answered by a nearby phone you confirm. Never your chats.',
                  ),
                  value: state.settings.useNearbyAi,
                  onChanged: cubit.setUseNearby,
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.share_rounded),
                  title: const Text('Share my AI with nearby devices'),
                  subtitle: Text(
                    state.hasLocalModel
                        ? 'Answer questions from nearby phones with your model. Uses battery; '
                            'questions are not stored. You can switch this off at any time.'
                        : 'Import a model first.',
                  ),
                  value: state.settings.shareMyAi && state.hasLocalModel,
                  onChanged: state.hasLocalModel ? cubit.setShare : null,
                ),
                if (state.settings.useNearbyAi) _NearbyList(providers: state.providers),
                const SectionTitle('Measurements'),
                ListTile(
                  leading: const Icon(Icons.speed_rounded),
                  title: const Text('Metrics & benchmark'),
                  subtitle: const Text('Latency, tokens/s, failovers, battery. Export as CSV.'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: onOpenDebug,
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _MasterSwitch extends StatelessWidget {
  const _MasterSwitch({required this.enabled, required this.onChanged});
  final bool enabled;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          Icon(Icons.auto_awesome_rounded, color: theme.colorScheme.primary, size: 32),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Offline AI assistant', style: theme.textTheme.titleMedium),
                const SizedBox(height: 4),
                Text(
                  'Runs on your phone, no internet. Nothing is uploaded anywhere.',
                  style: theme.textTheme.bodySmall?.copyWith(color: context.palette.subtle),
                ),
              ],
            ),
          ),
          Switch(value: enabled, onChanged: onChanged),
        ],
      ),
    );
  }
}

class _DeviceCard extends StatelessWidget {
  const _DeviceCard({required this.state});
  final AiSettingsState state;

  @override
  Widget build(BuildContext context) {
    final d = state.device;
    if (d == null) return const SizedBox.shrink();
    final ok = state.canRunLocally;
    final suggested = state.suggested;
    final text = ok
        ? (suggested == ModelCatalog.gemma3Small
            ? 'This phone has ${(d.ramMb / 1024).toStringAsFixed(1)} GB RAM: '
                '${suggested!.displayName} is recommended, or use AI from a nearby phone.'
            : 'This phone can run the AI model (${(d.ramMb / 1024).toStringAsFixed(1)} GB RAM).')
        : describeSupport(state.support);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Row(
        children: [
          Icon(ok ? Icons.check_circle_rounded : Icons.info_rounded,
              size: 18, color: ok ? context.palette.online : Theme.of(context).colorScheme.tertiary),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 13))),
        ],
      ),
    );
  }
}

class _ModelTile extends StatelessWidget {
  const _ModelTile({
    required this.spec,
    required this.state,
    required this.selected,
    required this.suggested,
    required this.ramMb,
    this.onSelect,
  });

  final AiModelSpec spec;
  final ModelInstallState state;
  final bool selected;
  final bool suggested;
  final int ramMb;
  final VoidCallback? onSelect;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<AiSettingsCubit>();
    final theme = Theme.of(context);
    final installed = state is ModelInstalled;
    final tooBig = ramMb > 0 && ramMb < spec.minRamMb;
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      elevation: 0,
      color: theme.colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: selected && installed
            ? BorderSide(color: theme.colorScheme.primary, width: 1.5)
            : BorderSide.none,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (onSelect != null)
                  IconButton(
                    tooltip: 'Use this model',
                    color: theme.colorScheme.primary,
                    icon: Icon(selected
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_unchecked_rounded),
                    onPressed: installed ? onSelect : null,
                  ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(spec.displayName, style: theme.textTheme.titleSmall),
                          Text(formatBytes(spec.sizeBytes),
                              style: TextStyle(fontSize: 12, color: context.palette.subtle)),
                          if (suggested) const _Badge('Recommended'),
                          if (tooBig) const _Badge('Needs more RAM'),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(spec.description, style: TextStyle(fontSize: 12.5, color: context.palette.subtle)),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            switch (state) {
              ModelImporting(:final progress) => Row(
                  children: [
                    Expanded(child: LinearProgressIndicator(value: progress)),
                    const SizedBox(width: 8),
                    Text('Checking ${(progress * 100).round()}%', style: const TextStyle(fontSize: 12)),
                    TextButton(onPressed: () => cubit.cancelImport(spec), child: const Text('Cancel')),
                  ],
                ),
              ModelVerifying() => const Row(
                  children: [
                    SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                    SizedBox(width: 8),
                    Text('Verifying…'),
                  ],
                ),
              ModelInstalled() => Row(
                  children: [
                    Icon(Icons.check_circle_rounded, size: 18, color: context.palette.online),
                    const SizedBox(width: 6),
                    const Expanded(child: Text('Installed and verified')),
                    TextButton.icon(
                      onPressed: () => _confirmDelete(context),
                      icon: const Icon(Icons.delete_outline_rounded, size: 18),
                      label: const Text('Delete'),
                    ),
                  ],
                ),
              ModelNotInstalled() || ModelImportFailed() => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (state case ModelImportFailed(:final message))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(message, style: TextStyle(color: theme.colorScheme.error, fontSize: 12.5)),
                      ),
                    Wrap(
                      spacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: () => _showHowTo(context),
                          icon: const Icon(Icons.download_rounded, size: 18),
                          label: Text('Get it (${formatBytes(spec.sizeBytes)})'),
                        ),
                        FilledButton.tonalIcon(
                          onPressed: () => cubit.importModel(spec),
                          icon: const Icon(Icons.file_open_rounded, size: 18),
                          label: Text(state is ModelImportFailed ? 'Retry import' : 'Import file'),
                        ),
                      ],
                    ),
                  ],
                ),
            },
          ],
        ),
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context) async {
    final cubit = context.read<AiSettingsCubit>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete ${spec.displayName}?'),
        content: Text('Frees ${formatBytes(spec.sizeBytes)}. You can import it again later.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok == true) await cubit.deleteModel(spec);
  }

  /// The app has no internet access: the user downloads the file in a
  /// browser (on a phone or a computer) and imports it here.
  void _showHowTo(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Get ${spec.displayName}', style: Theme.of(ctx).textTheme.titleLarge),
              const SizedBox(height: 8),
              const Text(
                'Mesh Chat never connects to the internet, so the model is downloaded with your browser '
                'and then imported. Do it while you still have Wi-Fi — ideally before a trip.',
              ),
              const SizedBox(height: 12),
              Text('1. Open this link in a browser${spec.gated ? ', sign in to Hugging Face and accept the Gemma license' : ''}:'),
              const SizedBox(height: 6),
              SelectableText(spec.downloadUrl, style: const TextStyle(fontSize: 12, fontFamily: 'monospace')),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () => copyWithToast(ctx, spec.downloadUrl, 'Link'),
                  icon: const Icon(Icons.copy_rounded, size: 18),
                  label: const Text('Copy link'),
                ),
              ),
              Text('2. Download ${spec.fileName} (${formatBytes(spec.sizeBytes)}). '
                  'Mobile data? Use Wi-Fi if you can.'),
              const SizedBox(height: 6),
              const Text('3. Come back here and tap "Import file". The file is checked '
                  '(size and SHA-256) before it is used.'),
              if (spec.gated) ...[
                const SizedBox(height: 10),
                Text('License page: ${spec.modelPageUrl}',
                    style: TextStyle(fontSize: 12, color: context.palette.subtle)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.primaryContainer,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(text, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
      );
}

class _KnowledgeTile extends StatelessWidget {
  const _KnowledgeTile({required this.knowledge, required this.onTap});
  final KnowledgeState knowledge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final status = switch (knowledge.status) {
      KnowledgeIndexStatus.noEmbedder => 'Search is off until the knowledge base model is imported',
      KnowledgeIndexStatus.indexing => 'Indexing… ${(knowledge.progress * 100).round()}%',
      KnowledgeIndexStatus.ready => 'Ready',
      KnowledgeIndexStatus.failed => knowledge.error ?? 'Indexing failed',
    };
    return ListTile(
      leading: const Icon(Icons.menu_book_rounded),
      title: Text('Knowledge base · ${knowledge.docs.length} documents'),
      subtitle: Text(status),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: onTap,
    );
  }
}

class _NearbyList extends StatelessWidget {
  const _NearbyList({required this.providers});
  final List<ProviderCapability> providers;

  @override
  Widget build(BuildContext context) {
    if (providers.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(72, 0, 16, 8),
        child: Text('No nearby phone shares its AI right now.',
            style: TextStyle(fontSize: 13, color: context.palette.subtle)),
      );
    }
    return Column(
      children: [
        for (final p in providers)
          ListTile(
            dense: true,
            leading: GradientAvatar(name: p.displayName, seed: p.nodeId, size: 34),
            title: Text(p.displayName),
            subtitle: Text(
              '${p.modelId} · ${p.hops == 0 ? 'direct' : '${p.hops + 1} hops'} · '
              '${p.batteryPercent == null ? '?' : '${p.batteryPercent}%'}${p.isCharging ? ' ⚡' : ''} · '
              'queue ${p.queueLength}/${p.queueCapacity}',
            ),
            trailing: p.accepting
                ? Icon(Icons.check_circle_rounded, color: context.palette.online, size: 18)
                : const Icon(Icons.pause_circle_rounded, size: 18),
          ),
      ],
    );
  }
}
