import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../core/ui/theme/app_theme.dart';

/// The assistant's identity: the brand gradient with a small mesh glyph
/// (a hub linked to three nodes), the same visual family as the contact
/// avatars. Deliberately not a "sparkle": the assistant is part of the mesh.
class AssistantMark extends StatelessWidget {
  const AssistantMark({super.key, this.size = 40, this.flat = false});

  final double size;

  /// No shadow (inside lists and app bars).
  final bool flat;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: context.palette.brandGradient,
        boxShadow: flat
            ? null
            : [
                BoxShadow(
                  color: const Color(0xFF3D8BFF).withValues(alpha: 0.28),
                  blurRadius: size * 0.25,
                  offset: Offset(0, size * 0.08),
                ),
              ],
      ),
      child: CustomPaint(painter: _MeshGlyph()),
    );
  }
}

/// Monochrome glyph for places where an [Icon] is expected (app bars).
class AssistantGlyph extends StatelessWidget {
  const AssistantGlyph({super.key, this.size = 24, this.color});
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: size,
        child: CustomPaint(
          painter: _MeshGlyph(
            color: color ?? IconTheme.of(context).color ?? Theme.of(context).colorScheme.onSurface,
            scale: 0.92,
          ),
        ),
      );
}

class _MeshGlyph extends CustomPainter {
  _MeshGlyph({this.color = Colors.white, this.scale = 0.56});

  final Color color;

  /// Glyph size relative to the canvas.
  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide * scale / 2;
    // Three outer nodes, top one slightly larger: reads as "one asks, the
    // mesh answers" at a glance, and stays legible at 18 px.
    final nodes = [
      for (var i = 0; i < 3; i++)
        c + Offset.fromDirection(-math.pi / 2 + i * 2 * math.pi / 3, r * 0.86),
    ];
    final line = Paint()
      ..color = color.withValues(alpha: 0.85)
      ..strokeWidth = math.max(1.2, size.shortestSide * 0.055)
      ..strokeCap = StrokeCap.round;
    final rim = Paint()
      ..color = color.withValues(alpha: 0.45)
      ..strokeWidth = line.strokeWidth * 0.8
      ..style = PaintingStyle.stroke;

    final triangle = Path()..addPolygon(nodes, true);
    canvas.drawPath(triangle, rim);
    for (final n in nodes) {
      canvas.drawLine(c, n, line);
    }
    final dot = Paint()..color = color;
    canvas.drawCircle(c, r * 0.24, dot);
    for (var i = 0; i < nodes.length; i++) {
      canvas.drawCircle(nodes[i], r * (i == 0 ? 0.2 : 0.16), dot);
    }
  }

  @override
  bool shouldRepaint(_MeshGlyph old) => old.color != color || old.scale != scale;
}
