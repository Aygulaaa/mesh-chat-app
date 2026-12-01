import 'dart:io';

import 'package:battery_plus/battery_plus.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:file_picker/file_picker.dart';

import '../../domain/services/ai_services.dart';

/// RAM, storage, Android version and battery, from device_info_plus and
/// battery_plus.
class DeviceProbeImpl implements DeviceProbe {
  DeviceProbeImpl({DeviceInfoPlugin? info, Battery? battery})
      : _info = info ?? DeviceInfoPlugin(),
        _battery = battery ?? Battery();

  final DeviceInfoPlugin _info;
  final Battery _battery;

  @override
  Future<DeviceProfile> profile() async {
    if (Platform.isAndroid) {
      final a = await _info.androidInfo;
      return DeviceProfile(
        ramMb: a.physicalRamSize,
        freeDiskBytes: a.freeDiskSize,
        androidSdk: a.version.sdkInt,
        isArm64: a.supported64BitAbis.contains('arm64-v8a'),
        isIos: false,
      );
    }
    if (Platform.isIOS) {
      final i = await _info.iosInfo;
      return DeviceProfile(
        ramMb: i.physicalRamSize,
        freeDiskBytes: i.freeDiskSize,
        androidSdk: null,
        isArm64: true,
        isIos: true,
      );
    }
    // Desktop / tests: no gating.
    return const DeviceProfile(
      ramMb: 0,
      freeDiskBytes: 1 << 40,
      androidSdk: 99,
      isArm64: true,
      isIos: false,
    );
  }

  @override
  Future<BatteryInfo> battery() async {
    try {
      final level = await _battery.batteryLevel;
      final state = await _battery.batteryState;
      return BatteryInfo(
        percent: level.clamp(0, 100),
        charging: state == BatteryState.charging || state == BatteryState.full,
      );
    } catch (_) {
      return const BatteryInfo(percent: null, charging: false);
    }
  }
}

/// Lets the user pick a downloaded model file.
abstract interface class ModelFilePicker {
  /// Path of the picked file, or `null` if cancelled.
  Future<String?> pick();

  /// Removes the picker's temporary copies.
  Future<void> cleanup();
}

class ModelFilePickerImpl implements ModelFilePicker {
  @override
  Future<String?> pick() async {
    // `.litertlm` is not a known MIME type, so any file is allowed; the
    // import verifies size and SHA-256 anyway.
    final files = await FilePicker.pickFiles();
    return files.isEmpty ? null : files.first.path;
  }

  @override
  Future<void> cleanup() async {
    try {
      await FilePicker.clearTemporaryFiles();
    } catch (_) {
      // nothing to clean on this platform
    }
  }
}
