import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/ui/theme/app_theme.dart';
import '../../domain/entities/transcript.dart';
import '../cubit/chat_ai_cubits.dart';
import 'ai_widgets.dart';

/// App-bar button in a chat: "What did I miss?". A badge shows how many
/// messages arrived while the chat was closed.
class CatchUpButton extends StatelessWidget {
  const CatchUpButton({
    super.key,
    required this.unread,
    required this.recent,
    required this.createCubit,
  });

  final List<TranscriptLine> unread;
  final List<TranscriptLine> recent;
  final CatchUpCubit Function() createCubit;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: 'What did I miss?',
      icon: Badge(
        isLabelVisible: unread.isNotEmpty,
        label: Text(unread.length > 99 ? '99+' : '${unread.length}'),
        child: const Icon(Icons.summarize_outlined),
      ),
      onPressed: recent.isEmpty
          ? null
          : () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                builder: (_) => BlocProvider(
                  create: (_) => createCubit()..summarize(unread: unread, recent: recent),
                  child: const _CatchUpSheet(),
                ),
              ),
    );
  }
}

class _CatchUpSheet extends StatelessWidget {
  const _CatchUpSheet();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = context.palette;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.75),
        child: BlocBuilder<CatchUpCubit, CatchUpState>(
          builder: (context, s) {
            final (title, meta) = switch (s) {
              CatchUpDone(:final messageCount, :final unreadOnly) => (
                  unreadOnly ? 'While you were away' : 'Recap',
                  unreadOnly ? '$messageCount new messages' : 'Last $messageCount messages · nothing unread',
                ),
              CatchUpWorking(:final messageCount) => ('Catching up', 'Reading $messageCount messages'),
              _ => ('Catching up', ''),
            };
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: theme.textTheme.titleLarge),
                  const SizedBox(height: 2),
                  Text(
                    meta.isEmpty ? 'Summarised on this phone' : '$meta · summarised on this phone',
                    style: TextStyle(fontSize: 13, color: palette.subtle),
                  ),
                  const SizedBox(height: 18),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 250),
                    child: switch (s) {
                      CatchUpIdle() => const SizedBox.shrink(),
                      CatchUpWorking() => Column(
                          key: const ValueKey('working'),
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const _Skeleton(),
                            const SizedBox(height: 8),
                            TextButton(
                              style: TextButton.styleFrom(padding: EdgeInsets.zero),
                              onPressed: context.read<CatchUpCubit>().cancel,
                              child: const Text('Cancel'),
                            ),
                          ],
                        ),
                      CatchUpDone(:final summary) => SimpleMarkdown(
                          key: const ValueKey('done'),
                          summary,
                          style: theme.textTheme.bodyLarge?.copyWith(height: 1.5),
                        ),
                      CatchUpFailed(:final message) => Text(
                          key: const ValueKey('failed'),
                          message,
                          style: TextStyle(color: theme.colorScheme.error),
                        ),
                    },
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Placeholder lines that breathe while the summary is being written.
class _Skeleton extends StatefulWidget {
  const _Skeleton();

  @override
  State<_Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<_Skeleton> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context).colorScheme.surfaceContainerHighest;
    return FadeTransition(
      opacity: Tween<double>(begin: 0.45, end: 1).animate(_c),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final w in const [1.0, 0.92, 0.97, 0.6])
            FractionallySizedBox(
              widthFactor: w,
              child: Container(
                height: 14,
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(color: base, borderRadius: BorderRadius.circular(7)),
              ),
            ),
        ],
      ),
    );
  }
}

/// Suggested replies above the message box. Tapping one sends it.
class SmartReplyBar extends StatelessWidget {
  const SmartReplyBar({super.key, required this.onSend});
  final Future<bool> Function(String text) onSend;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return BlocBuilder<SmartRepliesCubit, SmartRepliesState>(
      builder: (context, s) {
        return AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          alignment: Alignment.bottomCenter,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            child: s.replies.isEmpty
                ? const SizedBox(key: ValueKey('none'), width: double.infinity)
                : SizedBox(
                    key: ValueKey(s.forMessageKey),
                    height: 48,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
                      itemCount: s.replies.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (_, i) => Material(
                        color: scheme.surfaceContainerLow,
                        shape: StadiumBorder(side: BorderSide(color: scheme.primary.withValues(alpha: 0.35))),
                        child: InkWell(
                          customBorder: const StadiumBorder(),
                          onTap: () {
                            HapticFeedback.selectionClick();
                            context.read<SmartRepliesCubit>().dismiss();
                            onSend(s.replies[i]);
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Center(
                              child: Text(
                                s.replies[i],
                                style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w600, fontSize: 14),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
          ),
        );
      },
    );
  }
}
