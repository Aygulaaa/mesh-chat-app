import '../../domain/entities/chat_message.dart';
import 'attachment_record.dart';

abstract final class ChatMessageModel {
  /// Attachment columns are selected with this prefix in joins.
  static const attachmentPrefix = 'a_';

  static ChatMessage fromRow(
    Map<String, Object?> row, {
    required String mediaDir,
  }) {
    final kind = MessageKind.values[(row['kind'] as int?) ?? 0];
    final packId = row['sticker_pack'] as String?;
    final hasAttachment = row['${attachmentPrefix}transfer_id'] != null;
    return ChatMessage(
      id: row['id']! as String,
      contactId: row['contact_id']! as String,
      text: row['body']! as String,
      isOutgoing: (row['outgoing']! as int) == 1,
      timestamp: DateTime.fromMillisecondsSinceEpoch(row['timestamp']! as int),
      status: MessageStatus.values[row['status']! as int],
      kind: kind,
      isRead: ((row['is_read'] as int?) ?? 1) == 1,
      sticker: packId == null
          ? null
          : StickerRef(
              packId: packId,
              stickerId: row['sticker_id']! as String,
              emoji: (row['sticker_emoji'] as String?) ?? '',
            ),
      attachment: hasAttachment
          ? AttachmentRecord.fromRow(
              row,
              mediaDir: mediaDir,
              prefix: attachmentPrefix,
            ).toEntity()
          : null,
    );
  }

  static Map<String, Object?> toRow(
    ChatMessage m, {
    List<int>? wire,
    String? transferId,
  }) =>
      {
        'id': m.id,
        'contact_id': m.contactId,
        'outgoing': m.isOutgoing ? 1 : 0,
        'body': m.text,
        'timestamp': m.timestamp.millisecondsSinceEpoch,
        'status': m.status.index,
        'wire': wire,
        'kind': m.kind.index,
        'sticker_pack': m.sticker?.packId,
        'sticker_id': m.sticker?.stickerId,
        'sticker_emoji': m.sticker?.emoji,
        'transfer_id': transferId ?? m.attachment?.transferId,
        'is_read': m.isRead ? 1 : 0,
      };
}
