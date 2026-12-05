import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'package:image/image.dart' as img;
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;
import 'package:video_compress/video_compress.dart';

import '../../../../core/constants/mesh_constants.dart';
import '../../../../core/storage/media_store.dart';
import '../../domain/entities/chat_message.dart';

class MediaTooLargeException implements Exception {
  const MediaTooLargeException(this.sizeBytes);
  final int sizeBytes;
  @override
  String toString() =>
      'File is ${(sizeBytes / 1024 / 1024).toStringAsFixed(1)} MB — the mesh '
      'limit is ${MeshConstants.maxAttachmentBytes ~/ 1024 ~/ 1024} MB';
}

/// A file ready to be transferred: compressed, inside the app sandbox, with
/// metadata and a tiny preview.
class PreparedMedia {
  const PreparedMedia({
    required this.kind,
    required this.path,
    required this.sizeBytes,
    required this.mime,
    required this.fileName,
    this.width = 0,
    this.height = 0,
    this.durationMs = 0,
    this.thumbnail,
    this.poster,
    this.waveform,
  });

  final AttachmentKind kind;
  final String path;
  final int sizeBytes;
  final String mime;
  final String fileName;
  final int width;
  final int height;
  final int durationMs;
  final Uint8List? thumbnail;

  /// Videos: a sharp still for the sender's own bubble. Only [thumbnail]
  /// travels in the manifest; the receiver makes its own poster once the
  /// file has arrived ([MediaProcessor.posterOf]).
  final Uint8List? poster;
  final Uint8List? waveform;
}

/// Turns what the user picked into something that fits through a BLE mesh.
///
/// | kind   | treatment                                                    |
/// |--------|--------------------------------------------------------------|
/// | photo  | JPEG, max 1280 px (typically 80–200 KB), metadata removed    |
/// | video  | max 30 s, 640×480 (≈ 3–4 MB); low preset if still > 5 MB    |
/// | voice  | already small: AAC 24 kbps mono (≈ 3 KB per second)          |
/// | file   | sent as-is; PNG/JPG files keep full quality and show inline  |
///
/// Every attachment carries a ~1–2 KB blurred preview so the bubble appears
/// instantly while the full file is still travelling.
///
/// Photos are resized natively by the picker ([MediaPicker]). If the result
/// is already an upright JPEG of the right size it is sent as it is (only
/// its metadata is stripped), which skips the slow pure-Dart JPEG encode.
class MediaProcessor {
  MediaProcessor(this._store);

  final MediaStore _store;

  /// Bluetooth moves ~10–20 KB/s per hop, so every byte counts: 1280 px
  /// still fills a phone screen and is ~40 % smaller than 1600 px.
  static const imageMaxSide = 1280;
  static const imageQuality = 72;

  /// A picker result bigger than this was not compressed (e.g. a PNG or a
  /// picker that ignored the quality) and gets re-encoded.
  static const _passThroughMaxBytes = 450 * 1024;
  static const _thumbSide = 56;
  static const _posterSide = 480;
  static const _inlineImageMimes = {
    'image/jpeg',
    'image/png',
    'image/webp',
    'image/gif',
  };

  Future<PreparedMedia> prepare(AttachmentDraft d, String transferIdHex) async {
    final original = File(d.path);
    final name = d.fileName ?? p.basename(d.path);
    final mime = lookupMimeType(d.path) ?? 'application/octet-stream';
    var kind = d.kind;

    // A PNG/JPG picked through "File" is shown inline but not recompressed.
    if (kind == AttachmentKind.file && _inlineImageMimes.contains(mime)) {
      kind = AttachmentKind.image;
      final dest = _store.pathForTransfer(transferIdHex, name);
      await _store.copyInto(original.path, dest);
      final info = await _imageInfo(dest);
      return _finish(kind, dest, mime, name, info.$1, info.$2, info.$3);
    }

    switch (kind) {
      case AttachmentKind.image:
        final dest = _store.pathForTransfer(
          transferIdHex,
          '${p.basenameWithoutExtension(name)}.jpg',
        );
        final result = await Isolate.run(
          () => _prepareImage(original.path, dest),
        );
        return _finish(kind, dest, 'image/jpeg', p.basename(dest), result.$1,
            result.$2, result.$3);

      case AttachmentKind.sticker:
        final dest = _store.pathForTransfer(transferIdHex, 'sticker.png');
        await _store.copyInto(original.path, dest);
        final info = await _imageInfo(dest);
        return _finish(kind, dest, 'image/png', 'sticker.png', info.$1,
            info.$2, null);

      case AttachmentKind.video:
        return _prepareVideo(original.path, transferIdHex, name);

      case AttachmentKind.audio:
        final dest = _store.pathForTransfer(transferIdHex, 'voice.m4a');
        await _store.copyInto(original.path, dest);
        return _finish(kind, dest, 'audio/mp4', 'voice.m4a', 0, 0, null,
            durationMs: d.durationMs, waveform: d.waveform);

      case AttachmentKind.file:
        final dest = _store.pathForTransfer(transferIdHex, name);
        await _store.copyInto(original.path, dest);
        return _finish(kind, dest, mime, name, 0, 0, null);
    }
  }

  Future<PreparedMedia> _prepareVideo(
    String source,
    String transferIdHex,
    String name,
  ) async {
    Future<MediaInfo?> compress(VideoQuality q) => VideoCompress.compressVideo(
          source,
          quality: q,
          includeAudio: true,
          frameRate: 24,
          duration: MeshConstants.maxVideoDuration.inSeconds,
        );
    var info = await compress(VideoQuality.Res640x480Quality);
    // video_compress has no bitrate setting, so a loud or high-motion clip
    // can still come out above the limit. One retry at the low preset
    // (Android: 360 px; iOS: AVAssetExportPresetLowQuality) instead of an
    // error after the user already waited.
    if ((info?.filesize ?? 0) > MeshConstants.maxAttachmentBytes) {
      info = await compress(VideoQuality.LowQuality) ?? info;
    }
    final compressed = info?.path ?? source;
    final dest = _store.pathForTransfer(
      transferIdHex,
      '${p.basenameWithoutExtension(name)}.mp4',
    );
    await _store.copyInto(compressed, dest);

    Uint8List? thumb;
    Uint8List? poster;
    try {
      final frame = await VideoCompress.getByteThumbnail(source, quality: 60);
      if (frame != null) {
        (thumb, poster) = await Isolate.run(
          () => (_thumbnailOf(frame), _encodePoster(frame)),
        );
      }
    } catch (_) {}
    await VideoCompress.deleteAllCache();

    return _finish(
      AttachmentKind.video,
      dest,
      'video/mp4',
      p.basename(dest),
      info?.width ?? 0,
      info?.height ?? 0,
      thumb,
      poster: poster,
      durationMs: (info?.duration ?? 0).round(),
    );
  }

  /// A sharp still of a received video, for its bubble. `null` if the
  /// platform cannot decode it.
  Future<Uint8List?> posterOf(String videoPath) async {
    try {
      final frame =
          await VideoCompress.getByteThumbnail(videoPath, quality: 70);
      if (frame == null) return null;
      return await Isolate.run(() => _encodePoster(frame));
    } catch (_) {
      return null;
    }
  }

  Future<PreparedMedia> _finish(
    AttachmentKind kind,
    String path,
    String mime,
    String fileName,
    int width,
    int height,
    Uint8List? thumbnail, {
    Uint8List? poster,
    int durationMs = 0,
    Uint8List? waveform,
  }) async {
    final size = await File(path).length();
    if (size > MeshConstants.maxAttachmentBytes) {
      await _store.delete(path);
      throw MediaTooLargeException(size);
    }
    return PreparedMedia(
      kind: kind,
      path: path,
      sizeBytes: size,
      mime: mime,
      fileName: fileName,
      width: width,
      height: height,
      durationMs: durationMs,
      thumbnail: thumbnail,
      poster: poster,
      waveform: waveform,
    );
  }

  Future<(int, int, Uint8List?)> _imageInfo(String path) =>
      Isolate.run(() {
        final decoded = img.decodeImage(File(path).readAsBytesSync());
        if (decoded == null) return (0, 0, null);
        return (decoded.width, decoded.height, _encodeThumb(decoded));
      });

  // ----- isolate helpers (top-level-safe: only use their arguments) ---------

  /// Decodes once, then either keeps the picker's JPEG as it is or
  /// re-encodes it. Either way the file sent carries no EXIF metadata
  /// (GPS position, camera model, …).
  static (int, int, Uint8List?) _prepareImage(String source, String dest) {
    final bytes = File(source).readAsBytesSync();
    final decoded = img.decodeImage(bytes);
    if (decoded == null) throw const FormatException('Unsupported image');

    final orientation = decoded.exif.imageIfd.orientation ?? 1;
    final isJpeg = bytes.length > 3 && bytes[0] == 0xFF && bytes[1] == 0xD8;
    final longSide = max(decoded.width, decoded.height);
    if (isJpeg &&
        orientation == 1 &&
        longSide <= imageMaxSide &&
        bytes.length <= _passThroughMaxBytes) {
      final stripped = stripJpegMetadata(bytes);
      if (stripped != null) {
        File(dest)
          ..createSync(recursive: true)
          ..writeAsBytesSync(stripped);
        return (decoded.width, decoded.height, _encodeThumb(decoded));
      }
    }

    final oriented = img.bakeOrientation(decoded);
    final resized = oriented.width >= oriented.height
        ? (oriented.width > imageMaxSide
            ? img.copyResize(oriented, width: imageMaxSide)
            : oriented)
        : (oriented.height > imageMaxSide
            ? img.copyResize(oriented, height: imageMaxSide)
            : oriented);
    resized.exif.clear();
    File(dest)
      ..createSync(recursive: true)
      ..writeAsBytesSync(img.encodeJpg(resized, quality: imageQuality));
    return (resized.width, resized.height, _encodeThumb(resized));
  }

  /// The same JPEG without its APP1 (EXIF/XMP) and APP13 (IPTC) segments.
  /// Pixels are untouched. `null` if the file does not parse as a JPEG.
  @visibleForTesting
  static Uint8List? stripJpegMetadata(Uint8List b) {
    if (b.length < 4 || b[0] != 0xFF || b[1] != 0xD8) return null;
    final out = BytesBuilder(copy: false)..add(const [0xFF, 0xD8]);
    var i = 2;
    while (i + 4 <= b.length) {
      if (b[i] != 0xFF) return null;
      final marker = b[i + 1];
      if (marker == 0xFF) {
        i++; // fill byte
        continue;
      }
      // Start of scan: the compressed image data follows to the end.
      if (marker == 0xDA) {
        out.add(Uint8List.sublistView(b, i));
        return out.toBytes();
      }
      final len = (b[i + 2] << 8) | b[i + 3];
      final end = i + 2 + len;
      if (len < 2 || end > b.length) return null;
      if (marker != 0xE1 && marker != 0xED) {
        out.add(Uint8List.sublistView(b, i, end));
      }
      i = end;
    }
    return null;
  }

  static Uint8List? _thumbnailOf(Uint8List bytes) {
    final decoded = img.decodeImage(bytes);
    return decoded == null ? null : _encodeThumb(decoded);
  }

  static Uint8List? _encodePoster(Uint8List bytes) {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return null;
    final resized = decoded.width >= decoded.height
        ? (decoded.width > _posterSide
            ? img.copyResize(decoded, width: _posterSide)
            : decoded)
        : (decoded.height > _posterSide
            ? img.copyResize(decoded, height: _posterSide)
            : decoded);
    return img.encodeJpg(resized, quality: 75);
  }

  /// Small JPEG preview, guaranteed to fit in the manifest packet.
  static Uint8List? _encodeThumb(img.Image source) {
    final thumb = source.width >= source.height
        ? img.copyResize(source, width: _thumbSide)
        : img.copyResize(source, height: _thumbSide);
    for (var q = 70; q >= 20; q -= 10) {
      final bytes = img.encodeJpg(thumb, quality: q);
      if (bytes.length <= MeshConstants.maxThumbnailBytes) return bytes;
    }
    return null;
  }
}
