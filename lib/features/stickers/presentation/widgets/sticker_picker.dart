import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/ui/theme/app_theme.dart';
import '../../domain/entities/sticker.dart';
import '../cubit/stickers_cubit.dart';
import 'sticker_view.dart';

/// Panel that replaces the keyboard: one tab per pack, a grid of stickers.
class StickerPicker extends StatelessWidget {
  const StickerPicker({
    super.key,
    required this.onSelected,
    required this.onAddCustom,
  });

  final ValueChanged<Sticker> onSelected;

  /// Opens the gallery to turn one of the user's own images into a sticker.
  final VoidCallback onAddCustom;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return BlocBuilder<StickersCubit, StickersState>(
      builder: (context, state) {
        if (state.loading) {
          return const Center(child: CircularProgressIndicator());
        }
        final packs = state.packs;
        // Open on the first bundled pack; "My stickers" is the first tab.
        final initial = packs.length > 1 ? 1 : 0;
        return DefaultTabController(
          length: packs.length,
          initialIndex: initial,
          child: Column(
            children: [
              Expanded(
                child: TabBarView(
                  children: [
                    for (final pack in packs)
                      _PackGrid(
                        pack: pack,
                        onSelected: onSelected,
                        onAddCustom: onAddCustom,
                      ),
                  ],
                ),
              ),
              Container(
                height: 52,
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(
                      color: scheme.outlineVariant.withValues(alpha: 0.4),
                    ),
                  ),
                ),
                child: TabBar(
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  dividerColor: Colors.transparent,
                  indicatorSize: TabBarIndicatorSize.tab,
                  indicator: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  labelPadding: const EdgeInsets.symmetric(horizontal: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  tabs: [
                    for (final pack in packs)
                      Tooltip(
                        message: pack.title,
                        child: SizedBox(
                          width: 44,
                          child: Center(
                            child: pack.isCustom || pack.stickers.isEmpty
                                ? const Icon(Icons.favorite_rounded,
                                    color: AppPalette.accent)
                                : StickerView(
                                    sticker: pack.stickers.first,
                                    size: 30,
                                  ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _PackGrid extends StatelessWidget {
  const _PackGrid({
    required this.pack,
    required this.onSelected,
    required this.onAddCustom,
  });

  final StickerPack pack;
  final ValueChanged<Sticker> onSelected;
  final VoidCallback onAddCustom;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final items = pack.stickers;
    final extra = pack.isCustom ? 1 : 0;
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          sliver: SliverToBoxAdapter(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    pack.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                const SizedBox(width: 12),
                if (pack.license.isNotEmpty)
                  Expanded(
                    child: Text(
                      '${pack.author} · ${pack.license}',
                      textAlign: TextAlign.end,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall
                          ?.copyWith(color: context.palette.subtle),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (pack.isCustom && items.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 8),
              child: Text(
                'Turn your own pictures into stickers. They are sent as small '
                'images, so your friends see them even without the pack.',
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: context.palette.subtle),
              ),
            ),
          ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(10, 4, 10, 12),
          sliver: SliverGrid.builder(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 84,
              mainAxisSpacing: 6,
              crossAxisSpacing: 6,
            ),
            itemCount: items.length + extra,
            itemBuilder: (context, i) {
              if (pack.isCustom && i == 0) {
                return _AddTile(onTap: onAddCustom);
              }
              final s = items[i - extra];
              return _StickerTile(
                sticker: s,
                onTap: () => onSelected(s),
                onLongPress: s.isCustom
                    ? () => _confirmDelete(context, s)
                    : null,
              );
            },
          ),
        ),
      ],
    );
  }

  Future<void> _confirmDelete(BuildContext context, Sticker s) async {
    final cubit = context.read<StickersCubit>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove sticker?'),
        content: StickerView(sticker: s, size: 96),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok == true) await cubit.delete(s);
  }
}

class _StickerTile extends StatefulWidget {
  const _StickerTile({
    required this.sticker,
    required this.onTap,
    this.onLongPress,
  });

  final Sticker sticker;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  State<_StickerTile> createState() => _StickerTileState();
}

class _StickerTileState extends State<_StickerTile> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: (_) => setState(() => _pressed = true),
      onTapCancel: () => setState(() => _pressed = false),
      onTapUp: (_) => setState(() => _pressed = false),
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: AnimatedScale(
        scale: _pressed ? 0.82 : 1,
        duration: const Duration(milliseconds: 120),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: StickerView(sticker: widget.sticker, size: 72),
        ),
      ),
    );
  }
}

class _AddTile extends StatelessWidget {
  const _AddTile({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        margin: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: scheme.primary.withValues(alpha: 0.5), width: 1.5),
          color: scheme.primary.withValues(alpha: 0.06),
        ),
        child: Icon(Icons.add_photo_alternate_rounded, color: scheme.primary),
      ),
    );
  }
}
