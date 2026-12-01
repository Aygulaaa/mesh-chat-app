import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/ui/theme/app_theme.dart';
import '../../../../core/ui/widgets/common.dart';
import '../../domain/entities/assistant_message.dart';
import '../../domain/entities/provider.dart';
import '../cubit/assistant_cubit.dart';
import '../widgets/ai_widgets.dart';

/// The AI Assistant: its own conversation, separate from human chats.
class AssistantPage extends StatefulWidget {
  const AssistantPage({super.key, required this.onOpenSource, required this.onOpenSettings});

  final ValueChanged<SourceRef> onOpenSource;
  final VoidCallback onOpenSettings;

  @override
  State<AssistantPage> createState() => _AssistantPageState();
}

class _AssistantPageState extends State<AssistantPage> {
  final _controller = TextEditingController();
  final _focus = FocusNode();

  static const _examples = [
    'Someone is choking — what do I do?',
    'How do I recognize heat stroke?',
    'Как сохранить заряд телефона в походе?',
    'Ambulans numarası nedir?',
  ];

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _send([String? text]) async {
    final q = text ?? _controller.text;
    if (q.trim().isEmpty) return;
    _controller.clear();
    await context.read<AssistantCubit>().send(q);
  }

  Future<void> _confirmRemote(ProviderCapability p) async {
    final cubit = context.read<AssistantCubit>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.devices_other_rounded),
        title: const Text('Ask a nearby phone?'),
        content: Text(
          'This question will be processed on ${p.displayName} '
          '(${p.hops == 0 ? 'direct' : '${p.hops + 1} hops'}, '
          '${p.isVerifiedContact ? 'verified contact' : 'unverified'}).\n\n'
          'Only this question is sent, end-to-end encrypted. Your chats and earlier '
          'questions are never sent. Don\'t include private information.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Send')),
        ],
      ),
    );
    if (ok == true) {
      await cubit.confirmRemote();
    } else {
      cubit.declineRemote();
    }
  }

  Future<void> _clear() async {
    final cubit = context.read<AssistantCubit>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear the conversation?'),
        content: const Text('The AI Assistant history on this phone will be deleted.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Clear')),
        ],
      ),
    );
    if (ok == true) await cubit.clear();
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<AssistantCubit, AssistantState>(
      listenWhen: (a, b) => a.confirm != b.confirm || (b.error != null && a.error != b.error),
      listener: (context, state) {
        final c = state.confirm;
        if (c != null) _confirmRemote(c.provider);
        if (state.error != null) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(state.error!)));
          context.read<AssistantCubit>().clearError();
        }
      },
      builder: (context, state) {
        return Scaffold(
          appBar: AppBar(
            title: const Row(
              children: [
                Icon(Icons.auto_awesome_rounded),
                SizedBox(width: 10),
                Text('AI Assistant'),
              ],
            ),
            actions: [
              IconButton(
                tooltip: 'Clear history',
                icon: const Icon(Icons.delete_sweep_rounded),
                onPressed: state.messages.isEmpty ? null : _clear,
              ),
              IconButton(
                tooltip: 'AI settings',
                icon: const Icon(Icons.tune_rounded),
                onPressed: widget.onOpenSettings,
              ),
            ],
          ),
          body: Column(
            children: [
              Expanded(
                child: state.loading
                    ? const Center(child: CircularProgressIndicator())
                    : state.messages.isEmpty
                        ? _Empty(examples: _examples, onPick: _send)
                        : ListView.builder(
                            reverse: true,
                            padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                            itemCount: state.messages.length,
                            itemBuilder: (_, i) {
                              final m = state.messages[state.messages.length - 1 - i];
                              return _Bubble(
                                key: ValueKey(m.id),
                                message: m,
                                onOpenSource: widget.onOpenSource,
                              );
                            },
                          ),
              ),
              _Input(
                controller: _controller,
                focus: _focus,
                answering: state.answering,
                onSend: _send,
                onStop: context.read<AssistantCubit>().stop,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.examples, required this.onPick});
  final List<String> examples;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        const SizedBox(height: 24),
        Icon(Icons.auto_awesome_rounded, size: 56, color: theme.colorScheme.primary),
        const SizedBox(height: 12),
        Text('Ask anything, offline', textAlign: TextAlign.center, style: theme.textTheme.titleLarge),
        const SizedBox(height: 8),
        Text(
          'Answers come from the AI on this phone (or a nearby phone you choose) and '
          'the offline first-aid knowledge base. In an emergency, call 003 first.',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(color: context.palette.subtle),
        ),
        const SizedBox(height: 20),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final e in examples) ActionChip(label: Text(e), onPressed: () => onPick(e)),
          ],
        ),
      ],
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({super.key, required this.message, required this.onOpenSource});
  final AssistantMessage message;
  final ValueChanged<SourceRef> onOpenSource;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final scheme = Theme.of(context).colorScheme;
    final m = message;
    if (m.isUser) {
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.8),
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            gradient: palette.outgoingBubble,
            borderRadius: BorderRadius.circular(18),
          ),
          child: SelectableText(m.text, style: TextStyle(color: palette.onOutgoing, fontSize: 15.5)),
        ),
      );
    }

    final subtle = TextStyle(fontSize: 12.5, color: palette.subtle);
    final waiting = m.isStreaming && m.text.isEmpty;
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.92),
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
        decoration: BoxDecoration(
          color: palette.incomingBubble,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (m.emergency) const EmergencyBanner(),
            if (m.servedBy != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.hub_rounded, size: 14, color: palette.subtle),
                    const SizedBox(width: 4),
                    Text('via ${m.servedBy}', style: subtle),
                  ],
                ),
              ),
            if (m.notice != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (m.isStreaming) ...[
                      const SizedBox.square(dimension: 12, child: CircularProgressIndicator(strokeWidth: 2)),
                      const SizedBox(width: 6),
                    ],
                    Flexible(child: Text(m.notice!, style: subtle.copyWith(fontStyle: FontStyle.italic))),
                  ],
                ),
              ),
            if (waiting && m.notice == null)
              const SizedBox(
                width: 36,
                child: LinearProgressIndicator(minHeight: 3),
              ),
            if (m.text.isNotEmpty)
              SimpleMarkdown(m.text, style: TextStyle(color: palette.onIncoming, fontSize: 15.5, height: 1.35)),
            if (m.doseWarning)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('⚠ Medication doses: ask a doctor or pharmacist.',
                    style: subtle.copyWith(color: palette.danger, fontWeight: FontWeight.w700)),
              ),
            if (m.status == AnswerStatus.done && !m.fromKnowledgeBase)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('Not from the offline knowledge base', style: subtle),
              ),
            if (m.sources.isNotEmpty) SourceChips(sources: m.sources, onOpen: onOpenSource),
            if (m.status == AnswerStatus.stopped)
              Padding(padding: const EdgeInsets.only(top: 6), child: Text('Stopped', style: subtle)),
            if (m.status == AnswerStatus.failed)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(m.error ?? 'Something went wrong',
                    style: subtle.copyWith(color: scheme.error, fontWeight: FontWeight.w600)),
              ),
          ],
        ),
      ),
    );
  }
}

class _Input extends StatelessWidget {
  const _Input({
    required this.controller,
    required this.focus,
    required this.answering,
    required this.onSend,
    required this.onStop,
  });

  final TextEditingController controller;
  final FocusNode focus;
  final bool answering;
  final ValueChanged<String?> onSend;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(top: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.3))),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: controller,
                focusNode: focus,
                minLines: 1,
                maxLines: 5,
                textInputAction: TextInputAction.send,
                onSubmitted: answering ? null : (_) => onSend(null),
                decoration: const InputDecoration(
                  hintText: 'Ask the assistant…',
                  border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(24))),
                  contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            answering
                ? IconButton.filledTonal(
                    tooltip: 'Stop',
                    icon: const Icon(Icons.stop_rounded),
                    onPressed: onStop,
                  )
                : GradientIconButton(
                    icon: Icons.arrow_upward_rounded,
                    onPressed: () => onSend(null),
                  ),
          ],
        ),
      ),
    );
  }
}
