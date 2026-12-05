import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/ui/theme/app_theme.dart';
import '../../../../core/ui/widgets/common.dart';
import '../../../mesh/presentation/cubit/mesh_cubit.dart';
import '../../../stickers/presentation/cubit/stickers_cubit.dart';
import '../../../stickers/presentation/widgets/sticker_picker.dart';
import '../../domain/entities/chat_message.dart';
import '../cubit/chat_cubit.dart';
import '../widgets/chat_composer.dart';
import '../../../../core/ui/widgets/chat_wallpaper.dart';
import '../widgets/message_bubble.dart';

/// What optional add-ons (composed by the app layer, e.g. the AI feature)
/// get to see of the open chat. The chat feature itself knows nothing about
/// them.
class ChatAccessoryContext {
  const ChatAccessoryContext({
    required this.state,
    required this.sendText,
  });

  final ChatState state;
  final Future<bool> Function(String text) sendText;
}

typedef ChatAccessoryBuilder = Widget Function(BuildContext context, ChatAccessoryContext chat);

class ChatPage extends StatefulWidget {
  const ChatPage({
    super.key,
    required this.onVerify,
    this.appBarAction,
    this.composerAccessory,
  });

  /// Opens the QR scanner to verify this contact.
  final VoidCallback onVerify;

  /// Optional extra app-bar action (`null` = none, the default).
  final ChatAccessoryBuilder? appBarAction;

  /// Optional strip above the message box (`null` = none, the default).
  final ChatAccessoryBuilder? composerAccessory;

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final _focus = FocusNode();
  bool _stickersOpen = false;

  static const _stickerPanelHeight = 320.0;

  /// 320 px on a phone held upright; at most 40 % of the chat area in
  /// landscape so the messages and the composer keep room.
  static double _stickerPanelHeightFor(double bodyHeight) =>
      (bodyHeight * 0.4).clamp(0.0, _stickerPanelHeight);

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (_focus.hasFocus && _stickersOpen) {
        setState(() => _stickersOpen = false);
      }
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _toggleStickers() {
    if (_stickersOpen) {
      setState(() => _stickersOpen = false);
      _focus.requestFocus();
    } else {
      _focus.unfocus();
      setState(() => _stickersOpen = true);
    }
  }

  Future<void> _addCustomSticker() async {
    final stickers = context.read<StickersCubit>();
    final messenger = ScaffoldMessenger.of(context);
    final path = await context.read<ChatCubit>().pickImagePath();
    if (path == null) return;
    final error = await stickers.importFrom(path);
    messenger.showSnackBar(SnackBar(
      content: Text(error ?? 'Added to My stickers ✨'),
    ));
  }

  void _openAttach() {
    final cubit = context.read<ChatCubit>();
    showAttachSheet(
      context,
      onGallery: () => cubit.pickPhoto(fromCamera: false),
      onCamera: () => cubit.pickPhoto(fromCamera: true),
      onVideo: () => cubit.pickVideo(fromCamera: false),
      onRecordVideo: () => cubit.pickVideo(fromCamera: true),
      onFile: cubit.pickFile,
    );
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<ChatCubit, ChatState>(
      listenWhen: (a, b) => b.error != null && a.error != b.error,
      listener: (context, state) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(state.error!)));
        context.read<ChatCubit>().clearError();
      },
      builder: (context, state) {
        final cubit = context.read<ChatCubit>();
        final accessory = ChatAccessoryContext(state: state, sendText: cubit.sendText);
        return PopScope(
          canPop: !_stickersOpen,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) setState(() => _stickersOpen = false);
          },
          child: Scaffold(
            appBar: _ChatAppBar(
              state: state,
              onVerify: widget.onVerify,
              extraAction: widget.appBarAction?.call(context, accessory),
            ),
            body: ChatWallpaper(
              child: LayoutBuilder(
                builder: (context, box) {
                  // Short screens (keyboard open, landscape) keep their room
                  // for the messages: the hint hides, the sticker panel shrinks.
                  final roomy = box.maxHeight >= 360;
                  return Column(
                    children: [
                      if (roomy && state.contact != null && !state.contact!.isVerified)
                        _VerifyHint(onTap: widget.onVerify),
                      Expanded(
                        child: _MessageList(
                          messages: state.pending.isEmpty
                              ? state.messages
                              : [...state.messages, ...state.pending],
                        ),
                      ),
                      if (state.busyLabel != null) _BusyStrip(label: state.busyLabel!),
                      if (widget.composerAccessory != null)
                        widget.composerAccessory!(context, accessory),
                      ChatComposer(
                        focusNode: _focus,
                        onSendText: cubit.sendText,
                        onAttach: _openAttach,
                        stickersOpen: _stickersOpen,
                        onToggleStickers: _toggleStickers,
                        onStartRecording: cubit.startRecording,
                        onStopRecording: cubit.stopRecording,
                        recordingSince: state.recordingSince,
                        level: state.level,
                      ),
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 240),
                        curve: Curves.easeOutCubic,
                        height: _stickersOpen
                            ? _stickerPanelHeightFor(box.maxHeight) +
                                MediaQuery.paddingOf(context).bottom
                            : 0,
                        color: Theme.of(context).colorScheme.surfaceContainerLow,
                        child: _stickersOpen
                            ? SafeArea(
                                top: false,
                                child: StickerPicker(
                                  onSelected: cubit.sendSticker,
                                  onAddCustom: _addCustomSticker,
                                ),
                              )
                            : null,
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ChatAppBar extends StatelessWidget implements PreferredSizeWidget {
  const _ChatAppBar({required this.state, required this.onVerify, this.extraAction});
  final ChatState state;
  final VoidCallback onVerify;
  final Widget? extraAction;

  @override
  Size get preferredSize => const Size.fromHeight(64);

  @override
  Widget build(BuildContext context) {
    final contact = state.contact;
    final palette = context.palette;
    final nearby = context.select<MeshCubit, bool>(
      (m) => contact != null && m.state.status.neighborIds.contains(contact.id),
    );
    final subtitle = contact == null
        ? ''
        : nearby
            ? 'nearby · direct Bluetooth'
            : (contact.lastSeen != null &&
                    DateTime.now().difference(contact.lastSeen!) <
                        const Duration(minutes: 2))
                ? 'reachable through the mesh'
                : 'messages will hop when a path appears';

    return AppBar(
      toolbarHeight: 64,
      titleSpacing: 0,
      title: Row(
        children: [
          GradientAvatar(
            name: contact?.displayName ?? '?',
            seed: contact?.id ?? '',
            size: 42,
            online: nearby,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        contact?.displayName ?? '…',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                      ),
                    ),
                    if (contact?.isVerified == true) ...[
                      const SizedBox(width: 4),
                      Icon(Icons.verified_rounded,
                          size: 17, color: Theme.of(context).colorScheme.primary),
                    ],
                  ],
                ),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: nearby ? palette.online : palette.subtle,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      actions: [
        ?extraAction,
        if (contact != null)
          IconButton(
            tooltip: 'Safety number',
            icon: const Icon(Icons.lock_rounded),
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              builder: (_) => _SafetySheet(
                fingerprint: contact.fingerprint,
                verified: contact.isVerified,
                onVerify: onVerify,
              ),
            ),
          ),
      ],
    );
  }
}

class _SafetySheet extends StatelessWidget {
  const _SafetySheet({
    required this.fingerprint,
    required this.verified,
    required this.onVerify,
  });
  final String fingerprint;
  final bool verified;
  final VoidCallback onVerify;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              verified ? Icons.verified_user_rounded : Icons.shield_outlined,
              size: 48,
              color: verified ? theme.colorScheme.primary : context.palette.subtle,
            ),
            const SizedBox(height: 12),
            Text(
              verified ? 'Verified contact' : 'Not verified yet',
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              'Messages are end-to-end encrypted with X25519 + AES-256-GCM. '
              'Phones that relay them cannot read them.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: context.palette.subtle),
            ),
            const SizedBox(height: 16),
            SelectableText(
              fingerprint,
              style: theme.textTheme.titleMedium?.copyWith(
                fontFamily: 'monospace',
                letterSpacing: 2,
              ),
            ),
            if (!verified) ...[
              const SizedBox(height: 20),
              GradientButton(
                label: 'Scan their QR code',
                icon: Icons.qr_code_scanner_rounded,
                onPressed: () {
                  Navigator.pop(context);
                  onVerify();
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _VerifyHint extends StatelessWidget {
  const _VerifyHint({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Material(
        color: scheme.surfaceContainerLow.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Icon(Icons.shield_outlined, size: 18, color: scheme.tertiary),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Encrypted · tap to verify their key in person',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: context.palette.subtle),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BusyStrip extends StatelessWidget {
  const _BusyStrip({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          const SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(strokeWidth: 2.4),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

/// Newest at the bottom, day separators, grouped bubbles.
class _MessageList extends StatelessWidget {
  const _MessageList({required this.messages});
  final List<ChatMessage> messages;

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  @override
  Widget build(BuildContext context) {
    if (messages.isEmpty) return const _EmptyChat();
    return ListView.builder(
      reverse: true,
      padding: const EdgeInsets.only(top: 12, bottom: 6),
      itemCount: messages.length,
      itemBuilder: (context, i) {
        final index = messages.length - 1 - i;
        final m = messages[index];
        final newer = index + 1 < messages.length ? messages[index + 1] : null;
        final older = index > 0 ? messages[index - 1] : null;
        final lastInGroup = newer == null ||
            newer.isOutgoing != m.isOutgoing ||
            !_sameDay(newer.timestamp, m.timestamp) ||
            newer.timestamp.difference(m.timestamp) > const Duration(minutes: 3);
        final showDay = older == null || !_sameDay(older.timestamp, m.timestamp);
        return Column(
          children: [
            if (showDay) _DayChip(date: m.timestamp),
            MessageBubble(
              key: ValueKey(m.id),
              message: m,
              isLastInGroup: lastInGroup,
            ),
          ],
        );
      },
    );
  }
}

class _DayChip extends StatelessWidget {
  const _DayChip({required this.date});
  final DateTime date;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerLow.withValues(alpha: 0.85),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          formatDayHeader(date),
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }
}

class _EmptyChat extends StatelessWidget {
  const _EmptyChat();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Scrolls instead of overflowing when the keyboard is open or the phone
    // is in landscape; centred when there is room.
    return LayoutBuilder(
      builder: (context, c) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: c.maxHeight),
          child: Center(child: _card(context, theme, compact: c.maxHeight < 360)),
        ),
      ),
    );
  }

  Widget _card(BuildContext context, ThemeData theme, {required bool compact}) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Container(
        margin: EdgeInsets.all(compact ? 16 : 32),
        padding: EdgeInsets.all(compact ? 16 : 24),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerLow.withValues(alpha: 0.9),
          borderRadius: BorderRadius.circular(28),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset('assets/stickers/vibes/waving_hand.png', width: compact ? 56 : 88),
            const SizedBox(height: 12),
            Text('Say hi!', style: theme.textTheme.titleLarge),
            const SizedBox(height: 6),
            Text(
              'Send a sticker 👋 Messages are end-to-end encrypted and hop '
              'through nearby phones — no internet needed.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: context.palette.subtle),
            ),
          ],
        ),
      ),
    );
  }
}
