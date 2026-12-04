import 'dart:async';
import 'dart:io' show Platform;

import 'package:ble_peripheral/ble_peripheral.dart';
import 'package:flutter/foundation.dart';

import '../../../constants/mesh_constants.dart';
import 'raw_link.dart';

/// The **peripheral** (GATT server) half of a phone.
///
/// Advertises [MeshConstants.serviceUuid] so other phones can find us, and
/// hosts one characteristic:
///  * other phones *write* frames into it  → we receive data
///  * we *indicate* frames on it          → we send data
///
/// Each subscribed central becomes a raw link (`p:<deviceId>`).
class BlePeripheralServer {
  final _events = StreamController<RawLinkEvent>.broadcast();
  final Set<String> _subscribed = {};
  final Map<String, int> _payloadSize = {};
  final Map<String, SerialQueue> _queues = {};
  bool _initialised = false;
  bool _running = false;

  Stream<RawLinkEvent> get events => _events.stream;

  static String linkIdFor(String deviceId) => 'p:$deviceId';
  static String _deviceOf(String linkId) => linkId.substring(2);

  Future<void> start() async {
    if (_running) return;
    if (!_initialised) {
      await BlePeripheral.initialize();
      _registerCallbacks();
      _initialised = true;
    }
    await BlePeripheral.clearServices();
    await BlePeripheral.addService(
      BleService(
        uuid: MeshConstants.serviceUuid,
        primary: true,
        characteristics: [
          BleCharacteristic(
            uuid: MeshConstants.dataCharacteristicUuid,
            properties: [
              CharacteristicProperties.write.index,
              CharacteristicProperties.writeWithoutResponse.index,
              // Only `indicate` (not `notify`): the Android plugin always
              // sends indications, so centrals must subscribe for them.
              CharacteristicProperties.indicate.index,
            ],
            permissions: [
              AttributePermissions.readable.index,
              AttributePermissions.writeable.index,
            ],
            value: null,
          ),
        ],
      ),
      timeout: const Duration(seconds: 5),
    );
    // No localName: on Android the plugin would rename the phone's Bluetooth
    // adapter and the 128-bit UUID + name would exceed the 31-byte
    // advertisement limit. Nodes identify each other via a HELLO handshake.
    await BlePeripheral.startAdvertising(
      services: [MeshConstants.serviceUuid],
    );
    _running = true;
  }

  Future<void> stop() async {
    _running = false;
    try {
      await BlePeripheral.stopAdvertising();
      await BlePeripheral.clearServices();
    } catch (e) {
      debugPrint('[peripheral] stop failed: $e');
    }
    for (final d in _subscribed.toList()) {
      _drop(d);
    }
  }

  void _registerCallbacks() {
    BlePeripheral.setAdvertisingStatusUpdateCallback((advertising, error) {
      if (error != null) debugPrint('[peripheral] advertising error: $error');
    });

    // Both platforms: a central enabling indications = link ready.
    BlePeripheral.setCharacteristicSubscriptionChangeCallback(
      (deviceId, characteristicId, isSubscribed, name) {
        if (!_isOurChar(characteristicId)) return;
        if (isSubscribed) {
          if (_subscribed.add(deviceId)) {
            _queues[deviceId] = SerialQueue();
            _events.add(
              RawLinkConnected(linkIdFor(deviceId), LinkRole.peripheral),
            );
          }
        } else {
          _drop(deviceId);
        }
      },
    );

    // Android only: physical disconnects.
    BlePeripheral.setConnectionStateChangeCallback((deviceId, connected) {
      if (!connected) _drop(deviceId);
    });

    BlePeripheral.setMtuChangeCallback((deviceId, mtu) {
      // Apple reports `maximumUpdateValueLength` (already the payload size);
      // Android reports the raw ATT MTU (payload = MTU - 3).
      final payload = (Platform.isIOS || Platform.isMacOS) ? mtu : mtu - 3;
      _payloadSize[deviceId] = payload.clamp(20, 512);
    });

    BlePeripheral.setWriteRequestCallback(
      (deviceId, characteristicId, offset, value) {
        if (_isOurChar(characteristicId) && value != null && value.isNotEmpty) {
          if (!_subscribed.contains(deviceId)) {
            // Data before subscription (some stacks do this): treat the
            // write as the connection signal.
            _subscribed.add(deviceId);
            _queues[deviceId] = SerialQueue();
            _events.add(
              RawLinkConnected(linkIdFor(deviceId), LinkRole.peripheral),
            );
          }
          _events.add(
            RawLinkData(linkIdFor(deviceId), Uint8List.fromList(value)),
          );
        }
        return null; // plugin answers GATT_SUCCESS
      },
    );
  }

  bool _isOurChar(String id) =>
      id.toLowerCase() == MeshConstants.dataCharacteristicUuid.toLowerCase();

  void _drop(String deviceId) {
    if (!_subscribed.remove(deviceId)) return;
    _queues.remove(deviceId);
    _payloadSize.remove(deviceId);
    _events.add(RawLinkDisconnected(linkIdFor(deviceId)));
  }

  int maxPayload(String linkId) => _payloadSize[_deviceOf(linkId)] ?? 20;

  /// Sends one frame as an indication.
  ///
  /// The vendored plugin completes `updateCharacteristic` only once the
  /// platform has taken the value (Android: `onNotificationSent`; Apple:
  /// `updateValue` returned true, else it retries when the queue drains), so
  /// awaiting it is the flow control: frames go out as fast as the
  /// connection allows, with no fixed sleep between them.
  Future<void> send(String linkId, Uint8List data) {
    final deviceId = _deviceOf(linkId);
    final q = _queues[deviceId];
    if (q == null || !_running) {
      return Future.error(StateError('Link $linkId not connected'));
    }
    return q.run(
      () => BlePeripheral.updateCharacteristic(
        characteristicId: MeshConstants.dataCharacteristicUuid,
        value: data,
        deviceId: deviceId,
      ),
    );
  }
}
