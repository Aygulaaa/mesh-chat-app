import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/lifecycle/app_visibility.dart';
import '../../../../core/usecase/usecase.dart';
import '../../../../core/utils/result.dart';
import '../../../contacts/domain/entities/contact.dart';
import '../../../contacts/domain/usecases/contact_usecases.dart';
import '../../../stickers/domain/entities/sticker.dart';
import '../../domain/entities/chat_message.dart';
import '../../domain/services/device_media.dart';
import '../../domain/usecases/chat_usecases.dart';

class ChatState extends Equatable {
  const ChatState({
    this.contact,
    this.messages = const [],
    this.error,
    this.busyLabel,
    this.recordingSince,
    this.level = 0,
    this.firstUnreadAtOpen,
    this.pending = const [],
  });

  final Contact? contact;
  final List<ChatMessage> messages;

  /// Outgoing attachments still being compressed. Shown as bubbles at the
  /// bottom straight away; replaced by the real message once it is stored.
  final List<ChatMessage> pending;
  final String? error;

  /// e.g. "Compressing video…" while an attachment is being prepared.
  final String? busyLabel;

  /// Non-null while a voice note is being recorded.
  final DateTime? recordingSince;

  /// Microphone level 0..1 while recording.
  final double level;

  /// Id of the oldest message that was still unread when the chat was
  /// opened (opening marks everything read, so this is remembered for
  /// "What did I miss?"). `null` = nothing was unread.
  final String? firstUnreadAtOpen;

  bool get isRecording => recordingSince != null;

  ChatState copyWith({
    Contact? contact,
    List<ChatMessage>? messages,
    String? error,
    String? busyLabel,
    DateTime? recordingSince,
    double? level,
    bool clearError = false,
    bool clearBusy = false,
    bool clearRecording = false,
    String? firstUnreadAtOpen,
    List<ChatMessage>? pending,
  }) =>
      ChatState(
        contact: contact ?? this.contact,
        messages: messages ?? this.messages,
        error: clearError ? null : (error ?? this.error),
        busyLabel: clearBusy ? null : (busyLabel ?? this.busyLabel),
        recordingSince:
            clearRecording ? null : (recordingSince ?? this.recordingSince),
        level: level ?? this.level,
        firstUnreadAtOpen: firstUnreadAtOpen ?? this.firstUnreadAtOpen,
        pending: pending ?? this.pending,
      );

  @override
  List<Object?> get props =>
      [contact, messages, error, busyLabel, recordingSince, level, firstUnreadAtOpen, pending];
}

/// One conversation. Created per chat screen with the contact id.
class ChatCubit extends Cubit<ChatState> {
  ChatCubit({
    required this.contactId,
    required WatchConversation watchConversation,
    required WatchContacts watchContacts,
    required SendTextMessage sendText,
    required SendSticker sendSticker,
    required SendAttachment sendAttachment,
    required MarkConversationRead markRead,
    required MediaPicker picker,
    required VoiceRecorder recorder,
    required AppVisibility visibility,
  })  : _sendText = sendText,
        _sendSticker = sendSticker,
        _sendAttachment = sendAttachment,
        _markRead = markRead,
        _picker = picker,
        _recorder = recorder,
        _visibility = visibility,
        super(const ChatState()) {
    _visibility.chatOpened(contactId);
    _subs
      ..add(watchConversation(contactId).listen(_onMessages))
      // Messages that arrived while the app was in the background (or while
      // another chat was on top) become "read" once the user is back here.
      ..add(_visibility.focusChanges.listen((_) => _markReadIfVisible()))
      // Watching contacts keeps the name and "verified" badge live.
      ..add(watchContacts(const NoParams()).listen((all) {
        final c = all.where((c) => c.id == contactId).firstOrNull;
        if (c != null) emit(state.copyWith(contact: c));
      }));
  }

  final String contactId;
  final SendTextMessage _sendText;
  final SendSticker _sendSticker;
  final SendAttachment _sendAttachment;
  final MarkConversationRead _markRead;
  final MediaPicker _picker;
  final VoiceRecorder _recorder;
  final AppVisibility _visibility;
  final List<StreamSubscription<dynamic>> _subs = [];
  StreamSubscription<double>? _levelSub;
  bool _unreadCaptured = false;

  void _onMessages(List<ChatMessage> messages) {
    if (!_unreadCaptured) {
      _unreadCaptured = true;
      final firstUnread =
          messages.where((m) => !m.isOutgoing && !m.isRead).firstOrNull;
      emit(state.copyWith(messages: messages, firstUnreadAtOpen: firstUnread?.id));
      _markReadIfVisible();
      return;
    }
    emit(state.copyWith(messages: messages));
    _markReadIfVisible();
  }

  /// A message is only "read" (and a read receipt sent) when the user is
  /// actually looking at this chat: app in the foreground, chat on screen.
  /// The cubit stays alive while the app is in the background, so this
  /// check matters.
  void _markReadIfVisible() {
    if (isClosed || !_visibility.isViewingChat(contactId)) return;
    if (state.messages.any((m) => !m.isOutgoing && !m.isRead)) {
      _markRead(contactId);
    }
  }

  void clearError() => emit(state.copyWith(clearError: true));

  // ------------------------------------------------------------------ text

  Future<bool> sendText(String text) => _run(
        () => _sendText(SendTextParams(contactId: contactId, text: text)),
      );

  // -------------------------------------------------------------- stickers

  /// Bundled stickers travel as an id; custom ones as a small image.
  Future<void> sendSticker(Sticker sticker) async {
    if (sticker.isCustom) {
      await _sendFile(
        AttachmentDraft(path: sticker.source, kind: AttachmentKind.sticker),
        label: null,
      );
      return;
    }
    await _run(() => _sendSticker(SendStickerParams(
          contactId: contactId,
          sticker: StickerRef(
            packId: sticker.packId,
            stickerId: sticker.id,
            emoji: sticker.emoji,
          ),
        )));
  }

  // ----------------------------------------------------------------- media

  Future<void> pickPhoto({required bool fromCamera}) async {
    final m = await _safePick(() => _picker.pickImage(fromCamera: fromCamera));
    if (m == null) return;
    await _sendFile(
      AttachmentDraft(path: m.path, kind: AttachmentKind.image, fileName: m.name),
      label: 'Preparing photo…',
    );
  }

  Future<void> pickVideo({required bool fromCamera}) async {
    final m = await _safePick(() => _picker.pickVideo(fromCamera: fromCamera));
    if (m == null) return;
    await _sendFile(
      AttachmentDraft(path: m.path, kind: AttachmentKind.video, fileName: m.name),
      label: 'Compressing video for the mesh…',
    );
  }

  Future<void> pickFile() async {
    final m = await _safePick(_picker.pickFile);
    if (m == null) return;
    await _sendFile(
      AttachmentDraft(path: m.path, kind: AttachmentKind.file, fileName: m.name),
      label: 'Preparing file…',
    );
  }

  /// Picks an image from the gallery without sending it (custom stickers).
  Future<String?> pickImagePath() async =>
      (await _safePick(() => _picker.pickImage(fromCamera: false)))?.path;

  // ----------------------------------------------------------------- voice

  Future<void> startRecording() async {
    if (state.isRecording) return;
    final ok = await _recorder.start();
    if (!ok) {
      emit(state.copyWith(error: 'Microphone permission is needed'));
      return;
    }
    _levelSub = _recorder.level.listen((v) => emit(state.copyWith(level: v)));
    emit(state.copyWith(recordingSince: DateTime.now(), level: 0));
  }

  Future<void> stopRecording({required bool send}) async {
    if (!state.isRecording) return;
    await _levelSub?.cancel();
    emit(state.copyWith(clearRecording: true, level: 0));
    if (!send) {
      await _recorder.cancel();
      return;
    }
    final voice = await _recorder.stop();
    if (voice == null) return;
    await _sendFile(
      AttachmentDraft(
        path: voice.path,
        kind: AttachmentKind.audio,
        durationMs: voice.durationMs,
        waveform: voice.waveform,
      ),
      label: null,
    );
  }

  // ---------------------------------------------------------------- helpers

  Future<void> _sendFile(AttachmentDraft draft, {required String? label}) async {
    // Slow kinds (photo, video, file) get a bubble right away; compressing
    // a video can take many seconds.
    final placeholder = label == null ? null : _placeholderFor(draft);
    emit(state.copyWith(
      busyLabel: label,
      pending: placeholder == null ? null : [...state.pending, placeholder],
    ));
    await _run(() => _sendAttachment(
          SendAttachmentParams(contactId: contactId, draft: draft),
        ));
    emit(state.copyWith(
      clearBusy: true,
      pending: state.pending.where((m) => m.id != placeholder?.id).toList(),
    ));
  }

  int _pendingSeq = 0;

  ChatMessage _placeholderFor(AttachmentDraft draft) {
    final id = 'pending-${_pendingSeq++}';
    final name = draft.fileName ?? draft.path.split(RegExp(r'[/\\]')).last;
    return ChatMessage(
      id: id,
      contactId: contactId,
      text: draft.caption,
      isOutgoing: true,
      timestamp: DateTime.now(),
      status: MessageStatus.queued,
      kind: MessageKind.attachment,
      attachment: Attachment(
        transferId: id,
        kind: draft.kind,
        mime: '',
        fileName: name,
        sizeBytes: 0,
        status: AttachmentStatus.uploading,
        progress: 0,
        // The picked photo itself is the preview; other kinds show a
        // placeholder until their poster/metadata exist.
        localPath: draft.kind == AttachmentKind.image ? draft.path : null,
      ),
    );
  }

  Future<PickedMedia?> _safePick(Future<PickedMedia?> Function() pick) async {
    try {
      return await pick();
    } catch (e) {
      emit(state.copyWith(error: 'Could not open picker: $e'));
      return null;
    }
  }

  Future<bool> _run(Future<Result<ChatMessage>> Function() action) async {
    final r = await action();
    emit(r.isOk
        ? state.copyWith(clearError: true)
        : state.copyWith(error: r.failureOrNull!.message));
    return r.isOk;
  }

  @override
  Future<void> close() async {
    _visibility.chatClosed(contactId);
    await _levelSub?.cancel();
    if (state.isRecording) await _recorder.cancel();
    for (final s in _subs) {
      await s.cancel();
    }
    return super.close();
  }
}
