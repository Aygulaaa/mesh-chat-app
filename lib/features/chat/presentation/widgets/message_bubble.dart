import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/ui/theme/app_theme.dart';
import '../../../../core/ui/widgets/common.dart';
import '../../../stickers/domain/entities/sticker.dart';
import '../../../stickers/presentation/cubit/stickers_cubit.dart';
import '../../../stickers/presentation/widgets/sticker_view.dart';
import '../../domain/entities/chat_message.dart';
import 'media_content.dart';

/// One message in the conversation. Consecutive messages from the same
/// sender are grouped: only the last one in a group gets the "tail" corner.
class MessageBubble extends StatelessWidget {
  const MessageBubble({
    super.key,
    required this.message,
    this.isLastInGroup = true,
  });

  final ChatMessage message;
  final bool isLastInGroup;

  static const double _radius = 20;
  static const double _tail = 6;

  @override
  Widget build(BuildContext context) {
    final mine = message.isOutgoing;
    // 76 % of a phone screen; capped on tablets so lines stay readable.
    final maxWidth = (MediaQuery.sizeOf(context).width * 0.76).clamp(0.0, 520.0);

    final content = switch (message.kind) {
      MessageKind.sticker => _StickerMessage(message: message),
      MessageKind.attachment
          when message.attachment?.kind == AttachmentKind.sticker =>
        _CustomStickerMessage(message: message),
      MessageKind.attachment when message.attachment != null =>
        _bubble(context, _AttachmentBody(message: message, maxWidth: maxWidth - 6)),
      MessageKind.attachment =>
        _bubble(context, _TextBody(message: message, placeholder: true)),
      MessageKind.text => _bubble(context, _TextBody(message: message)),
    };

    return Padding(
      padding: EdgeInsets.only(
        left: mine ? 56 : 10,
        right: mine ? 10 : 56,
        top: 1.5,
        bottom: isLastInGroup ? 8 : 1.5,
      ),
      child: Align(
        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: content,
        ),
      ),
    );
  }

  Widget _bubble(BuildContext context, Widget child) {
    final palette = context.palette;
    final mine = message.isOutgoing;
    final r = const Radius.circular(_radius);
    final t = Radius.circular(isLastInGroup ? _tail : _radius);
    final shape = BorderRadius.only(
      topLeft: r,
      topRight: r,
      bottomLeft: mine ? r : t,
      bottomRight: mine ? t : r,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: mine ? palette.outgoingBubble : null,
        color: mine ? null : palette.incomingBubble,
        borderRadius: shape,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: mine ? 0.10 : 0.05),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: ClipRRect(borderRadius: shape, child: child),
    );
  }
}

// ----------------------------------------------------------------------------

class _TextBody extends StatelessWidget {
  const _TextBody({required this.message, this.placeholder = false});
  final ChatMessage message;
  final bool placeholder;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final fg = message.isOutgoing ? palette.onOutgoing : palette.onIncoming;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 9, 10, 7),
      child: Wrap(
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.end,
        spacing: 8,
        children: [
          Text(
            placeholder ? '📎 Attachment' : message.text,
            style: TextStyle(color: fg, fontSize: 15.5, height: 1.3),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: MessageMeta(message: message, color: fg.withValues(alpha: 0.75)),
          ),
        ],
      ),
    );
  }
}

class _AttachmentBody extends StatelessWidget {
  const _AttachmentBody({required this.message, required this.maxWidth});
  final ChatMessage message;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final a = message.attachment!;
    final mine = message.isOutgoing;
    final fg = mine ? palette.onOutgoing : palette.onIncoming;
    final visual = a.kind == AttachmentKind.image || a.kind == AttachmentKind.video;
    final hasCaption = message.text.isNotEmpty;
    final mediaWidth = maxWidth.clamp(0.0, 280.0);

    if (visual) {
      final media = a.kind == AttachmentKind.image
          ? ImageContent(attachment: a, maxWidth: mediaWidth)
          : VideoContent(attachment: a, maxWidth: mediaWidth);
      return Padding(
        padding: const EdgeInsets.all(3),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(17),
              child: Stack(
                children: [
                  media,
                  if (!hasCaption)
                    Positioned(
                      right: 8,
                      bottom: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.45),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: MessageMeta(message: message, color: Colors.white),
                      ),
                    ),
                ],
              ),
            ),
            if (hasCaption)
              SizedBox(
                width: mediaWidth,
                child: _TextBody(message: message),
              ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 10, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (a.kind == AttachmentKind.audio)
            AudioContent(
              attachment: a,
              foreground: fg,
              accent: mine ? Colors.white : Theme.of(context).colorScheme.primary,
            )
          else
            FileContent(attachment: a, foreground: fg),
          const SizedBox(height: 4),
          MessageMeta(message: message, color: fg.withValues(alpha: 0.75)),
        ],
      ),
    );
  }
}

class _StickerMessage extends StatelessWidget {
  const _StickerMessage({required this.message});
  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    final ref = message.sticker!;
    final sticker = context.select<StickersCubit, Sticker?>(
      (c) => c.state.find(ref.packId, ref.stickerId),
    );
    return _StickerFrame(
      message: message,
      child: StickerPop(
        id: message.id,
        child: sticker == null
            ? Text(ref.emoji.isEmpty ? '❔' : ref.emoji,
                style: const TextStyle(fontSize: 96))
            : StickerView(sticker: sticker, size: 148),
      ),
    );
  }
}

class _CustomStickerMessage extends StatelessWidget {
  const _CustomStickerMessage({required this.message});
  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    final a = message.attachment!;
    final path = a.localPath;
    final ready = path != null &&
        (a.isComplete || a.status == AttachmentStatus.uploading);
    return _StickerFrame(
      message: message,
      child: SizedBox.square(
        dimension: 148,
        child: ready
            ? StickerPop(
                id: message.id,
                child: Image.file(File(path), gaplessPlayback: true),
              )
            : Center(child: TransferProgress(attachment: a)),
      ),
    );
  }
}

/// Stickers float on the wallpaper without a bubble; time sits in a pill.
class _StickerFrame extends StatelessWidget {
  const _StickerFrame({required this.message, required this.child});
  final ChatMessage message;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment:
          message.isOutgoing ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        child,
        Container(
          margin: const EdgeInsets.only(top: 2),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.28),
            borderRadius: BorderRadius.circular(10),
          ),
          child: MessageMeta(message: message, color: Colors.white),
        ),
      ],
    );
  }
}

/// "14:05 ✓✓" — time plus delivery ticks for outgoing messages.
class MessageMeta extends StatelessWidget {
  const MessageMeta({super.key, required this.message, required this.color});
  final ChatMessage message;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          formatClock(message.timestamp),
          style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w500),
        ),
        if (message.isOutgoing) ...[
          const SizedBox(width: 3),
          StatusTicks(status: message.status, color: color),
        ],
      ],
    );
  }
}

/// Outgoing message state, WhatsApp-style:
///
/// | icon | meaning |
/// |---|---|
/// | ⏱ | queued: nobody in range yet, retried automatically |
/// | ✓ | sent: handed to the mesh |
/// | ✓✓ | delivered: the recipient's phone confirmed (encrypted ACK) |
/// | ✓✓ coloured | read: the recipient opened the chat (encrypted receipt) |
class StatusTicks extends StatelessWidget {
  const StatusTicks({
    super.key,
    required this.status,
    required this.color,
    this.readColor = const Color(0xFF7CF5C4),
  });
  final MessageStatus status;
  final Color color;

  /// Colour of the "read" ticks. The default mint reads well on the
  /// gradient bubble; lists on a plain surface pass a darker one.
  final Color readColor;

  @override
  Widget build(BuildContext context) {
    final (icon, tip, c) = switch (status) {
      MessageStatus.queued => (Icons.schedule_rounded, 'Waiting for someone in range', color),
      MessageStatus.sent => (Icons.done_rounded, 'Sent · travelling through the mesh', color),
      MessageStatus.delivered => (Icons.done_all_rounded, 'Delivered', color),
      MessageStatus.read => (Icons.done_all_rounded, 'Read', readColor),
      MessageStatus.failed => (Icons.error_outline_rounded, 'Not delivered', context.palette.danger),
      MessageStatus.received => (Icons.done_rounded, 'Received', color),
    };
    return Tooltip(
      message: tip,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 250),
        transitionBuilder: (child, anim) =>
            ScaleTransition(scale: anim, child: child),
        child: Icon(icon, key: ValueKey(status), size: 15, color: c),
      ),
    );
  }
}
