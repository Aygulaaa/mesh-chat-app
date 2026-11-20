import '../../../../core/utils/result.dart';
import '../entities/chat_message.dart';

abstract interface class ChatRepository {
  /// Messages with one contact, oldest first. Updates live, including
  /// attachment progress.
  Stream<List<ChatMessage>> watchConversation(String contactId);

  /// Latest message + unread count per contact, for the chat list.
  Stream<List<ConversationSummary>> watchSummaries();

  /// Every new incoming message, once (duplicates are filtered). Used for
  /// notifications.
  Stream<ChatMessage> watchIncoming();

  /// The user has seen the conversation: clears the unread badge and sends
  /// an encrypted read receipt to the contact.
  Future<Result<void>> markConversationRead(String contactId);

  /// Encrypts and sends [text]. Succeeds even if nobody is in range: the
  /// message is queued and retried automatically.
  Future<Result<ChatMessage>> sendText({
    required String contactId,
    required String text,
  });

  Future<Result<ChatMessage>> sendSticker({
    required String contactId,
    required StickerRef sticker,
  });

  /// Compresses (photos/videos), hashes and transfers a file in encrypted
  /// chunks.
  Future<Result<ChatMessage>> sendAttachment({
    required String contactId,
    required AttachmentDraft draft,
  });
}
