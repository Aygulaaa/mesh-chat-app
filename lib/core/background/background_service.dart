import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Android: keeps the app alive in the background (foreground service with
/// a persistent notification) and hands out short wake locks while mesh
/// packets flow.
///
/// iOS needs none of this: the `bluetooth-central` / `bluetooth-peripheral`
/// background modes keep BLE running and wake the app for incoming data.
///
/// Native side: `android/.../MeshEngine.kt` and `MeshRelayService.kt`.
class BackgroundService {
  BackgroundService({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('meshchat/background');

  final MethodChannel _channel;
  bool _running = false;
  DateTime _awakeUntil = DateTime.fromMillisecondsSinceEpoch(0);

  bool get _supported => !kIsWeb && Platform.isAndroid;

  Future<void> start() async {
    if (!_supported || _running) return;
    try {
      await _channel.invokeMethod<bool>('start');
      _running = true;
    } on PlatformException catch (e) {
      // e.g. started from the background on Android 12+, or Bluetooth
      // permission missing on Android 14+. The app still works while open.
      debugPrint('[background] could not start relay service: ${e.message}');
    } on MissingPluginException {
      // tests / unsupported embedder
    }
  }

  Future<void> stop() async {
    if (!_supported || !_running) return;
    _running = false;
    try {
      await _channel.invokeMethod<bool>('stop');
    } catch (_) {}
  }

  /// Keeps the CPU awake for [duration] so in-flight packets are processed
  /// and forwarded instead of waiting for the next wake-up. Calls while a
  /// wake lock still has more than half its time left are dropped, so this
  /// is cheap to call often.
  Future<void> keepAwake(Duration duration) async {
    if (!_supported || !_running) return;
    final now = DateTime.now();
    if (_awakeUntil.difference(now) > duration ~/ 2) return;
    _awakeUntil = now.add(duration);
    try {
      await _channel.invokeMethod<bool>(
        'keepAwake',
        {'ms': duration.inMilliseconds},
      );
    } catch (_) {}
  }
}
