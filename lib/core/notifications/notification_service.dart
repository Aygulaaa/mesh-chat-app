import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// One line of a conversation notification.
class NotificationLine {
  const NotificationLine(this.text, this.at);
  final String text;
  final DateTime at;
}

/// System notifications for new messages: one notification per
/// conversation, updated as messages arrive, removed once the chat is read.
///
/// The payload of every notification is the contact id. Tapping one emits
/// it on [taps] (app running), or it is returned once by
/// [takeLaunchContactId] (the tap launched the app).
class NotificationService {
  NotificationService({FlutterLocalNotificationsPlugin? plugin})
      : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;
  final _taps = StreamController<String>.broadcast();
  String? _launchContactId;
  bool _ready = false;

  static const _channelId = 'messages';
  static const _channelName = 'Messages';

  Stream<String> get taps => _taps.stream;

  Future<void> init() async {
    if (_ready || kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return;
    try {
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('ic_stat_message'),
          // Permission is asked for later, together with Bluetooth, not on
          // the first frame.
          iOS: DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
          ),
        ),
        onDidReceiveNotificationResponse: (r) {
          final id = r.payload;
          if (id != null && id.isNotEmpty) _taps.add(id);
        },
      );
      final launch = await _plugin.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp ?? false) {
        _launchContactId = launch!.notificationResponse?.payload;
      }
      await _plugin
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.createNotificationChannel(
            const AndroidNotificationChannel(
              _channelId,
              _channelName,
              description: 'New messages from your contacts',
              importance: Importance.high,
            ),
          );
      _ready = true;
    } catch (e) {
      debugPrint('[notify] init failed: $e');
    }
  }

  /// Contact whose notification launched the app, returned only once.
  String? takeLaunchContactId() {
    final id = _launchContactId;
    _launchContactId = null;
    return id;
  }

  /// Android 13+ and iOS ask the user; returns whether notifications are
  /// allowed.
  Future<bool> requestPermission() async {
    if (!_ready) return false;
    try {
      if (Platform.isAndroid) {
        return await _plugin
                .resolvePlatformSpecificImplementation<
                    AndroidFlutterLocalNotificationsPlugin>()
                ?.requestNotificationsPermission() ??
            false;
      }
      return await _plugin
              .resolvePlatformSpecificImplementation<
                  IOSFlutterLocalNotificationsPlugin>()
              ?.requestPermissions(alert: true, badge: true, sound: true) ??
          false;
    } catch (e) {
      debugPrint('[notify] permission request failed: $e');
      return false;
    }
  }

  /// Shows or updates the notification for one conversation.
  /// [lines] are the unread messages, oldest first.
  Future<void> showConversation({
    required String contactId,
    required String title,
    required List<NotificationLine> lines,
  }) async {
    if (!_ready || lines.isEmpty) return;
    final sender = Person(key: contactId, name: title);
    final latest = lines.last;
    try {
      await _plugin.show(
        id: _idFor(contactId),
        title: title,
        body: latest.text,
        payload: contactId,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            _channelId,
            _channelName,
            importance: Importance.high,
            priority: Priority.high,
            category: AndroidNotificationCategory.message,
            groupKey: 'mesh_chat_messages',
            when: latest.at.millisecondsSinceEpoch,
            number: lines.length,
            // Conversation style: every unread line with its time.
            styleInformation: MessagingStyleInformation(
              const Person(name: 'You'),
              messages: [
                for (final l in lines) Message(l.text, l.at, sender),
              ],
            ),
          ),
          iOS: DarwinNotificationDetails(
            threadIdentifier: contactId,
            subtitle: lines.length > 1 ? '${lines.length} new messages' : null,
          ),
        ),
      );
    } catch (e) {
      // e.g. permission denied (iOS throws for that since iOS 27).
      debugPrint('[notify] show failed: $e');
    }
  }

  Future<void> cancelConversation(String contactId) async {
    if (!_ready) return;
    try {
      await _plugin.cancel(id: _idFor(contactId));
    } catch (_) {}
  }

  /// Contact ids are 16 hex chars; the first 7 give a stable positive int.
  static int _idFor(String contactId) =>
      (contactId.length >= 7
          ? int.tryParse(contactId.substring(0, 7), radix: 16)
          : null) ??
      contactId.hashCode & 0x7FFFFFFF;
}
