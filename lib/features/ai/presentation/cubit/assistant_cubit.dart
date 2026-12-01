import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../domain/entities/assistant_message.dart';
import '../../domain/entities/provider.dart';
import '../../domain/repositories/ai_repositories.dart';

class AssistantState extends Equatable {
  const AssistantState({
    this.messages = const [],
    this.loading = true,
    this.answering = false,
    this.confirm,
    this.error,
  });

  final List<AssistantMessage> messages;
  final bool loading;
  final bool answering;

  /// A question waiting for "This question will be processed on X" consent.
  final ({String question, ProviderCapability provider})? confirm;
  final String? error;

  AssistantState copyWith({
    List<AssistantMessage>? messages,
    bool? loading,
    bool? answering,
    ({String question, ProviderCapability provider})? confirm,
    bool clearConfirm = false,
    String? error,
    bool clearError = false,
  }) =>
      AssistantState(
        messages: messages ?? this.messages,
        loading: loading ?? this.loading,
        answering: answering ?? this.answering,
        confirm: clearConfirm ? null : (confirm ?? this.confirm),
        error: clearError ? null : (error ?? this.error),
      );

  @override
  List<Object?> get props => [messages, loading, answering, confirm, error];
}

class AssistantCubit extends Cubit<AssistantState> {
  AssistantCubit({required AssistantRepository repository})
      : _repo = repository,
        super(const AssistantState()) {
    _sub = _repo.watchMessages().listen(
          (m) => emit(state.copyWith(messages: m, loading: false)),
        );
  }

  final AssistantRepository _repo;
  late final StreamSubscription<List<AssistantMessage>> _sub;

  /// Answers locally right away; a question for a nearby phone first asks
  /// the user to confirm which phone will see it.
  Future<void> send(String text) async {
    final q = text.trim();
    if (q.isEmpty || state.answering) return;
    final plan = await _repo.plan();
    switch (plan) {
      case AnswerLocally():
        await _ask(q, plan);
      case AnswerRemotely(:final provider):
        emit(state.copyWith(confirm: (question: q, provider: provider)));
      case CannotAnswer(:final reason):
        emit(state.copyWith(error: reason));
    }
  }

  Future<void> confirmRemote() async {
    final c = state.confirm;
    if (c == null) return;
    emit(state.copyWith(clearConfirm: true));
    await _ask(c.question, AnswerRemotely(c.provider));
  }

  void declineRemote() => emit(state.copyWith(clearConfirm: true));

  Future<void> _ask(String q, AnswerPlan plan) async {
    emit(state.copyWith(answering: true, clearError: true));
    try {
      await _repo.ask(q, plan);
    } catch (e) {
      emit(state.copyWith(error: 'Something went wrong: $e'));
    } finally {
      if (!isClosed) emit(state.copyWith(answering: false));
    }
  }

  Future<void> stop() => _repo.stop();
  Future<void> clear() => _repo.clear();
  void clearError() => emit(state.copyWith(clearError: true));

  @override
  Future<void> close() async {
    await _sub.cancel();
    return super.close();
  }
}
