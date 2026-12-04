import 'dart:io' show Platform;

import 'package:device_info_plus/device_info_plus.dart';
import 'package:permission_handler/permission_handler.dart';

/// Runtime permissions needed for BLE.
///
/// * Android 12+ (API 31+): BLUETOOTH_SCAN, BLUETOOTH_CONNECT,
///   BLUETOOTH_ADVERTISE ("Nearby devices").
/// * Android 6–11: scanning requires location permission.
/// * Android 13+ (API 33+): NEARBY_WIFI_DEVICES for the faster Nearby
///   (Wi-Fi) links between Android phones. Optional: if it is refused the
///   mesh still runs over Bluetooth LE, so it does not affect the result.
/// * iOS: the system shows the Bluetooth prompt itself the first time
///   CoreBluetooth is used, so nothing to request here.
class PermissionService {
  Future<bool> requestBluetoothPermissions() async {
    if (!Platform.isAndroid) return true;

    final sdk = (await DeviceInfoPlugin().androidInfo).version.sdkInt;
    final permissions = sdk >= 31
        ? [
            Permission.bluetoothScan,
            Permission.bluetoothConnect,
            Permission.bluetoothAdvertise,
          ]
        : [Permission.locationWhenInUse];

    final optional = sdk >= 33 ? [Permission.nearbyWifiDevices] : <Permission>[];

    final results = await [...permissions, ...optional].request();
    return permissions.every((p) {
      final s = results[p];
      return s != null && (s.isGranted || s.isLimited);
    });
  }

  Future<void> openSettings() => openAppSettings();
}
