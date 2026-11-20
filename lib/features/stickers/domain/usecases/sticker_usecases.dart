import '../../../../core/usecase/usecase.dart';
import '../../../../core/utils/result.dart';
import '../entities/sticker.dart';
import '../repositories/sticker_repository.dart';

class GetStickerPacks implements UseCase<List<StickerPack>, NoParams> {
  const GetStickerPacks(this._repo);
  final StickerRepository _repo;

  @override
  Future<Result<List<StickerPack>>> call(NoParams params) => _repo.getPacks();
}

class ImportCustomSticker implements UseCase<Sticker, String> {
  const ImportCustomSticker(this._repo);
  final StickerRepository _repo;

  @override
  Future<Result<Sticker>> call(String imagePath) =>
      _repo.importCustomSticker(imagePath);
}

class DeleteCustomSticker implements UseCase<void, Sticker> {
  const DeleteCustomSticker(this._repo);
  final StickerRepository _repo;

  @override
  Future<Result<void>> call(Sticker sticker) =>
      _repo.deleteCustomSticker(sticker);
}
