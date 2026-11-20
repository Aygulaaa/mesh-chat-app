import 'dart:typed_data';

import 'package:equatable/equatable.dart';

/// Lifecycle of a message.
///
/// Outgoing messages only ever move forward:
/// ```
/// queued ─► sent ─► delivered ─► read
///   ⏱        ✓        ✓✓          ✓✓ (highlighted)
/// ```
/// `failed` can still be upgraded by a late receipt.
///
/// Stored as the enum **index** in SQLite: only ever append new values.
enum MessageStatus {
  /// Stored locally, nobody in range yet. Retried automatically.
  queued,

  /// Handed to at least one neighbour; travelling through the mesh.
  sent,

  /// Recipient confirmed with an encrypted ACK (for attachments: the whole
  /// file arrived and its SHA-256 matched).
  delivered,

  /// Incoming message.
  received,

  /// Gave up (older than the max packet age without an ACK).
  failed,

  /// The recipient opened the chat and saw the message (encrypted read
  /// receipt). Implies [delivered].
  read;

  /// Rank on the outgoing path, used to never move a status backwards.
  int get progress => switch (this) {
        queued || failed => 0,
        sent => 1,
        delivered => 2,
        read => 3,
        received => -1,
      };
}

enum MessageKind { text, sticker, attachment }

enum AttachmentKind { image, video, audio, file, sticker }

enum AttachmentStatus {
  /// Outgoing: chunks are being pushed into the mesh.
  uploading,

  /// Incoming: chunks are arriving.
  receiving,

  /// File is complete on this phone (sender: delivered, receiver: verified).
  complete,

  failed,
}

/// Reference to a bundled sticker.
class StickerRef extends Equatable {
  const StickerRef({
    required this.packId,
    required this.stickerId,
    required this.emoji,
  });

  final String packId;
  final String stickerId;
  final String emoji;

  @override
  List<Object?> get props => [packId, stickerId];
}

class Attachment extends Equatable {
  const Attachment({
    required this.transferId,
    required this.kind,
    required this.mime,
    required this.fileName,
    required this.sizeBytes,
    required this.status,
    required this.progress,
    this.localPath,
    this.durationMs = 0,
    this.width = 0,
    this.height = 0,
    this.thumbnail,
    this.waveform,
  });

  final String transferId;
  final AttachmentKind kind;
  final String mime;
  final String fileName;
  final int sizeBytes;
  final AttachmentStatus status;

  /// 0.0 – 1.0 of chunks sent (outgoing) or received (incoming).
  final double progress;

  /// Where the file lives on this phone. Incomplete for in-flight downloads.
  final String? localPath;
  final int durationMs;
  final int width;
  final int height;
  final Uint8List? thumbnail;
  final Uint8List? waveform;

  bool get isComplete => status == AttachmentStatus.complete;
  bool get isImageLike =>
      kind == AttachmentKind.image || kind == AttachmentKind.sticker;

  double get aspectRatio =>
      (width > 0 && height > 0) ? width / height : 4 / 3;

  @override
  List<Object?> get props =>
      [transferId, status, progress, localPath, width, height];
}

class ChatMessage extends Equatable {
  const ChatMessage({
    required this.id,
    required this.contactId,
    required this.text,
    required this.isOutgoing,
    required this.timestamp,
    required this.status,
    this.kind = MessageKind.text,
    this.sticker,
    this.attachment,
    this.isRead = true,
  });

  /// Same as the mesh packet id, so duplicates are naturally ignored.
  final String id;
  final String contactId;

  /// Message text, or the caption of an attachment.
  final String text;
  final bool isOutgoing;
  final DateTime timestamp;
  final MessageStatus status;
  final MessageKind kind;
  final StickerRef? sticker;
  final Attachment? attachment;
  final bool isRead;

  /// Shown in the chat list.
  String get preview => switch (kind) {
        MessageKind.text => text,
        MessageKind.sticker => '${sticker?.emoji ?? ''} Sticker'.trim(),
        MessageKind.attachment => switch (attachment?.kind) {
            AttachmentKind.image => '📷 Photo${_caption()}',
            AttachmentKind.video => '🎬 Video${_caption()}',
            AttachmentKind.audio => '🎤 Voice message',
            AttachmentKind.sticker => '✨ Sticker',
            _ => '📎 ${attachment?.fileName ?? 'File'}',
          },
      };

  String _caption() => text.isEmpty ? '' : ' · $text';

  ChatMessage withStatus(MessageStatus s) => ChatMessage(
        id: id,
        contactId: contactId,
        text: text,
        isOutgoing: isOutgoing,
        timestamp: timestamp,
        status: s,
        kind: kind,
        sticker: sticker,
        attachment: attachment,
        isRead: isRead,
      );

  @override
  List<Object?> get props =>
      [id, text, status, kind, sticker, attachment, isRead];
}

/// One row of the chat list.
class ConversationSummary extends Equatable {
  const ConversationSummary({
    required this.contactId,
    required this.lastMessage,
    required this.unreadCount,
  });

  final String contactId;
  final ChatMessage lastMessage;
  final int unreadCount;

  @override
  List<Object?> get props => [contactId, lastMessage, unreadCount];
}

/// What the user picked, before the data layer processes it
/// (compression, thumbnail, hashing).
class AttachmentDraft {
  const AttachmentDraft({
    required this.path,
    required this.kind,
    this.fileName,
    this.caption = '',
    this.durationMs = 0,
    this.waveform,
  });

  final String path;
  final AttachmentKind kind;
  final String? fileName;
  final String caption;

  /// Known for voice notes (from the recorder).
  final int durationMs;
  final Uint8List? waveform;
}
