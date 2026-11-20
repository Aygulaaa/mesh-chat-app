import 'package:equatable/equatable.dart';

enum StickerFormat {
  /// Bundled raster image (Fluent Emoji 3D).
  png,

  /// Bundled vector image (Blobmoji).
  svg,

  /// A user-imported image stored on this phone.
  file,
}

class Sticker extends Equatable {
  const Sticker({
    required this.packId,
    required this.id,
    required this.emoji,
    required this.source,
    required this.format,
  });

  final String packId;
  final String id;

  /// Closest emoji, used in chat previews and as a fallback.
  final String emoji;

  /// Asset path (bundled) or absolute file path (custom).
  final String source;
  final StickerFormat format;

  bool get isCustom => format == StickerFormat.file;

  @override
  List<Object?> get props => [packId, id];
}

class StickerPack extends Equatable {
  const StickerPack({
    required this.id,
    required this.title,
    required this.author,
    required this.license,
    required this.stickers,
    this.isCustom = false,
  });

  static const customPackId = 'custom';

  final String id;
  final String title;
  final String author;
  final String license;
  final List<Sticker> stickers;
  final bool isCustom;

  @override
  List<Object?> get props => [id, stickers];
}
