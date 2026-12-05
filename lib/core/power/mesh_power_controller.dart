import 'dart:async';

import '../background/background_service.dart';
import '../lifecycle/app_visibility.dart';
import '../mesh/mesh_node.dart';
import 'power_profile.dart';

/// Switches the mesh between its foreground and background power profiles
/// and keeps the CPU awake only while packets are actually flowing.
///
/// ```
/// app visible ──► PowerProfile.foreground  (fast discovery, snappy links)
/// app hidden  ──► PowerProfile.background  (low-power scan, slow idle links,
///                                           rare announces, CPU may sleep)
/// packets flow in background ──► 20 s wake lock, renewed while they flow
/// ```
class MeshPowerController {
  MeshPowerController({
    required MeshNode node,
    required AppVisibility visibility,
    required BackgroundService background,
  }) : _node = node,
       _visibility = visibility,
       _background = background;

  final MeshNode _node;
  final AppVisibility _visibility;
  final BackgroundService _background;
  final List<StreamSubscription<dynamic>> _subs = [];

  static const _wakeOnTraffic = Duration(seconds: 20);

  void start() {
    if (_subs.isNotEmpty) return;
    _apply(_visibility.isForeground);
    _subs
      ..add(_visibility.foregroundChanges.listen(_apply))
      ..add(
        _node.traffic.listen((_) {
          if (_node.powerProfile == PowerProfile.background) {
            unawaited(_background.keepAwake(_wakeOnTraffic));
          }
        }),
      );
  }

  void _apply(bool foreground) => _node.setPowerProfile(foreground ? PowerProfile.foreground : PowerProfile.background);

  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
  }
}
