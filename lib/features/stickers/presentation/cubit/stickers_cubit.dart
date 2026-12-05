import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/usecase/usecase.dart';
import '../../domain/entities/sticker.dart';
import '../../domain/usecases/sticker_usecases.dart';

class StickersState extends Equatable {
  const StickersState({this.packs = const [], this.loading = true, this.error});

  final List<StickerPack> packs;
  final bool loading;
  final String? error;

  /// Resolves a received sticker reference to a renderable sticker.
  Sticker? find(String packId, String stickerId) {
    for (final p in packs) {
      if (p.id != packId) continue;
      for (final s in p.stickers) {
        if (s.id == stickerId) return s;
      }
    }
    return null;
  }

  @override
  List<Object?> get props => [packs, loading, error];
}

class StickersCubit extends Cubit<StickersState> {
  StickersCubit({
    required GetStickerPacks getPacks,
    required ImportCustomSticker importSticker,
    required DeleteCustomSticker deleteSticker,
  }) : _getPacks = getPacks,
       _import = importSticker,
       _delete = deleteSticker,
       super(const StickersState());

  final GetStickerPacks _getPacks;
  final ImportCustomSticker _import;
  final DeleteCustomSticker _delete;

  Future<void> load() async {
    final r = await _getPacks(const NoParams());
    emit(
      r.fold(
        (f) => StickersState(loading: false, error: f.message),
        (packs) => StickersState(packs: packs, loading: false),
      ),
    );
  }

  /// Returns an error message, or `null` on success.
  Future<String?> importFrom(String imagePath) async {
    final r = await _import(imagePath);
    if (!r.isOk) return r.failureOrNull!.message;
    await load();
    return null;
  }

  Future<void> delete(Sticker sticker) async {
    await _delete(sticker);
    await load();
  }
}
