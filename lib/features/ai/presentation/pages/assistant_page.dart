import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/ui/theme/app_theme.dart';
import '../../../../core/ui/widgets/chat_wallpaper.dart';
import '../../../../core/ui/widgets/common.dart';
import '../../domain/entities/assistant_message.dart';
import '../../domain/entities/provider.dart';
import '../../domain/safety/safety.dart';
import '../cubit/ai_settings_cubit.dart';
import '../cubit/assistant_cubit.dart';
import '../widgets/ai_widgets.dart';
import '../widgets/assistant_mark.dart';

/// The Assistant: its own conversation, separate from human chats, and
/// laid out like one (same wallpaper, bubbles and composer) so it feels
/// like part of the app rather than a bolted-on screen.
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
    'Someone is choking. What do I do?',
    'How do I recognise heat stroke?',
    'Как сохранить заряд телефона в походе?',
    'Ambulans hangi numara?',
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

  Future<void> _confirmRemote(String question, ProviderCapability p) async {
    final cubit = context.read<AssistantCubit>();
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _SendToNearbySheet(question: question, provider: p),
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
        content: const Text('Your questions and answers are deleted from this phone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Clear')),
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
        if (c != null) _confirmRemote(c.question, c.provider);
        if (state.error != null) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(state.error!)));
          context.read<AssistantCubit>().clearError();
        }
      },
      builder: (context, state) {
        final msgs = state.messages;
        return Scaffold(
          appBar: _AssistantAppBar(onClear: msgs.isEmpty ? null : _clear, onSettings: widget.onOpenSettings),
          body: ChatWallpaper(
            child: Column(
              children: [
                Expanded(
                  child: state.loading
                      ? const SizedBox.shrink()
                      : msgs.isEmpty
                      ? _Welcome(examples: _examples, onPick: _send)
                      : ListView.builder(
                          reverse: true,
                          padding: const EdgeInsets.only(top: 12, bottom: 8),
                          itemCount: msgs.length,
                          itemBuilder: (_, i) {
                            final index = msgs.length - 1 - i;
                            final m = msgs[index];
                            final question = index > 0 && msgs[index - 1].isUser ? msgs[index - 1].text : '';
                            return m.isUser
                                ? _QuestionBubble(key: ValueKey(m.id), message: m)
                                : _AnswerBlock(
                                    key: ValueKey(m.id),
                                    message: m,
                                    question: question,
                                    onOpenSource: widget.onOpenSource,
                                    onRetry: question.isEmpty || state.answering ? null : () => _send(question),
                                  );
                          },
                        ),
                ),
                _Composer(
                  controller: _controller,
                  focus: _focus,
                  answering: state.answering,
                  onSend: () => _send(),
                  onStop: context.read<AssistantCubit>().stop,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

// ------------------------------------------------------------------ app bar

class _AssistantAppBar extends StatelessWidget implements PreferredSizeWidget {
  const _AssistantAppBar({required this.onClear, required this.onSettings});
  final VoidCallback? onClear;
  final VoidCallback onSettings;

  @override
  Size get preferredSize => const Size.fromHeight(64);

  @override
  Widget build(BuildContext context) {
    final ai = context.watch<AiSettingsCubit>().state;
    final palette = context.palette;
    final (status, live) = ai.hasLocalModel
        ? ('${ai.selectedModel.displayName} · on this phone', true)
        : ai.settings.useNearbyAi
        ? (ai.providers.isEmpty
              ? ('Looking for phones that share AI', false)
              : ('${ai.providers.length} nearby phone${ai.providers.length == 1 ? '' : 's'} can answer', true))
        : ('Not set up yet', false);
    return AppBar(
      toolbarHeight: 64,
      titleSpacing: 0,
      title: Row(
        children: [
          const AssistantMark(size: 40, flat: true),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Assistant', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                Text(
                  status,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: live ? palette.online : palette.subtle,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      actions: [
        PopupMenuButton<String>(
          tooltip: 'More',
          icon: const Icon(Icons.more_vert_rounded),
          onSelected: (v) => v == 'clear' ? onClear?.call() : onSettings(),
          itemBuilder: (_) => [
            PopupMenuItem(value: 'clear', enabled: onClear != null, child: const Text('Clear conversation')),
            const PopupMenuItem(value: 'settings', child: Text('Assistant settings')),
          ],
        ),
      ],
    );
  }
}

// ------------------------------------------------------------------ welcome

class _Welcome extends StatelessWidget {
  const _Welcome({required this.examples, required this.onPick});
  final List<String> examples;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final subtle = context.palette.subtle;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 40, 20, 20),
      children: [
        const Center(child: AssistantMark(size: 64)),
        const SizedBox(height: 18),
        Text('Ask anything, offline', textAlign: TextAlign.center, style: theme.textTheme.headlineSmall),
        const SizedBox(height: 8),
        Text(
          'Answers come from the model on this phone and the built-in first-aid guide. '
          'No internet involved.',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(color: subtle, height: 1.4),
        ),
        const SizedBox(height: 28),
        Container(
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerLow.withValues(alpha: 0.94),
            borderRadius: BorderRadius.circular(22),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                child: Text(
                  'TRY ASKING',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, letterSpacing: 1.1, color: subtle),
                ),
              ),
              for (final e in examples)
                InkWell(
                  onTap: () => onPick(e),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(e, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
                        ),
                        Icon(Icons.north_east_rounded, size: 18, color: theme.colorScheme.primary),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 6),
            ],
          ),
        ),
      ],
    );
  }
}

// ------------------------------------------------------------------ bubbles

const double _radius = 20;
const double _tail = 6;

BorderRadius _shape({required bool mine}) => BorderRadius.only(
  topLeft: const Radius.circular(_radius),
  topRight: const Radius.circular(_radius),
  bottomLeft: Radius.circular(mine ? _radius : _tail),
  bottomRight: Radius.circular(mine ? _tail : _radius),
);

class _QuestionBubble extends StatelessWidget {
  const _QuestionBubble({super.key, required this.message});
  final AssistantMessage message;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(56, 4, 10, 8),
      child: Align(
        alignment: Alignment.centerRight,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: palette.outgoingBubble,
            borderRadius: _shape(mine: true),
            boxShadow: [
              BoxShadow(color: Colors.black.withValues(alpha: 0.10), blurRadius: 6, offset: const Offset(0, 2)),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 9, 12, 7),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(message.text, style: TextStyle(color: palette.onOutgoing, fontSize: 15.5, height: 1.3)),
                const SizedBox(height: 3),
                Text(
                  formatClock(message.createdAt),
                  style: TextStyle(color: palette.onOutgoing.withValues(alpha: 0.7), fontSize: 11),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AnswerBlock extends StatelessWidget {
  const _AnswerBlock({
    super.key,
    required this.message,
    required this.question,
    required this.onOpenSource,
    required this.onRetry,
  });

  final AssistantMessage message;
  final String question;
  final ValueChanged<SourceRef> onOpenSource;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final m = message;
    final palette = context.palette;
    final scheme = Theme.of(context).colorScheme;
    final subtle = TextStyle(fontSize: 12, color: palette.subtle, height: 1.3);
    final waiting = m.isStreaming && m.text.isEmpty;

    final meta = <String>[
      if (m.servedBy != null) 'via ${m.servedBy}' else 'On this phone',
      if (m.status == AnswerStatus.done && !m.fromKnowledgeBase) 'not from the guide',
      formatClock(m.createdAt),
    ].join(' · ');

    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 28, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (m.emergency) ...[EmergencyCard(kinds: detectEmergency(question)), const SizedBox(height: 6)],
          DecoratedBox(
            decoration: BoxDecoration(
              color: palette.incomingBubble,
              borderRadius: _shape(mine: false),
              boxShadow: [
                BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 6, offset: const Offset(0, 2)),
              ],
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (m.notice != null && m.notice!.startsWith('Switched')) ...[
                    _Notice(icon: Icons.swap_horiz_rounded, text: m.notice!),
                    const SizedBox(height: 8),
                  ],
                  if (waiting)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const TypingDots(),
                        if (m.notice != null && !m.notice!.startsWith('Switched')) ...[
                          const SizedBox(width: 10),
                          Flexible(child: Text(m.notice!, style: subtle)),
                        ],
                      ],
                    ),
                  if (m.text.isNotEmpty)
                    SimpleMarkdown(
                      m.text,
                      selectable: !m.isStreaming,
                      style: TextStyle(color: palette.onIncoming, fontSize: 15.5, height: 1.38),
                    ),
                  if (m.doseWarning) ...[
                    const SizedBox(height: 8),
                    _Notice(
                      icon: Icons.medication_outlined,
                      text: 'Doses are for a doctor or pharmacist to decide.',
                      color: palette.danger,
                    ),
                  ],
                  if (m.status == AnswerStatus.failed) ...[
                    if (m.text.isNotEmpty) const SizedBox(height: 8),
                    Text(
                      m.error ?? 'Something went wrong.',
                      style: TextStyle(fontSize: 13.5, color: scheme.error, fontWeight: FontWeight.w600),
                    ),
                    if (onRetry != null)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          style: TextButton.styleFrom(padding: EdgeInsets.zero, visualDensity: VisualDensity.compact),
                          onPressed: onRetry,
                          child: const Text('Try again'),
                        ),
                      ),
                  ],
                  if (m.sources.isNotEmpty) Citations(sources: m.sources, onOpen: onOpenSource),
                  if (!waiting) ...[
                    const SizedBox(height: 6),
                    Text(
                      m.status == AnswerStatus.stopped ? 'Stopped · ${formatClock(m.createdAt)}' : meta,
                      style: subtle.copyWith(fontSize: 11),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.text, this.color});
  final IconData icon;
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Theme.of(context).colorScheme.primary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(10)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: c),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              text,
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c),
            ),
          ),
        ],
      ),
    );
  }
}

// ----------------------------------------------------------------- composer

class _Composer extends StatefulWidget {
  const _Composer({
    required this.controller,
    required this.focus,
    required this.answering,
    required this.onSend,
    required this.onStop,
  });

  final TextEditingController controller;
  final FocusNode focus;
  final bool answering;
  final VoidCallback onSend;
  final VoidCallback onStop;

  @override
  State<_Composer> createState() => _ComposerState();
}

class _ComposerState extends State<_Composer> {
  bool _hasText = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onText);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onText);
    super.dispose();
  }

  void _onText() {
    final has = widget.controller.text.trim().isNotEmpty;
    if (has != _hasText) setState(() => _hasText = has);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow.withValues(alpha: 0.96),
        border: Border(top: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.3))),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(color: scheme.surfaceContainer, borderRadius: BorderRadius.circular(26)),
                child: TextField(
                  controller: widget.controller,
                  focusNode: widget.focus,
                  minLines: 1,
                  maxLines: 6,
                  maxLength: 1500,
                  textCapitalization: TextCapitalization.sentences,
                  style: const TextStyle(fontSize: 16),
                  onSubmitted: widget.answering ? null : (_) => widget.onSend(),
                  decoration: const InputDecoration(
                    hintText: 'Ask a question',
                    counterText: '',
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: EdgeInsets.symmetric(vertical: 13),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
              child: widget.answering
                  ? _StopButton(key: const ValueKey('stop'), onPressed: widget.onStop)
                  : Opacity(
                      key: const ValueKey('send'),
                      opacity: _hasText ? 1 : 0.4,
                      child: GradientIconButton(
                        icon: Icons.arrow_upward_rounded,
                        onPressed: _hasText ? widget.onSend : null,
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StopButton extends StatelessWidget {
  const _StopButton({super.key, required this.onPressed});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: 'Stop',
      child: Material(
        color: scheme.surfaceContainerHighest,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: () {
            HapticFeedback.selectionClick();
            onPressed();
          },
          child: SizedBox.square(
            dimension: 48,
            child: Center(
              child: Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(color: scheme.onSurface, borderRadius: BorderRadius.circular(3)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ consent

/// "This question will be processed on …": shows exactly what leaves the
/// phone and who receives it before anything is sent.
class _SendToNearbySheet extends StatelessWidget {
  const _SendToNearbySheet({required this.question, required this.provider});
  final String question;
  final ProviderCapability provider;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = context.palette;
    final p = provider;
    final hops = p.hops == 0 ? 'in range' : '${p.hops + 1} hops away';
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Send to a nearby phone?', style: theme.textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(
              'This phone has no model, so the question will be processed on:',
              style: TextStyle(color: palette.subtle, fontSize: 13.5),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                GradientAvatar(name: p.displayName, seed: p.nodeId, size: 44),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              p.displayName,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium,
                            ),
                          ),
                          if (p.isVerifiedContact) ...[
                            const SizedBox(width: 4),
                            Icon(Icons.verified_rounded, size: 17, color: theme.colorScheme.primary),
                          ],
                        ],
                      ),
                      Text(
                        '${p.isVerifiedContact ? 'Verified contact' : 'Unverified'} · $hops',
                        style: TextStyle(fontSize: 12.5, color: palette.subtle),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainer,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'WHAT IS SENT',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1,
                      color: palette.subtle,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(question, maxLines: 4, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15)),
                ],
              ),
            ),
            const SizedBox(height: 12),
            const _Point(Icons.lock_outline_rounded, 'Encrypted end to end. Phones in between can\'t read it.'),
            const _Point(Icons.forum_outlined, 'Your chats and earlier questions stay on this phone.'),
            _Point(Icons.visibility_outlined, '${p.displayName} can read this question. Leave out private details.'),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    ),
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('Cancel'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    ),
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('Send'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Point extends StatelessWidget {
  const _Point(this.icon, this.text);
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 17, color: context.palette.subtle),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: const TextStyle(fontSize: 13.5, height: 1.35))),
      ],
    ),
  );
}
