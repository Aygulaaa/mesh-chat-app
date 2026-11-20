import '../../../../core/constants/mesh_constants.dart';
import '../../../../core/error/failures.dart';
import '../../../../core/usecase/usecase.dart';
import '../../../../core/utils/result.dart';
import '../entities/chat_message.dart';
import '../repositories/chat_repository.dart';

class WatchConversation implements StreamUseCase<List<ChatMessage>, String> {
  const WatchConversation(this._repo);
  final ChatRepository _repo;

  @override
  Stream<List<ChatMessage>> call(String contactId) =>
      _repo.watchConversation(contactId);
}

class WatchConversationSummaries
    implements StreamUseCase<List<ConversationSummary>, NoParams> {
  const WatchConversationSummaries(this._repo);
  final ChatRepository _repo;

  @override
  Stream<List<ConversationSummary>> call(NoParams params) =>
      _repo.watchSummaries();
}

class WatchIncomingMessages implements StreamUseCase<ChatMessage, NoParams> {
  const WatchIncomingMessages(this._repo);
  final ChatRepository _repo;

  @override
  Stream<ChatMessage> call(NoParams params) => _repo.watchIncoming();
}

class MarkConversationRead implements UseCase<void, String> {
  const MarkConversationRead(this._repo);
  final ChatRepository _repo;

  @override
  Future<Result<void>> call(String contactId) =>
      _repo.markConversationRead(contactId);
}

class SendTextParams {
  const SendTextParams({required this.contactId, required this.text});
  final String contactId;
  final String text;
}

class SendTextMessage implements UseCase<ChatMessage, SendTextParams> {
  const SendTextMessage(this._repo);
  final ChatRepository _repo;

  @override
  Future<Result<ChatMessage>> call(SendTextParams params) async {
    final text = params.text.trim();
    if (text.isEmpty) {
      return const Result.err(ValidationFailure('Message is empty'));
    }
    if (text.length > MeshConstants.maxMessageChars) {
      return const Result.err(ValidationFailure(
        'Message is too long (max ${MeshConstants.maxMessageChars} characters)',
      ));
    }
    return _repo.sendText(contactId: params.contactId, text: text);
  }
}

class SendStickerParams {
  const SendStickerParams({required this.contactId, required this.sticker});
  final String contactId;
  final StickerRef sticker;
}

class SendSticker implements UseCase<ChatMessage, SendStickerParams> {
  const SendSticker(this._repo);
  final ChatRepository _repo;

  @override
  Future<Result<ChatMessage>> call(SendStickerParams p) =>
      _repo.sendSticker(contactId: p.contactId, sticker: p.sticker);
}

class SendAttachmentParams {
  const SendAttachmentParams({required this.contactId, required this.draft});
  final String contactId;
  final AttachmentDraft draft;
}

class SendAttachment implements UseCase<ChatMessage, SendAttachmentParams> {
  const SendAttachment(this._repo);
  final ChatRepository _repo;

  @override
  Future<Result<ChatMessage>> call(SendAttachmentParams p) async {
    if (p.draft.kind == AttachmentKind.audio &&
        p.draft.durationMs < 500) {
      return const Result.err(ValidationFailure('Voice message too short'));
    }
    return _repo.sendAttachment(contactId: p.contactId, draft: p.draft);
  }
}
