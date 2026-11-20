import 'dart:convert';
import 'dart:typed_data';

import '../../utils/binary.dart';

/// What is inside an encrypted [PacketType.message]. First byte = kind.
///
/// ```
/// 1 TEXT        utf8 text
/// 2 STICKER     packId(str8) stickerId(str8) emoji(str8)
/// 3 ATTACHMENT  manifest (see AttachmentManifest)
/// ```
sealed class MessageContent {
  const MessageContent();

  static const int _text = 1;
  static const int _sticker = 2;
  static const int _attachment = 3;

  Uint8List encode() {
    final w = ByteWriter();
    switch (this) {
      case TextContent(:final text):
        w
          ..u8(_text)
          ..raw(utf8.encode(text));
      case StickerContent(:final packId, :final stickerId, :final emoji):
        w
          ..u8(_sticker)
          ..str8(packId)
          ..str8(stickerId)
          ..str8(emoji);
      case final AttachmentManifest m:
        w.u8(_attachment);
        m._write(w);
    }
    return w.toBytes();
  }

  /// `null` for unknown kinds or malformed data.
  static MessageContent? decode(Uint8List bytes) {
    if (bytes.isEmpty) return null;
    try {
      final r = ByteReader(bytes);
      return switch (r.u8()) {
        _text => TextContent(utf8.decode(r.rest(), allowMalformed: true)),
        _sticker => StickerContent(
            packId: r.str8(),
            stickerId: r.str8(),
            emoji: r.str8(),
          ),
        _attachment => AttachmentManifest._read(r),
        _ => null,
      };
    } on FormatException {
      return null;
    }
  }
}

class TextContent extends MessageContent {
  const TextContent(this.text);
  final String text;
}

/// A sticker from a bundled pack. Only the id travels over the radio —
/// a few bytes instead of a 50 KB image — because every install ships the
/// same packs.
class StickerContent extends MessageContent {
  const StickerContent({
    required this.packId,
    required this.stickerId,
    required this.emoji,
  });
  final String packId;
  final String stickerId;

  /// Fallback shown if the receiver doesn't have the pack.
  final String emoji;
}

/// Wire codes for attachment kinds.
enum AttachmentWireKind {
  image(1),
  video(2),
  audio(3),
  file(4),
  sticker(5); // custom (user-imported) sticker image

  const AttachmentWireKind(this.code);
  final int code;

  static AttachmentWireKind? fromCode(int c) {
    for (final k in values) {
      if (k.code == c) return k;
    }
    return null;
  }
}

/// Describes a file that follows as encrypted chunks.
///
/// ```
/// kind(1) transferId(16) size(4) chunkSize(2) chunkCount(2) sha256(32)
/// mime(str8) fileName(str8) durationMs(4) width(2) height(2)
/// thumbnail(bytes16) waveform(bytes16) caption(str16)
/// ```
class AttachmentManifest extends MessageContent {
  AttachmentManifest({
    required this.kind,
    required this.transferId,
    required this.sizeBytes,
    required this.chunkSize,
    required this.chunkCount,
    required this.sha256,
    required this.mime,
    required this.fileName,
    this.durationMs = 0,
    this.width = 0,
    this.height = 0,
    Uint8List? thumbnail,
    Uint8List? waveform,
    this.caption = '',
  })  : thumbnail = thumbnail ?? _empty,
        waveform = waveform ?? _empty;

  static final Uint8List _empty = Uint8List(0);

  final AttachmentWireKind kind;
  final Uint8List transferId;
  final int sizeBytes;
  final int chunkSize;
  final int chunkCount;
  final Uint8List sha256;
  final String mime;
  final String fileName;
  final int durationMs;
  final int width;
  final int height;

  /// Tiny JPEG preview (~1–2 KB) shown while the full file is in transit.
  final Uint8List thumbnail;

  /// Voice notes: amplitude samples 0–255 for drawing the waveform.
  final Uint8List waveform;
  final String caption;

  void _write(ByteWriter w) {
    w
      ..u8(kind.code)
      ..raw(transferId)
      ..u32(sizeBytes)
      ..u16(chunkSize)
      ..u16(chunkCount)
      ..raw(sha256)
      ..str8(mime)
      ..str8(fileName)
      ..u32(durationMs)
      ..u16(width.clamp(0, 0xFFFF))
      ..u16(height.clamp(0, 0xFFFF))
      ..bytes16(thumbnail)
      ..bytes16(waveform)
      ..str16(caption);
  }

  static AttachmentManifest? _read(ByteReader r) {
    final kind = AttachmentWireKind.fromCode(r.u8());
    if (kind == null) return null;
    return AttachmentManifest(
      kind: kind,
      transferId: r.raw(16),
      sizeBytes: r.u32(),
      chunkSize: r.u16(),
      chunkCount: r.u16(),
      sha256: r.raw(32),
      mime: r.str8(),
      fileName: r.str8(),
      durationMs: r.u32(),
      width: r.u16(),
      height: r.u16(),
      thumbnail: r.bytes16(),
      waveform: r.bytes16(),
      caption: r.str16(),
    );
  }
}
