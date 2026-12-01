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
import '../widgets/assistant_mark.dart';
import '../widgets/settings_group.dart';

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
        final palette = context.palette;
        return Scaffold(
          appBar: AppBar(title: const Text('Assistant')),
          body: ListView(
            padding: const EdgeInsets.only(top: 4, bottom: 32),
            children: [
              _Hero(state: state, onChanged: cubit.setEnabled, onOpen: onOpenAssistant),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 250),
                child: !state.enabled
                    ? const SizedBox(key: ValueKey('off'), width: double.infinity)
                    : Column(
                        key: const ValueKey('on'),
                        children: [
                          if (state.canRunLocally) ...[
                            SettingsGroup(
                              header: 'Model on this phone',
                              footer: _deviceNote(state),
                              children: [
                                for (final m in ModelCatalog.languageModels)
                                  _ModelRow(
                                    spec: m,
                                    state: state.models[m.id] ?? const ModelNotInstalled(),
                                    selected: state.settings.languageModelId == m.id,
                                    recommended: state.suggested?.id == m.id,
                                    tooBig: (state.device?.ramMb ?? 0) > 0 && state.device!.ramMb < m.minRamMb,
                                  ),
                              ],
                            ),
                            SettingsGroup(
                              header: 'Offline guide',
                              footer: 'First aid, emergency numbers, heat and staying connected. '
                                  'With the search model, answers cite these documents.',
                              children: [
                                _ModelRow(
                                  spec: ModelCatalog.embeddingGemma,
                                  state: state.models[ModelCatalog.embeddingGemma.id] ?? const ModelNotInstalled(),
                                  selected: false,
                                  recommended: false,
                                  tooBig: false,
                                  icon: Icons.manage_search_rounded,
                                ),
                                SettingsRow(
                                  leading: const IconTile(Icons.menu_book_rounded),
                                  title: 'Documents',
                                  subtitle: _knowledgeStatus(state.knowledge),
                                  trailing: Icon(Icons.chevron_right_rounded, color: palette.subtle),
                                  onTap: onOpenKnowledge,
                                ),
                              ],
                            ),
                            SettingsGroup(
                              header: 'In chats',
                              footer: 'Runs on this phone only. To save battery, suggestions appear '
                                  'when the model is already loaded or the phone is charging.',
                              children: [
                                SettingsSwitchRow(
                                  leading: const IconTile(Icons.quickreply_outlined),
                                  title: 'Suggested replies',
                                  value: state.settings.smartReplies,
                                  onChanged: state.hasLocalModel ? cubit.setSmartReplies : null,
                                ),
                              ],
                            ),
                          ] else
                            _UnsupportedNote(state: state),
                          SettingsGroup(
                            header: 'Nearby phones',
                            footer: 'Only a question you type here is sent, encrypted, to a phone you '
                                'confirm first. Chats never leave your phone.',
                            children: [
                              SettingsSwitchRow(
                                leading: const IconTile(Icons.travel_explore_rounded),
                                title: 'Ask nearby phones',
                                subtitle: 'When this phone has no model',
                                value: state.settings.useNearbyAi,
                                onChanged: cubit.setUseNearby,
                              ),
                              SettingsSwitchRow(
                                leading: const IconTile(Icons.hub_outlined),
                                title: 'Share my model',
                                subtitle: state.hasLocalModel
                                    ? 'Answer nearby questions. Pauses below 20 % battery.'
                                    : 'Needs a model on this phone',
                                value: state.settings.shareMyAi && state.hasLocalModel,
                                onChanged: state.hasLocalModel ? cubit.setShare : null,
                              ),
                              if (state.settings.useNearbyAi)
                                for (final p in state.providers) _ProviderRow(p),
                            ],
                          ),
                          SettingsGroup(
                            children: [
                              SettingsRow(
                                leading: const IconTile(Icons.insights_rounded),
                                title: 'Performance',
                                subtitle: 'Speed, battery and benchmark',
                                trailing: Icon(Icons.chevron_right_rounded, color: palette.subtle),
                                onTap: onOpenDebug,
                              ),
                            ],
                          ),
                        ],
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  static String? _deviceNote(AiSettingsState s) {
    final d = s.device;
    if (d == null || d.ramMb <= 0) return null;
    final gb = (d.ramMb / 1024).toStringAsFixed(1);
    final rec = s.suggested;
    return rec == null ? null : '$gb GB of memory · ${rec.displayName} fits this phone best.';
  }

  static String _knowledgeStatus(KnowledgeState k) => switch (k.status) {
        KnowledgeIndexStatus.noEmbedder => '${k.docs.length} documents · add the search model to use them',
        KnowledgeIndexStatus.indexing => 'Preparing… ${(k.progress * 100).round()} %',
        KnowledgeIndexStatus.ready => '${k.docs.length} documents · ready',
        KnowledgeIndexStatus.failed => k.error ?? 'Could not prepare the documents',
      };
}

class _Hero extends StatelessWidget {
  const _Hero({required this.state, required this.onChanged, required this.onOpen});
  final AiSettingsState state;
  final ValueChanged<bool> onChanged;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
      child: Material(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(24),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 18, 14, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const AssistantMark(size: 48),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Offline assistant', style: theme.textTheme.titleMedium),
                        const SizedBox(height: 2),
                        Text('Works without internet', style: TextStyle(fontSize: 13, color: palette.subtle)),
                      ],
                    ),
                  ),
                  Switch(value: state.enabled, onChanged: onChanged),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.lock_outline_rounded, size: 16, color: palette.subtle),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Runs on your phone. Mesh Chat has no internet access, so nothing you '
                      'ask can be uploaded.',
                      style: TextStyle(fontSize: 13, height: 1.35, color: palette.subtle),
                    ),
                  ),
                ],
              ),
              if (state.assistantAvailable) ...[
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonal(
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                    onPressed: onOpen,
                    child: const Text('Open the assistant'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _UnsupportedNote extends StatelessWidget {
  const _UnsupportedNote({required this.state});
  final AiSettingsState state;

  @override
  Widget build(BuildContext context) => SettingsGroup(
        children: [
          SettingsRow(
            leading: IconTile(Icons.phone_android_rounded, color: Theme.of(context).colorScheme.tertiary),
            title: 'This phone can\'t run a model',
            subtitle: describeSupport(state.support),
          ),
        ],
      );
}

class _ModelRow extends StatelessWidget {
  const _ModelRow({
    required this.spec,
    required this.state,
    required this.selected,
    required this.recommended,
    required this.tooBig,
    this.icon,
  });

  final AiModelSpec spec;
  final ModelInstallState state;
  final bool selected;
  final bool recommended;
  final bool tooBig;
  final IconData? icon;

  bool get _isLanguageModel => spec.role == AiModelRole.languageModel;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<AiSettingsCubit>();
    final palette = context.palette;
    final scheme = Theme.of(context).colorScheme;
    final size = formatBytes(spec.sizeBytes);

    final (String subtitle, Widget? trailing, VoidCallback? onTap, Widget? below) = switch (state) {
      ModelInstalled() => (
          _isLanguageModel ? (selected ? 'In use · $size' : 'Ready · $size') : 'Ready · $size',
          _isLanguageModel
              ? Icon(
                  selected ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded,
                  color: selected ? scheme.primary : palette.subtle,
                )
              : null,
          () => _InstalledSheet.show(context, spec, selectable: _isLanguageModel && !selected),
          null,
        ),
      ModelImporting(:final progress) => (
          'Checking the file… ${(progress * 100).round()} %',
          IconButton(
            tooltip: 'Cancel',
            icon: const Icon(Icons.close_rounded),
            onPressed: () => cubit.cancelImport(spec),
          ),
          null,
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(value: progress, minHeight: 4),
          ),
        ),
      ModelVerifying() => (
          'Verifying…',
          const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
          null,
          null,
        ),
      ModelImportFailed(:final message) => (
          message,
          TextButton(onPressed: () => _GetModelSheet.show(context, spec), child: const Text('Retry')),
          () => _GetModelSheet.show(context, spec),
          null,
        ),
      ModelNotInstalled() => (
          '${spec.description.split('.').first} · $size',
          TextButton(onPressed: () => _GetModelSheet.show(context, spec), child: const Text('Add')),
          () => _GetModelSheet.show(context, spec),
          null,
        ),
    };

    return SettingsRow(
      leading: IconTile(icon ?? Icons.memory_rounded, color: state is ModelInstalled ? scheme.primary : palette.subtle),
      title: spec.displayName,
      subtitle: tooBig && state is! ModelInstalled ? 'Needs more memory than this phone has · $size' : subtitle,
      trailing: trailing,
      onTap: onTap,
      below: below ?? (recommended && state is ModelNotInstalled ? const _Recommended() : null),
    );
  }
}

class _Recommended extends StatelessWidget {
  const _Recommended();

  @override
  Widget build(BuildContext context) => StatusDot('Recommended for this phone', color: context.palette.online);
}

/// How to get a model: the app can't download (no internet permission), so
/// the user downloads in a browser and imports the file.
class _GetModelSheet extends StatelessWidget {
  const _GetModelSheet(this.spec);
  final AiModelSpec spec;

  static Future<void> show(BuildContext context, AiModelSpec spec) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => BlocProvider.value(value: context.read<AiSettingsCubit>(), child: _GetModelSheet(spec)),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = context.palette;
    Widget step(int n, String title, String body, {Widget? action}) => Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 26,
                height: 26,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: theme.colorScheme.primary.withValues(alpha: 0.12), shape: BoxShape.circle),
                child: Text('$n', style: TextStyle(fontWeight: FontWeight.w800, color: theme.colorScheme.primary)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                    const SizedBox(height: 2),
                    Text(body, style: TextStyle(color: palette.subtle, fontSize: 13.5, height: 1.35)),
                    ?action,
                  ],
                ),
              ),
            ],
          ),
        );
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Add ${spec.displayName}', style: theme.textTheme.titleLarge),
            const SizedBox(height: 4),
            Text('${formatBytes(spec.sizeBytes)} · download it once, while you have Wi-Fi.',
                style: TextStyle(color: palette.subtle)),
            const SizedBox(height: 20),
            step(
              1,
              'Download in your browser',
              spec.gated
                  ? 'Open the link, sign in to Hugging Face and accept the Gemma licence, then download '
                      '${spec.fileName}.'
                  : 'Open the link and download ${spec.fileName}.',
              action: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: OutlinedButton.icon(
                  onPressed: () => copyWithToast(context, spec.downloadUrl, 'Download link'),
                  icon: const Icon(Icons.link_rounded, size: 18),
                  label: const Text('Copy download link'),
                ),
              ),
            ),
            step(
              2,
              'Import the file',
              'The file is checked before use (size and SHA-256), so a wrong or damaged download '
                  'is rejected.',
            ),
            const SizedBox(height: 4),
            SizedBox(
              width: double.infinity,
              child: GradientButton(
                label: 'Choose file',
                icon: Icons.folder_open_rounded,
                onPressed: () {
                  final cubit = context.read<AiSettingsCubit>();
                  Navigator.pop(context);
                  cubit.importModel(spec);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Use or delete an installed model.
class _InstalledSheet extends StatelessWidget {
  const _InstalledSheet(this.spec, {required this.selectable});
  final AiModelSpec spec;
  final bool selectable;

  static Future<void> show(BuildContext context, AiModelSpec spec, {required bool selectable}) =>
      showModalBottomSheet<void>(
        context: context,
        builder: (_) => BlocProvider.value(
          value: context.read<AiSettingsCubit>(),
          child: _InstalledSheet(spec, selectable: selectable),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<AiSettingsCubit>();
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(spec.displayName, style: theme.textTheme.titleLarge),
            const SizedBox(height: 4),
            Text('${spec.description} Verified · ${formatBytes(spec.sizeBytes)}.',
                style: TextStyle(color: context.palette.subtle, height: 1.35)),
            const SizedBox(height: 16),
            if (selectable)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.check_circle_outline_rounded),
                title: const Text('Use this model'),
                onTap: () {
                  Navigator.pop(context);
                  cubit.selectModel(spec);
                },
              ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.delete_outline_rounded, color: theme.colorScheme.error),
              title: Text('Delete from this phone', style: TextStyle(color: theme.colorScheme.error)),
              subtitle: Text('Frees ${formatBytes(spec.sizeBytes)}'),
              onTap: () {
                Navigator.pop(context);
                cubit.deleteModel(spec);
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _ProviderRow extends StatelessWidget {
  const _ProviderRow(this.p);
  final ProviderCapability p;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final battery = p.batteryPercent == null ? null : '${p.batteryPercent} %${p.isCharging ? ' charging' : ''}';
    return SettingsRow(
      leading: GradientAvatar(name: p.displayName, seed: p.nodeId, size: 34),
      title: p.displayName,
      subtitle: [
        p.hops == 0 ? 'In range' : '${p.hops + 1} hops',
        ?battery,
        if (p.queueLength > 0) '${p.queueLength} waiting',
      ].join(' · '),
      trailing: p.accepting
          ? StatusDot('Available', color: palette.online)
          : StatusDot('Busy', color: palette.subtle),
    );
  }
}
