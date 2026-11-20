import 'dart:io' show Platform;

import 'package:device_info_plus/device_info_plus.dart';
import 'package:permission_handler/permission_handler.dart';

/// Runtime permissions needed for BLE.
///
/// * Android 12+ (API 31+): BLUETOOTH_SCAN, BLUETOOTH_CONNECT,
///   BLUETOOTH_ADVERTISE ("Nearby devices").
/// * Android 6–11: scanning requires location permission.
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

    final results = await permissions.request();
    return results.values.every((s) => s.isGranted || s.isLimited);
  }

  Future<void> openSettings() => openAppSettings();
}
