import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../../../power/power_profile.dart';
import '../link_layer.dart';
import '../mesh_transport.dart';
import 'ble_central_manager.dart';
import 'ble_peripheral_server.dart';
import 'raw_link.dart';

/// [MeshTransport] over Bluetooth Low Energy — the only radio that works
/// between Android and iPhone.
///
/// Every phone is **both** a BLE central and a BLE peripheral, so any two
/// phones in range can connect regardless of who saw whom first. The
/// handshake and duplicate-link logic live in [LinkLayer] (pure Dart,
/// unit tested); this class only manages the radios.
class BleMeshTransport implements MeshTransport, PowerAwareTransport {
  BleMeshTransport() {
    _central = BleCentralManager(shouldConnect: (id) => _links.shouldConnect(id));
    _central.events.listen(_raw.add);
    _peripheral.events.listen(_raw.add);
    _links = LinkLayer(
      rawEvents: _raw.stream,
      rawSend: _rawSend,
      rawMaxPayload: (id) => id.startsWith('c:')
          ? _central.maxPayload(id)
          : _peripheral.maxPayload(id),
      disconnectCentral: (id, backoff) =>
          _central.disconnect(id, backoff: backoff),
      remoteIdOf: _central.remoteIdOf,
    );
  }

  late final BleCentralManager _central;
  final BlePeripheralServer _peripheral = BlePeripheralServer();
  final _raw = StreamController<RawLinkEvent>.broadcast();
  late final LinkLayer _links;

  final _stateCtrl = StreamController<TransportState>.broadcast();
  TransportState _state = TransportState.stopped;
  StreamSubscription<BluetoothAdapterState>? _adapterSub;
  bool _radiosOn = false;
  bool _askedToTurnOn = false;

  @override
  Stream<LinkEvent> get linkEvents => _links.linkEvents;

  @override
  Stream<LinkFrame> get frames => _links.frames;

  @override
  Stream<TransportState> get state => _stateCtrl.stream;

  @override
  TransportState get currentState => _state;

  @override
  String describeLink(String linkId) => 'Bluetooth LE';

  @override
  void setPowerProfile(PowerProfile profile) =>
      _central.setPowerProfile(profile);

  void _setState(TransportState s) {
    if (_state == s) return;
    _state = s;
    _stateCtrl.add(s);
  }

  @override
  Future<void> start({required Uint8List localNodeId}) async {
    _links.setLocalId(localNodeId);
    _setState(TransportState.starting);

    if (!await FlutterBluePlus.isSupported) {
      _setState(TransportState.unsupported);
      return;
    }

    await _adapterSub?.cancel();
    _adapterSub = FlutterBluePlus.adapterState.listen((s) async {
      if (s == BluetoothAdapterState.on) {
        await _startRadios();
      } else if (s == BluetoothAdapterState.off ||
          s == BluetoothAdapterState.unauthorized) {
        await _stopRadios();
        _setState(TransportState.bluetoothOff);
        if (Platform.isAndroid &&
            s == BluetoothAdapterState.off &&
            !_askedToTurnOn) {
          _askedToTurnOn = true;
          try {
            await FlutterBluePlus.turnOn();
          } catch (_) {/* user declined */}
        }
      }
    });
  }

  @override
  Future<void> stop() async {
    await _adapterSub?.cancel();
    _adapterSub = null;
    await _stopRadios();
    _setState(TransportState.stopped);
  }

  Future<void> _startRadios() async {
    if (_radiosOn) return;
    _radiosOn = true;
    try {
      await _peripheral.start();
    } catch (e) {
      // Some devices cannot advertise. We can still mesh as central only.
      debugPrint('[ble] peripheral start failed: $e');
    }
    try {
      await _central.start();
    } catch (e) {
      debugPrint('[ble] central start failed: $e');
    }
    _setState(TransportState.running);
  }

  Future<void> _stopRadios() async {
    if (!_radiosOn) return;
    _radiosOn = false;
    await _central.stop();
    await _peripheral.stop();
    _links.reset();
  }

  Future<void> _rawSend(String linkId, Uint8List bytes) =>
      linkId.startsWith('c:')
          ? _central.send(linkId, bytes)
          : _peripheral.send(linkId, bytes);

  @override
  int maxFrameSize(String linkId) => _links.maxFrameSize(linkId);

  @override
  Future<void> send(String linkId, Uint8List frame) =>
      _links.send(linkId, frame);
}
