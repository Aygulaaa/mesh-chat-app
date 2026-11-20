import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../domain/entities/sticker.dart';

/// Renders a sticker of any format at [size].
class StickerView extends StatelessWidget {
  const StickerView({super.key, required this.sticker, this.size = 72});

  final Sticker sticker;
  final double size;

  @override
  Widget build(BuildContext context) {
    final cache = (size * MediaQuery.devicePixelRatioOf(context)).round();
    return SizedBox.square(
      dimension: size,
      child: switch (sticker.format) {
        StickerFormat.png => Image.asset(
            sticker.source,
            cacheWidth: cache,
            filterQuality: FilterQuality.medium,
            gaplessPlayback: true,
          ),
        StickerFormat.svg => SvgPicture.asset(sticker.source),
        StickerFormat.file => Image.file(
            File(sticker.source),
            cacheWidth: cache,
            gaplessPlayback: true,
          ),
      },
    );
  }
}

/// Plays a small "pop" the first time a sticker appears, like a fresh
/// sticker landing in the chat. Ids are remembered so scrolling back does
/// not replay it.
class StickerPop extends StatelessWidget {
  const StickerPop({super.key, required this.id, required this.child});

  final String id;
  final Widget child;

  static final Set<String> _played = {};

  @override
  Widget build(BuildContext context) {
    if (!_played.add(id)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.4, end: 1),
      duration: const Duration(milliseconds: 650),
      curve: Curves.elasticOut,
      builder: (_, v, c) => Transform.scale(
        scale: v,
        child: Transform.rotate(angle: (1 - v) * -0.35, child: c),
      ),
      child: child,
    );
  }
}
