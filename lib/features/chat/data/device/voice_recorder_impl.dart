import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../../../../core/constants/mesh_constants.dart';
import '../../domain/services/device_media.dart';

/// Voice notes tuned for a low-bandwidth mesh: AAC-LC, mono, 16 kHz,
/// 24 kbit/s ≈ 3 KB per second (a 30 s note is ~90 KB — about 45 chunks).
class VoiceRecorderImpl implements VoiceRecorder {
  AudioRecorder? _recorder;
  StreamSubscription<Amplitude>? _ampSub;
  final _level = StreamController<double>.broadcast();
  final List<double> _samples = [];
  DateTime? _startedAt;
  Timer? _limit;

  static const _waveformBars = 48;

  @override
  Stream<double> get level => _level.stream;

  @override
  Future<bool> start() async {
    final rec = _recorder ??= AudioRecorder();
    if (!await rec.hasPermission()) return false;

    final dir = await getTemporaryDirectory();
    final path = p.join(
      dir.path,
      'voice_${DateTime.now().millisecondsSinceEpoch}.m4a',
    );
    _samples.clear();
    await rec.start(
      const RecordConfig(
        encoder: AudioEncoder.aacLc,
        bitRate: 24000,
        sampleRate: 16000,
        numChannels: 1,
        noiseSuppress: true,
        echoCancel: true,
      ),
      path: path,
    );
    _startedAt = DateTime.now();
    _ampSub = rec
        .onAmplitudeChanged(const Duration(milliseconds: 80))
        .listen((a) {
      // dBFS (-160..0) → 0..1 with a usable range of about 50 dB.
      final v = ((a.current + 50) / 50).clamp(0.0, 1.0);
      _samples.add(v);
      _level.add(v);
    });
    _limit = Timer(MeshConstants.maxVoiceDuration, stop);
    return true;
  }

  @override
  Future<RecordedVoice?> stop() async {
    final rec = _recorder;
    if (rec == null || _startedAt == null) return null;
    _limit?.cancel();
    await _ampSub?.cancel();
    final path = await rec.stop();
    final duration = DateTime.now().difference(_startedAt!).inMilliseconds;
    _startedAt = null;
    if (path == null) return null;
    return RecordedVoice(
      path: path,
      durationMs: duration,
      waveform: _downsample(_samples, _waveformBars),
    );
  }

  @override
  Future<void> cancel() async {
    _limit?.cancel();
    await _ampSub?.cancel();
    _startedAt = null;
    await _recorder?.cancel();
  }

  static Uint8List _downsample(List<double> samples, int bars) {
    if (samples.isEmpty) return Uint8List(bars);
    final out = Uint8List(bars);
    for (var i = 0; i < bars; i++) {
      final from = (i * samples.length / bars).floor();
      final to = max(from + 1, ((i + 1) * samples.length / bars).floor());
      var peak = 0.0;
      for (var j = from; j < to && j < samples.length; j++) {
        peak = max(peak, samples[j]);
      }
      out[i] = (peak * 255).round();
    }
    return out;
  }
}
