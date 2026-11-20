import 'dart:async';

import 'package:flutter/widgets.dart';

/// Knows whether the user is actually looking at the app, and which chat is
/// on screen.
///
/// Used for three things:
///  * **read receipts**: a message only counts as read when its chat is open
///    *and* the app is in the foreground;
///  * **notifications**: shown unless the user is looking at that very chat;
///  * **battery**: the radio switches to a low-power profile in background.
class AppVisibility with WidgetsBindingObserver {
  AppVisibility() {
    WidgetsBinding.instance.addObserver(this);
    final s = WidgetsBinding.instance.lifecycleState;
    _foreground = _isForeground(s);
    _resumed = s == null || s == AppLifecycleState.resumed;
  }

  bool _foreground = true;
  bool _resumed = true;
  final _focus = StreamController<void>.broadcast();

  /// Chat screens, bottom to top (a notification tap can push a second chat
  /// on top of the first one).
  final List<String> _openChats = [];
  final _changes = StreamController<bool>.broadcast();

  /// True while the app is visible and focused.
  bool get isForeground => _foreground;

  /// Emits [isForeground] whenever it changes.
  Stream<bool> get foregroundChanges => _changes.stream;

  /// Fires when what the user sees may have changed: the app came back to
  /// the front, or the chat on top changed. Chats use it to mark messages
  /// that arrived meanwhile as read.
  Stream<void> get focusChanges => _focus.stream;

  /// Contact id of the chat on screen, if any.
  String? get openChatId => _openChats.isEmpty ? null : _openChats.last;

  /// True if the user is looking at the chat with [contactId] right now.
  /// Stricter than [isForeground]: the notification shade or app switcher
  /// covering the chat does not count as reading it.
  bool isViewingChat(String contactId) =>
      _resumed && openChatId == contactId;

  void chatOpened(String contactId) {
    _openChats.add(contactId);
    _focus.add(null);
  }

  void chatClosed(String contactId) {
    final i = _openChats.lastIndexOf(contactId);
    if (i < 0) return;
    _openChats.removeAt(i);
    _focus.add(null);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final wasResumed = _resumed;
    _resumed = state == AppLifecycleState.resumed;
    if (_resumed && !wasResumed) _focus.add(null);
    final fg = _isForeground(state);
    if (fg == _foreground) return;
    _foreground = fg;
    _changes.add(fg);
  }

  /// `inactive` (notification shade pulled down, app switcher) still counts
  /// as foreground so the radio does not flap between profiles.
  static bool _isForeground(AppLifecycleState? s) =>
      s == null ||
      s == AppLifecycleState.resumed ||
      s == AppLifecycleState.inactive;
}
