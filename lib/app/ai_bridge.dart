import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../features/ai/data/ai_runtime.dart';
import '../features/ai/domain/entities/assistant_message.dart';
import '../features/ai/domain/entities/transcript.dart';
import '../features/ai/domain/repositories/ai_repositories.dart';
import '../features/ai/presentation/cubit/ai_debug_cubit.dart';
import '../features/ai/presentation/cubit/ai_settings_cubit.dart';
import '../features/ai/presentation/cubit/assistant_cubit.dart';
import '../features/ai/presentation/cubit/chat_ai_cubits.dart';
import '../features/ai/presentation/pages/ai_debug_page.dart';
import '../features/ai/presentation/pages/ai_settings_page.dart';
import '../features/ai/presentation/pages/assistant_page.dart';
import '../features/ai/presentation/pages/knowledge_pages.dart';
import '../features/ai/presentation/widgets/chat_ai_widgets.dart';
import '../features/chat/domain/entities/chat_message.dart';
import '../features/chat/presentation/pages/chat_page.dart';
import 'di/injection_container.dart';

/// Glue between the chat and AI features. Lives in the app layer so that
/// neither feature imports the other: chat exposes optional slots, AI takes
/// plain transcript lines.
abstract final class AiBridge {
  // ------------------------------------------------------------- navigation

  static Future<void> openSettings(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (ctx) => AiSettingsPage(
          onOpenKnowledge: () => openKnowledge(ctx),
          onOpenDebug: () => openDebug(ctx),
          onOpenAssistant: () => openAssistant(ctx),
        ),
      ));

  static Future<void> openAssistant(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (ctx) => BlocProvider(
          create: (_) => sl<AssistantCubit>(),
          child: AssistantPage(
            onOpenSource: (s) => openSource(ctx, s),
            onOpenSettings: () => openSettings(ctx),
          ),
        ),
      ));

  static Future<void> openKnowledge(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => KnowledgePage(repository: sl<KnowledgeRepository>()),
      ));

  static Future<void> openSource(BuildContext context, SourceRef s) {
    final kb = sl<KnowledgeRepository>();
    final chunk = kb.chunk(s.chunkId);
    // Show the whole document, the cited section highlighted.
    final chunks = chunk == null ? const <Never>[] : kb.chunksOf(chunk.docPath);
    return Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => ChunkViewerPage(
        title: s.title,
        chunks: chunks,
        highlightId: s.chunkId,
      ),
    ));
  }

  static Future<void> openDebug(BuildContext context) {
    final ai = context.read<AiSettingsCubit>().state;
    return Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => BlocProvider(
        create: (_) => sl<AiDebugCubit>(),
        child: AiDebugPage(
          providers: sl<AiRuntime>().providers,
          hasLocalModel: ai.hasLocalModel,
        ),
      ),
    ));
  }

  // --------------------------------------------------------------- in chats

  /// Text messages only; stickers and files are skipped.
  static List<TranscriptLine> transcript(List<ChatMessage> messages, String contactName) => [
        for (final m in messages)
          if (m.kind == MessageKind.text && m.text.trim().isNotEmpty)
            TranscriptLine(fromMe: m.isOutgoing, author: contactName, text: m.text, at: m.timestamp),
      ];

  /// "What did I miss?" in the chat app bar (only with a local model).
  static Widget catchUpAction(BuildContext context, ChatAccessoryContext chat) {
    return BlocBuilder<AiSettingsCubit, AiSettingsState>(
      buildWhen: (a, b) => a.hasLocalModel != b.hasLocalModel,
      builder: (context, ai) {
        if (!ai.hasLocalModel) return const SizedBox.shrink();
        final name = chat.state.contact?.displayName ?? 'Them';
        final msgs = chat.state.messages;
        final from = chat.state.firstUnreadAtOpen;
        final start = from == null ? -1 : msgs.indexWhere((m) => m.id == from);
        return CatchUpButton(
          unread: start < 0 ? const [] : transcript(msgs.sublist(start), name),
          recent: transcript(msgs, name),
          createCubit: () => sl<CatchUpCubit>(),
        );
      },
    );
  }

  /// Smart replies above the message box (only with a local model and the
  /// setting on).
  static Widget smartReplies(BuildContext context, ChatAccessoryContext chat) {
    return BlocBuilder<AiSettingsCubit, AiSettingsState>(
      buildWhen: (a, b) =>
          a.hasLocalModel != b.hasLocalModel || a.settings.smartReplies != b.settings.smartReplies,
      builder: (context, ai) => ai.hasLocalModel && ai.settings.smartReplies
          ? _SmartReplyHost(chat: chat)
          : const SizedBox.shrink(),
    );
  }
}

/// Owns the per-chat [SmartRepliesCubit] and feeds it new messages.
class _SmartReplyHost extends StatefulWidget {
  const _SmartReplyHost({required this.chat});
  final ChatAccessoryContext chat;

  @override
  State<_SmartReplyHost> createState() => _SmartReplyHostState();
}

class _SmartReplyHostState extends State<_SmartReplyHost> {
  late final SmartRepliesCubit _cubit = sl<SmartRepliesCubit>();

  @override
  void initState() {
    super.initState();
    _push();
  }

  @override
  void didUpdateWidget(covariant _SmartReplyHost old) {
    super.didUpdateWidget(old);
    if (!identical(old.chat.state.messages, widget.chat.state.messages)) _push();
  }

  void _push() {
    final msgs = widget.chat.state.messages;
    final last = msgs.isEmpty ? null : msgs.last;
    final lines = AiBridge.transcript(msgs, widget.chat.state.contact?.displayName ?? 'Them');
    _cubit.update(
      lines,
      // Only suggest for an incoming *text* message.
      lastKey: last != null && !last.isOutgoing && last.kind == MessageKind.text ? last.id : null,
    );
  }

  @override
  void dispose() {
    _cubit.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => BlocProvider.value(
        value: _cubit,
        child: SmartReplyBar(onSend: widget.chat.sendText),
      );
}
