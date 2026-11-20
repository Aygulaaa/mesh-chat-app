import 'dart:typed_data';

/// A file the user picked (gallery, camera, file browser).
class PickedMedia {
  const PickedMedia({required this.path, required this.name});
  final String path;
  final String name;
}

/// Opening pickers is a device capability. The domain declares *what* it
/// needs; `data/device/` implements it with image_picker / file_picker.
abstract interface class MediaPicker {
  Future<PickedMedia?> pickImage({required bool fromCamera});
  Future<PickedMedia?> pickVideo({required bool fromCamera});
  Future<PickedMedia?> pickFile();
}

class RecordedVoice {
  const RecordedVoice({
    required this.path,
    required this.durationMs,
    required this.waveform,
  });
  final String path;
  final int durationMs;

  /// Amplitude samples 0–255, for drawing the waveform bubble.
  final Uint8List waveform;
}

abstract interface class VoiceRecorder {
  /// Returns `false` if the microphone permission was denied.
  Future<bool> start();

  /// Live input level 0.0–1.0 while recording.
  Stream<double> get level;

  Future<RecordedVoice?> stop();
  Future<void> cancel();
}
