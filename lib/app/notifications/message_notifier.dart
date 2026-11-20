import 'dart:async';

import '../../core/lifecycle/app_visibility.dart';
import '../../core/notifications/notification_service.dart';
import '../../core/usecase/usecase.dart';
import '../../features/chat/domain/entities/chat_message.dart';
import '../../features/chat/domain/usecases/chat_usecases.dart';
import '../../features/contacts/domain/usecases/contact_usecases.dart';

/// Turns new incoming messages into system notifications.
///
/// It lives in the `app` layer because it composes two features (chat and
/// contacts) with core services. Rules:
///  * no notification for the chat the user is looking at;
///  * one notification per conversation, listing its unread messages;
///  * opening the chat removes its notification.
///
/// Because the mesh keeps running in the background (Android foreground
/// service, iOS Bluetooth background modes), this also works with the app
/// closed.
class MessageNotifier {
  MessageNotifier({
    required WatchIncomingMessages watchIncoming,
    required GetContact getContact,
    required AppVisibility visibility,
    required NotificationService notifications,
  })  : _watchIncoming = watchIncoming,
        _getContact = getContact,
        _visibility = visibility,
        _notifications = notifications;

  final WatchIncomingMessages _watchIncoming;
  final GetContact _getContact;
  final AppVisibility _visibility;
  final NotificationService _notifications;
  final List<StreamSubscription<dynamic>> _subs = [];

  /// Unread lines currently shown, per contact.
  final Map<String, List<NotificationLine>> _shown = {};
  static const _maxLines = 6;

  void start() {
    if (_subs.isNotEmpty) return;
    _subs
      ..add(_watchIncoming(const NoParams()).listen(_onIncoming))
      ..add(_visibility.focusChanges.listen((_) => _clearOpenChat()));
  }

  Future<void> _onIncoming(ChatMessage m) async {
    if (_visibility.isViewingChat(m.contactId)) return;
    final name = (await _getContact(m.contactId)).valueOrNull?.displayName;
    final lines = _shown.putIfAbsent(m.contactId, () => [])
      ..add(NotificationLine(m.preview, m.timestamp));
    if (lines.length > _maxLines) lines.removeAt(0);
    await _notifications.showConversation(
      contactId: m.contactId,
      title: (name == null || name.isEmpty) ? 'New message' : name,
      lines: List.of(lines),
    );
  }

  void _clearOpenChat() {
    final id = _visibility.openChatId;
    if (id == null || !_visibility.isViewingChat(id)) return;
    _shown.remove(id);
    // Unconditionally: the notification may be from before an app restart.
    unawaited(_notifications.cancelConversation(id));
  }

  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
  }
}
