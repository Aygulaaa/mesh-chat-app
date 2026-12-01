import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/ui/theme/app_theme.dart';
import '../../domain/entities/transcript.dart';
import '../cubit/chat_ai_cubits.dart';
import 'ai_widgets.dart';

/// App-bar button in a chat: "What did I miss?".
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
    final badge = unread.isNotEmpty;
    return IconButton(
      tooltip: 'What did I miss?',
      icon: Badge(
        isLabelVisible: badge,
        label: Text('${unread.length}'),
        child: const Icon(Icons.summarize_rounded),
      ),
      onPressed: () => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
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
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: BlocBuilder<CatchUpCubit, CatchUpState>(
            builder: (context, s) => SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.summarize_rounded, color: theme.colorScheme.primary),
                      const SizedBox(width: 10),
                      Text('What did I miss?', style: theme.textTheme.titleLarge),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text('Summarized on this phone. Your messages never leave it.',
                      style: TextStyle(fontSize: 12.5, color: context.palette.subtle)),
                  const SizedBox(height: 16),
                  switch (s) {
                    CatchUpIdle() => const SizedBox.shrink(),
                    CatchUpWorking(:final progress, :final messageCount) => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          LinearProgressIndicator(value: progress == 0 ? null : progress),
                          const SizedBox(height: 8),
                          Text('Reading $messageCount messages…'),
                          TextButton(
                            onPressed: context.read<CatchUpCubit>().cancel,
                            child: const Text('Cancel'),
                          ),
                        ],
                      ),
                    CatchUpDone(:final summary, :final messageCount, :final unreadOnly) => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            unreadOnly
                                ? '$messageCount unread messages'
                                : 'No unread messages — recap of the last $messageCount',
                            style: TextStyle(fontSize: 12.5, color: context.palette.subtle),
                          ),
                          const SizedBox(height: 8),
                          SimpleMarkdown(summary, style: theme.textTheme.bodyLarge),
                        ],
                      ),
                    CatchUpFailed(:final message) =>
                      Text(message, style: TextStyle(color: theme.colorScheme.error)),
                  },
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Three suggested replies above the message box. Tapping one sends it.
class SmartReplyBar extends StatelessWidget {
  const SmartReplyBar({super.key, required this.onSend});
  final Future<bool> Function(String text) onSend;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<SmartRepliesCubit, SmartRepliesState>(
      builder: (context, s) {
        return AnimatedSize(
          duration: const Duration(milliseconds: 180),
          child: s.replies.isEmpty
              ? const SizedBox(width: double.infinity)
              : SizedBox(
                  height: 48,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
                    itemCount: s.replies.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (_, i) => ActionChip(
                      avatar: i == 0 ? const Icon(Icons.auto_awesome_rounded, size: 16) : null,
                      label: Text(s.replies[i]),
                      onPressed: () {
                        context.read<SmartRepliesCubit>().dismiss();
                        onSend(s.replies[i]);
                      },
                    ),
                  ),
                ),
        );
      },
    );
  }
}
