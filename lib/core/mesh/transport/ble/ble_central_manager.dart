import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../../../constants/mesh_constants.dart';
import '../../../power/power_profile.dart';
import 'raw_link.dart';

class _CentralLink {
  _CentralLink(this.device);

  final BluetoothDevice device;
  BluetoothCharacteristic? characteristic;

  /// The peer accepts writes without response (see [BleCentralManager]).
  bool fastWrites = false;
  final SerialQueue queue = SerialQueue();
  final List<StreamSubscription<dynamic>> subs = [];
  bool ready = false;

  // Adaptive connection priority (Android): see _noteTraffic.
  ConnectionPriority? priority;
  int windowBytes = 0;
  DateTime windowStart = DateTime.now();
  DateTime lastBusyAt = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? idleTimer;
}

/// The **central** (GATT client) half of a phone.
///
/// Continuously scans for other phones advertising
/// [MeshConstants.serviceUuid], connects to them, subscribes to indications
/// and exposes each connection as a raw link (`c:<remoteId>`).
///
/// Data we send travels as GATT *writes without response* when the peer
/// supports them (every version of this app does). The BLE link layer
/// still acknowledges and retransmits every radio packet, so nothing is lost
/// over the air, but several writes fit into one connection event instead
/// of one write per round trip: files move several times faster.
/// flutter_blue_plus waits until the stack has accepted each write, which
/// keeps the flow control. Peers without the property get writes with
/// response. A frame that is still lost (receiver overloaded) is recovered
/// by the layers above: chunk requests for files, the outbox for messages.
///
/// ### Battery
/// Scanning is the most expensive thing a BLE app does, so:
///  * the scan uses a hardware filter on our service UUID (offloaded to the
///    Bluetooth chip; the CPU only wakes for mesh phones);
///  * in [PowerProfile.background] it switches to Android's low-power scan
///    mode (≈ 0.5 s every 5 s, duty cycled by the chip) and stops reporting
///    devices it has already seen;
///  * it stops completely while all connection slots are in use;
///  * idle connections use a slow connection interval, and only links that
///    are moving a file are switched to high priority.
class BleCentralManager {
  BleCentralManager({required this.shouldConnect});

  /// Lets the transport veto connections (e.g. to a node we already have a
  /// link to through our peripheral side).
  final bool Function(String remoteId) shouldConnect;

  static final Guid _serviceGuid = Guid(MeshConstants.serviceUuid);
  static final Guid _charGuid = Guid(MeshConstants.dataCharacteristicUuid);

  final _events = StreamController<RawLinkEvent>.broadcast();
  final Map<String, _CentralLink> _links = {};
  final Set<String> _connecting = {};
  final Map<String, DateTime> _backoffUntil = {};

  StreamSubscription<List<ScanResult>>? _scanSub;
  Timer? _scanRestartTimer;
  bool _running = false;

  PowerProfile _profile = PowerProfile.foreground;
  bool _scanning = false;

  /// Android silently ignores a scan start if an app starts more than five
  /// scans in 30 s, so starts are spaced at least this far apart.
  static const _minScanGap = Duration(milliseconds: 6500);
  DateTime _lastScanStart = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _deferredScan;

  /// A link moving more than this per [_trafficWindow] counts as busy.
  static const _busyBytes = 6 * 1024;
  static const _trafficWindow = Duration(seconds: 2);

  /// A busy link drops back to its idle priority after this long.
  static const _idleAfter = Duration(seconds: 10);

  Stream<RawLinkEvent> get events => _events.stream;

  static String linkIdFor(String remoteId) => 'c:$remoteId';

  Future<void> start() async {
    if (_running) return;
    _running = true;
    FlutterBluePlus.setLogLevel(LogLevel.warning, color: false);

    _scanSub = FlutterBluePlus.onScanResults.listen(
      _onScanResults,
      onError: (Object e) => debugPrint('[central] scan error: $e'),
    );
    await _startScan();
    _scanRestartTimer = Timer.periodic(
      MeshConstants.scanRestartInterval,
      (_) => _restartScan(),
    );
  }

  Future<void> stop() async {
    _running = false;
    _scanRestartTimer?.cancel();
    _scanRestartTimer = null;
    _deferredScan?.cancel();
    _deferredScan = null;
    await _scanSub?.cancel();
    _scanSub = null;
    await _stopScan();
    for (final id in _links.keys.toList()) {
      await disconnect(id);
    }
  }

  /// Switches scan mode and idle connection priority.
  void setPowerProfile(PowerProfile profile) {
    if (_profile == profile) return;
    _profile = profile;
    debugPrint('[central] power profile: ${profile.name}');
    if (_running && _scanning) unawaited(_restartScan());
    for (final link in _links.values) {
      if (link.idleTimer == null) unawaited(_setPriority(link, _idlePriority));
    }
  }

  bool get _slotsFull =>
      _links.length + _connecting.length >= MeshConstants.maxCentralConnections;

  Future<void> _startScan() async {
    if (!_running || _slotsFull) return;
    final wait = _minScanGap - DateTime.now().difference(_lastScanStart);
    if (wait > Duration.zero) {
      _deferredScan ??= Timer(wait, () {
        _deferredScan = null;
        unawaited(_startScan());
      });
      return;
    }
    final background = _profile == PowerProfile.background;
    try {
      _lastScanStart = DateTime.now();
      await FlutterBluePlus.startScan(
        withServices: [_serviceGuid],
        // Foreground: keep reporting devices we have already seen so we
        // reconnect right after they drop out. Background: report each
        // device once (de-duplicated natively, so the app is not woken for
        // every advertisement) and restart the scan when a link drops.
        continuousUpdates: !background,
        continuousDivisor: 3,
        androidScanMode:
            background ? AndroidScanMode.lowPower : AndroidScanMode.lowLatency,
        // Location permission is requested anyway (Nearby needs it), and
        // some phones filter BLE results without it.
        androidUsesFineLocation: true,
      );
      _scanning = true;
    } catch (e) {
      debugPrint('[central] startScan failed: $e');
    }
  }

  Future<void> _stopScan() async {
    _scanning = false;
    try {
      await FlutterBluePlus.stopScan();
    } catch (_) {}
  }

  Future<void> _restartScan() async {
    await _stopScan();
    await _startScan();
  }

  /// Scan again if a slot is free and we're not already scanning.
  void _resumeScanIfNeeded({bool restart = false}) {
    if (!_running || _slotsFull) return;
    if (!_scanning) {
      unawaited(_startScan());
    } else if (restart && _profile == PowerProfile.background) {
      // De-duplicated scans would never report the device that just
      // dropped out again; a restart clears the "already seen" list.
      unawaited(_restartScan());
    }
  }

  void _onScanResults(List<ScanResult> results) {
    for (final r in results) {
      final remoteId = r.device.remoteId.str;
      final linkId = linkIdFor(remoteId);
      if (_links.containsKey(linkId) || _connecting.contains(remoteId)) {
        continue;
      }
      if (!r.advertisementData.connectable) continue;
      final backoff = _backoffUntil[remoteId];
      if (backoff != null && DateTime.now().isBefore(backoff)) continue;
      if (_slotsFull) {
        // Nobody else can be connected right now: stop paying for the scan.
        unawaited(_stopScan());
        return;
      }
      if (!shouldConnect(remoteId)) continue;
      unawaited(_connect(r.device));
    }
  }

  Future<void> _connect(BluetoothDevice device) async {
    final remoteId = device.remoteId.str;
    final linkId = linkIdFor(remoteId);
    _connecting.add(remoteId);
    final link = _CentralLink(device);
    try {
      await device.connect(
        // flutter_blue_plus 2.x requires a license choice. `nonprofit` covers
        // personal / educational / non-profit use. A commercial app needs a
        // commercial license (see the package LICENSE).
        license: License.nonprofit,
        timeout: const Duration(seconds: 12),
        mtu: 512, // Android: negotiate a big MTU. iOS negotiates by itself.
      );

      final stateSub = device.connectionState.listen((s) {
        if (s == BluetoothConnectionState.disconnected) {
          _onDisconnected(linkId);
        }
      });
      link.subs.add(stateSub);

      final services = await device.discoverServices(timeout: 10);
      BluetoothCharacteristic? ch;
      for (final s in services) {
        if (s.uuid != _serviceGuid) continue;
        for (final c in s.characteristics) {
          if (c.uuid == _charGuid) ch = c;
        }
      }
      if (ch == null) {
        throw StateError('Mesh characteristic not found on $remoteId');
      }
      link.characteristic = ch;
      link.fastWrites = ch.properties.writeWithoutResponse;

      final dataSub = ch.onValueReceived.listen((value) {
        _noteTraffic(link, value.length);
        _events.add(RawLinkData(linkId, Uint8List.fromList(value)));
      });
      link.subs.add(dataSub);
      // The characteristic only declares `indicate`, so this enables
      // indications (acknowledged notifications).
      await ch.setNotifyValue(true, timeout: 10);

      link.ready = true;
      _links[linkId] = link;
      _connecting.remove(remoteId);
      _events.add(RawLinkConnected(linkId, LinkRole.central));
      unawaited(_setPriority(link, _idlePriority));
      if (_slotsFull) unawaited(_stopScan());
    } catch (e) {
      debugPrint('[central] connect to $remoteId failed: $e');
      _connecting.remove(remoteId);
      _backoffUntil[remoteId] =
          DateTime.now().add(MeshConstants.connectBackoff);
      for (final s in link.subs) {
        await s.cancel();
      }
      try {
        await device.disconnect();
      } catch (_) {}
      _resumeScanIfNeeded();
    }
  }

  void _onDisconnected(String linkId) {
    final link = _links.remove(linkId);
    if (link == null) return;
    link.idleTimer?.cancel();
    for (final s in link.subs) {
      s.cancel();
    }
    _events.add(RawLinkDisconnected(linkId));
    _resumeScanIfNeeded(restart: true);
  }

  // ---------------------------------------------------------------------------
  // Adaptive connection priority (Android only; iOS manages it itself).

  ConnectionPriority get _idlePriority => _profile == PowerProfile.background
      ? ConnectionPriority.lowPower
      : ConnectionPriority.balanced;

  /// Counts bytes per link. A link moving a file is switched to high
  /// priority (short connection interval = fast) and back to its idle
  /// priority [_idleAfter] after the traffic stops. Chat messages are small
  /// and never trigger it.
  void _noteTraffic(_CentralLink link, int bytes) {
    final now = DateTime.now();
    if (now.difference(link.windowStart) > _trafficWindow) {
      link
        ..windowStart = now
        ..windowBytes = 0;
    }
    link.windowBytes += bytes;
    if (link.windowBytes < _busyBytes) return;
    // Re-arm the idle timer at most once a second, not per frame.
    if (now.difference(link.lastBusyAt) < const Duration(seconds: 1)) return;
    link.lastBusyAt = now;
    if (link.priority != ConnectionPriority.high) {
      unawaited(_setPriority(link, ConnectionPriority.high));
    }
    link.idleTimer?.cancel();
    link.idleTimer = Timer(_idleAfter, () {
      link.idleTimer = null;
      unawaited(_setPriority(link, _idlePriority));
    });
  }

  Future<void> _setPriority(_CentralLink link, ConnectionPriority p) async {
    if (!Platform.isAndroid || link.priority == p) return;
    link.priority = p;
    try {
      await link.device.requestConnectionPriority(connectionPriorityRequest: p);
    } catch (e) {
      debugPrint('[central] connection priority $p failed: $e');
    }
  }

  /// Bytes that fit in one write on this link.
  int maxPayload(String linkId) {
    final link = _links[linkId];
    if (link == null) return 20;
    return (link.device.mtuNow - 3).clamp(20, 512);
  }

  Future<void> send(String linkId, Uint8List data) {
    final link = _links[linkId];
    final ch = link?.characteristic;
    if (link == null || ch == null || !link.ready) {
      return Future.error(StateError('Link $linkId not connected'));
    }
    _noteTraffic(link, data.length);
    return link.queue.run(() => ch.write(data, withoutResponse: link.fastWrites));
  }

  /// Disconnects and avoids reconnecting to [linkId] for a while.
  Future<void> disconnect(String linkId, {Duration? backoff}) async {
    final link = _links[linkId];
    if (link == null) return;
    final remoteId = link.device.remoteId.str;
    if (backoff != null) {
      _backoffUntil[remoteId] = DateTime.now().add(backoff);
    }
    try {
      await link.device.disconnect();
    } catch (_) {}
    _onDisconnected(linkId);
  }

  String? remoteIdOf(String linkId) => _links[linkId]?.device.remoteId.str;
}
