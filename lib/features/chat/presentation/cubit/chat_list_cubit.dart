import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/usecase/usecase.dart';
import '../../domain/entities/chat_message.dart';
import '../../domain/usecases/chat_usecases.dart';

/// Last message + unread count per contact, keyed by contact id.
class ChatListCubit extends Cubit<Map<String, ConversationSummary>> {
  ChatListCubit({required WatchConversationSummaries watchSummaries})
      : super(const {}) {
    _sub = watchSummaries(const NoParams()).listen(
      (list) => emit({for (final s in list) s.contactId: s}),
    );
  }

  late final StreamSubscription<List<ConversationSummary>> _sub;

  @override
  Future<void> close() async {
    await _sub.cancel();
    return super.close();
  }
}
