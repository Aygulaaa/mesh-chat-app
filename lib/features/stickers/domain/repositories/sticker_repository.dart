import '../../../../core/utils/result.dart';
import '../entities/sticker.dart';

abstract interface class StickerRepository {
  /// Bundled open-source packs plus the user's own "My stickers" pack.
  Future<Result<List<StickerPack>>> getPacks();

  /// Looks up a bundled sticker received over the mesh.
  Future<Sticker?> find(String packId, String stickerId);

  /// Turns an image the user owns into a sticker (resized, transparent PNG).
  Future<Result<Sticker>> importCustomSticker(String imagePath);

  Future<Result<void>> deleteCustomSticker(Sticker sticker);
}
