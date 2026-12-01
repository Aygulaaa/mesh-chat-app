import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/constants/ai_constants.dart';
import '../../data/chat_ai/chat_assist_service.dart';
import '../../domain/entities/transcript.dart';

// ------------------------------------------------------- "What did I miss?"

sealed class CatchUpState extends Equatable {
  const CatchUpState();
  @override
  List<Object?> get props => [];
}

class CatchUpIdle extends CatchUpState {
  const CatchUpIdle();
}

class CatchUpWorking extends CatchUpState {
  const CatchUpWorking(this.progress, this.messageCount);
  final double progress;
  final int messageCount;
  @override
  List<Object?> get props => [progress, messageCount];
}

class CatchUpDone extends CatchUpState {
  const CatchUpDone(this.summary, this.messageCount, {required this.unreadOnly});
  final String summary;
  final int messageCount;
  final bool unreadOnly;
  @override
  List<Object?> get props => [summary, messageCount, unreadOnly];
}

class CatchUpFailed extends CatchUpState {
  const CatchUpFailed(this.message);
  final String message;
  @override
  List<Object?> get props => [message];
}

/// Summarizes unread messages (or recent ones) with the on-device model.
class CatchUpCubit extends Cubit<CatchUpState> {
  CatchUpCubit(this._service) : super(const CatchUpIdle());

  final ChatAssistService _service;

  /// [unread] = messages that were unread when the chat was opened;
  /// [recent] = fallback when there are none.
  Future<void> summarize({
    required List<TranscriptLine> unread,
    required List<TranscriptLine> recent,
  }) async {
    final unreadOnly = unread.isNotEmpty;
    final lines = unreadOnly
        ? unread
        : (recent.length > AiConstants.recapMessages
            ? recent.sublist(recent.length - AiConstants.recapMessages)
            : recent);
    if (lines.isEmpty) {
      emit(const CatchUpFailed('There is nothing to summarize yet.'));
      return;
    }
    emit(CatchUpWorking(0, lines.length));
    try {
      final summary = await _service.summarize(
        lines,
        onProgress: (p) {
          if (!isClosed) emit(CatchUpWorking(p, lines.length));
        },
      );
      if (!isClosed) emit(CatchUpDone(summary, lines.length, unreadOnly: unreadOnly));
    } on ChatAssistCancelled {
      if (!isClosed) emit(const CatchUpIdle());
    } catch (e) {
      if (!isClosed) emit(CatchUpFailed('Could not summarize: $e'));
    }
  }

  Future<void> cancel() => _service.cancelSummary();

  @override
  Future<void> close() async {
    await _service.cancelSummary();
    return super.close();
  }
}

// ------------------------------------------------------------ smart replies

class SmartRepliesState extends Equatable {
  const SmartRepliesState({this.replies = const [], this.forMessageKey});
  final List<String> replies;
  final String? forMessageKey;
  @override
  List<Object?> get props => [replies, forMessageKey];
}

/// Suggests replies when the last message in the chat is from the other
/// person. Debounced, cached per message, cancelled when it goes stale.
class SmartRepliesCubit extends Cubit<SmartRepliesState> {
  SmartRepliesCubit(this._service, {Future<bool> Function()? allowed})
      : _allowed = allowed ?? (() async => true),
        super(const SmartRepliesState());

  final ChatAssistService _service;

  /// Battery gate, checked right before generating.
  final Future<bool> Function() _allowed;
  Timer? _debounce;
  String? _pendingKey;

  /// [lastKey] identifies the last message (its id).
  void update(List<TranscriptLine> lines, {required String? lastKey}) {
    if (lastKey == null || lines.isEmpty || lines.last.fromMe) {
      _reset();
      return;
    }
    if (lastKey == state.forMessageKey || lastKey == _pendingKey) return;
    _reset();
    _pendingKey = lastKey;
    _debounce = Timer(AiConstants.smartReplyDebounce, () async {
      if (!await _allowed() || _pendingKey != lastKey) return;
      try {
        final replies = await _service.suggestReplies(lines);
        if (!isClosed && _pendingKey == lastKey) {
          emit(SmartRepliesState(replies: replies, forMessageKey: lastKey));
        }
      } catch (_) {
        // Preempted or failed: no suggestions this time.
      }
    });
  }

  /// The user started typing or sent something.
  void dismiss() => _reset();

  void _reset() {
    _debounce?.cancel();
    _pendingKey = null;
    unawaited(_service.cancelReplies());
    if (state.replies.isNotEmpty) emit(const SmartRepliesState());
  }

  @override
  Future<void> close() async {
    _debounce?.cancel();
    await _service.cancelReplies();
    return super.close();
  }
}
