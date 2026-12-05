import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../../../core/constants/ai_constants.dart';
import '../../../../core/error/failures.dart';
import '../../../../core/utils/result.dart';
import '../../domain/entities/ai_model_spec.dart';
import '../../domain/model_catalog.dart';
import '../../domain/repositories/ai_repositories.dart';
import '../../domain/services/ai_services.dart';

/// Imports model files the user downloaded in a browser.
///
/// ```
/// picked file ─► size check (instant) ─► SHA-256 in a background isolate
///             ─► rename into <app support>/models/ ─► installed
/// ```
/// The picker already copied the file into app-private storage, so it is
/// moved, not copied again. A file is "installed" when it exists in the
/// models folder with the catalog size (it was hashed before it got there).
class ModelRepositoryImpl implements ModelRepository {
  ModelRepositoryImpl({
    required Directory modelsDir,
    required DeviceProbe device,
    required Future<void> Function(AiModelSpec spec) onDelete,
  }) : _dir = modelsDir,
       _device = device,
       _onDelete = onDelete {
    for (final m in ModelCatalog.all) {
      _states[m.id] = _onDisk(m) ? const ModelInstalled() : const ModelNotInstalled();
    }
  }

  final Directory _dir;
  final DeviceProbe _device;
  final Future<void> Function(AiModelSpec spec) _onDelete;
  final Map<String, ModelInstallState> _states = {};
  final Map<String, Isolate> _hashing = {};
  final Set<String> _cancelled = {};
  final _changes = StreamController<Map<String, ModelInstallState>>.broadcast();

  String pathOf(AiModelSpec spec) => p.join(_dir.path, spec.fileName);

  bool _onDisk(AiModelSpec m) {
    final f = File(pathOf(m));
    return f.existsSync() && f.lengthSync() == m.sizeBytes;
  }

  @override
  Map<String, ModelInstallState> get states => Map.unmodifiable(_states);

  @override
  Stream<Map<String, ModelInstallState>> watchStates() async* {
    yield states;
    yield* _changes.stream;
  }

  @override
  bool isInstalled(String modelId) => _states[modelId] is ModelInstalled;

  @override
  Future<DeviceProfile> deviceProfile() => _device.profile();

  @override
  Future<LocalAiSupport> localSupport() async => localAiSupport(await _device.profile());

  void _set(String id, ModelInstallState s) {
    _states[id] = s;
    if (!_changes.isClosed) _changes.add(states);
  }

  @override
  Future<Result<void>> importModel(AiModelSpec spec, String path) async {
    final source = File(path);
    if (!source.existsSync()) {
      return const Result.err(NotFoundFailure('The picked file is gone. Pick it again.'));
    }
    final size = await source.length();
    if (size != spec.sizeBytes) {
      return Result.err(
        ValidationFailure(
          'This is not the ${spec.displayName} file: expected ${spec.fileName} '
          '(${_mb(spec.sizeBytes)}), got ${p.basename(path)} (${_mb(size)}).',
        ),
      );
    }
    final profile = await _device.profile();
    // The picked copy already occupies the space; only the engine cache
    // needs headroom.
    final needed = (spec.sizeBytes * (AiConstants.importDiskHeadroom - 1)).round();
    if (profile.freeDiskBytes > 0 && profile.freeDiskBytes < needed) {
      return Result.err(StorageFailure('Not enough free space: ${_mb(needed)} more needed.'));
    }

    _cancelled.remove(spec.id);
    _set(spec.id, const ModelImporting(0));
    final String digest;
    try {
      digest = await _sha256InIsolate(spec.id, path, size);
    } on _Cancelled {
      _set(spec.id, _onDisk(spec) ? const ModelInstalled() : const ModelNotInstalled());
      return const Result.err(ValidationFailure('Import cancelled'));
    } catch (e) {
      _set(spec.id, ModelImportFailed('$e'));
      return Result.err(StorageFailure('Could not read the file: $e'));
    }
    _set(spec.id, const ModelVerifying());
    if (digest != spec.sha256) {
      const msg =
          'The file is damaged or a different version (checksum mismatch). '
          'Download it again from the link.';
      _set(spec.id, const ModelImportFailed(msg));
      return const Result.err(ValidationFailure(msg));
    }

    try {
      await _dir.create(recursive: true);
      final dest = pathOf(spec);
      try {
        await source.rename(dest);
      } on FileSystemException {
        // Different volume: copy, then remove the original.
        await source.copy(dest);
        await source.delete();
      }
    } catch (e) {
      _set(spec.id, ModelImportFailed('Could not save the model: $e'));
      return Result.err(StorageFailure('Could not save the model: $e'));
    }
    _set(spec.id, const ModelInstalled());
    return const Result.ok(null);
  }

  @override
  void cancelImport(String modelId) {
    _cancelled.add(modelId);
    _hashing.remove(modelId)?.kill(priority: Isolate.immediate);
  }

  @override
  Future<Result<void>> deleteModel(AiModelSpec spec) async {
    try {
      await _onDelete(spec);
      final f = File(pathOf(spec));
      if (f.existsSync()) await f.delete();
      _set(spec.id, const ModelNotInstalled());
      return const Result.ok(null);
    } catch (e) {
      return Result.err(StorageFailure('Could not delete: $e'));
    }
  }

  /// SHA-256 of a large file without blocking the UI isolate, reporting
  /// progress as [ModelImporting].
  Future<String> _sha256InIsolate(String id, String path, int size) async {
    final port = ReceivePort();
    final exit = ReceivePort();
    final done = Completer<String>();
    port.listen((msg) {
      if (msg is double) {
        _set(id, ModelImporting(msg));
      } else if (msg is String) {
        if (!done.isCompleted) done.complete(msg);
      } else if (msg is List && !done.isCompleted) {
        done.completeError(Exception(msg.first));
      }
    });
    exit.listen((_) {
      if (!done.isCompleted) {
        done.completeError(_cancelled.contains(id) ? _Cancelled() : Exception('Hashing stopped'));
      }
    });
    final iso = await Isolate.spawn(
      _hashEntry,
      (port.sendPort, path, size),
      onExit: exit.sendPort,
      onError: port.sendPort,
    );
    _hashing[id] = iso;
    if (_cancelled.contains(id)) iso.kill(priority: Isolate.immediate);
    try {
      return await done.future;
    } finally {
      _hashing.remove(id);
      port.close();
      exit.close();
    }
  }

  static Future<void> _hashEntry((SendPort, String, int) args) async {
    final (out, path, size) = args;
    final result = _DigestSink();
    final sink = sha256.startChunkedConversion(result);
    var read = 0;
    var lastReport = 0.0;
    await for (final chunk in File(path).openRead()) {
      sink.add(chunk);
      read += chunk.length;
      final progress = size == 0 ? 1.0 : read / size;
      if (progress - lastReport >= 0.01) {
        lastReport = progress;
        out.send(progress);
      }
    }
    sink.close();
    out.send(result.value.toString());
  }

  static String _mb(int bytes) => '${(bytes / (1024 * 1024)).toStringAsFixed(0)} MB';

  Future<void> dispose() => _changes.close();
}

class _Cancelled implements Exception {}

class _DigestSink implements Sink<Digest> {
  late Digest value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}
