import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../../power/power_profile.dart';
import '../../../utils/bytes.dart';
import '../mesh_transport.dart';

/// Fast, longer-range phone-to-phone links implemented natively:
///
/// | platform | API                         | radios                         |
/// |----------|-----------------------------|--------------------------------|
/// | Android  | Google Nearby Connections   | Bluetooth Classic, BLE, Wi-Fi  |
/// | iOS      | Apple MultipeerConnectivity | Bluetooth, peer-to-peer Wi-Fi  |
///
/// Neither works across platforms (Android ↔ iPhone stays on BLE), which is
/// why this runs *alongside* [BleMeshTransport] inside [MultiTransport].
///
/// Native side: `android/app/src/main/kotlin/.../NearbyMeshChannel.kt`,
/// which advertises the node id as the endpoint name, so no extra handshake
/// is needed. The iOS Multipeer side is not written yet, so the app only
/// uses this transport on Android (see `injection_container.dart`).
///
/// Channel protocol:
///  * methods: `start {node}`, `stop`, `send {peer, bytes}`,
///    `power {background}` (background = stop discovering, keep links)
///  * events:  `{t: up, peer, node, via}`, `{t: down, peer}`,
///             `{t: data, peer, bytes}`, `{t: state, value, message?}`
class NativeP2pTransport implements MeshTransport, PowerAwareTransport {
  NativeP2pTransport({
    MethodChannel method = const MethodChannel('meshchat/p2p'),
    EventChannel events = const EventChannel('meshchat/p2p/events'),
  })  : _method = method,
        _events = events;

  final MethodChannel _method;
  final EventChannel _events;

  final _links = StreamController<LinkEvent>.broadcast();
  final _frames = StreamController<LinkFrame>.broadcast();
  final _stateCtrl = StreamController<TransportState>.broadcast();
  TransportState _state = TransportState.stopped;
  StreamSubscription<dynamic>? _sub;
  final Map<String, String> _via = {}; // linkId → radio description

  /// Both Nearby BYTES payloads (32 KB) and Multipeer messages are large;
  /// mesh packets (≤ 3.8 KB) always fit in one frame.
  static const int _maxFrame = 16 * 1024;

  static String _linkId(String peer) => 'w:$peer';

  @override
  Stream<LinkEvent> get linkEvents => _links.stream;
  @override
  Stream<LinkFrame> get frames => _frames.stream;
  @override
  Stream<TransportState> get state => _stateCtrl.stream;
  @override
  TransportState get currentState => _state;

  void _setState(TransportState s) {
    if (_state == s) return;
    _state = s;
    _stateCtrl.add(s);
  }

  @override
  Future<void> start({required Uint8List localNodeId}) async {
    _setState(TransportState.starting);
    try {
      _sub ??= _events.receiveBroadcastStream().listen(
            _onEvent,
            onError: (Object e) => debugPrint('[p2p] event error: $e'),
          );
      final ok = await _method.invokeMethod<bool>(
        'start',
        {'node': bytesToHex(localNodeId)},
      );
      _setState(ok == true ? TransportState.running : TransportState.unsupported);
    } on MissingPluginException {
      _setState(TransportState.unsupported); // desktop, tests
    } on PlatformException catch (e) {
      debugPrint('[p2p] start failed: ${e.message}');
      _setState(TransportState.unsupported);
    }
  }

  @override
  void setPowerProfile(PowerProfile profile) {
    _method
        .invokeMethod<void>('power', {'background': profile == PowerProfile.background})
        .catchError((Object _) {}); // no native side (iOS, tests)
  }

  @override
  Future<void> stop() async {
    try {
      await _method.invokeMethod<void>('stop');
    } catch (_) {}
    for (final id in _via.keys.toList()) {
      _links.add(LinkDown(id));
    }
    _via.clear();
    _setState(TransportState.stopped);
  }

  void _onEvent(dynamic raw) {
    if (raw is! Map) return;
    final peer = raw['peer'] as String?;
    switch (raw['t']) {
      case 'up':
        final node = (raw['node'] as String?)?.toLowerCase();
        if (peer == null || node == null || !_isNodeId(node)) return;
        _via[_linkId(peer)] = (raw['via'] as String?) ?? 'Wi-Fi';
        _links.add(LinkUp(_linkId(peer), peerNodeIdHex: node));
      case 'down':
        if (peer == null) return;
        if (_via.remove(_linkId(peer)) != null) _links.add(LinkDown(_linkId(peer)));
      case 'data':
        final bytes = raw['bytes'];
        if (peer == null || bytes is! Uint8List) return;
        _frames.add(LinkFrame(_linkId(peer), bytes));
      case 'state':
        final v = raw['value'];
        if (v == 'running') _setState(TransportState.running);
        if (v == 'unsupported') _setState(TransportState.unsupported);
        if (raw['message'] != null) debugPrint('[p2p] ${raw['message']}');
    }
  }

  static bool _isNodeId(String s) =>
      s.length == 16 && RegExp(r'^[0-9a-f]+$').hasMatch(s);

  @override
  int maxFrameSize(String linkId) => _maxFrame;

  @override
  String describeLink(String linkId) => _via[linkId] ?? 'Wi-Fi';

  @override
  Future<void> send(String linkId, Uint8List frame) async {
    await _method.invokeMethod<bool>('send', {
      'peer': linkId.substring(2),
      'bytes': frame,
    });
  }
}
