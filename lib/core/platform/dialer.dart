import 'package:flutter/services.dart';

/// Opens the phone app with [number] filled in (the user confirms the
/// call). Native side: `MeshEngine.kt` / `AppDelegate.swift`.
class Dialer {
  const Dialer();

  static const _channel = MethodChannel('meshchat/dial');

  /// `false` when the device cannot place calls.
  Future<bool> dial(String number) async {
    try {
      return await _channel.invokeMethod<bool>('dial', {'number': number}) ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
