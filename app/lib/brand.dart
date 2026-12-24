import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'scene.dart';
import 'theme.dart';

/// The Anagnost mark: a capital A, the same in Latin and in Greek, with a
/// voice where its crossbar would be.
///
/// Drawn in the colours of the theme in use (its deepest ground for the
/// tile, its ink for the letter, its accent for the voice), so it changes
/// with the theme; in a scene it is edged in the place's material.
/// Used in chrome only; never as the text being read.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 28});

  final double size;

  @override
  Widget build(BuildContext context) {
    final p = Skin.paletteOf(context);
    final dark = Skin.isDark(context);
    return ExcludeSemantics(
      child: SizedBox(
        width: size,
        height: size,
        child: CustomPaint(
          painter: BrandPainter(
            // By day the mark is light too: the theme's tinted bar for its
            // tile, its ink for the letter, the deep accent for the voice.
            tile: dark ? p.nightSheet : p.dayBar,
            tileTop: dark ? p.night[0] : p.daySheet,
            ink: dark ? p.nightInk : p.dayInk,
            accent: dark ? p.accent : p.accentDeep,
            scene: p.sceneFor(dark ? Brightness.dark : Brightness.light),
          ),
        ),
      ),
    );
  }
}

/// The mark at any size, from its colours: [tile] its ground ([tileTop] at
/// the top), [ink] the letter, [accent] the voice.
class BrandPainter extends CustomPainter {
  const BrandPainter({required this.tile, required this.tileTop, required this.ink, required this.accent, this.scene});

  final Color tile;
  final Color tileTop;
  final Color ink;
  final Color accent;
  final Scene? scene;

  @override
  void paint(Canvas canvas, Size size) {
    // Drawn on a 512 square, as the icon was.
    final k = size.width / 512;
    canvas.save();
    canvas.scale(k);
    const box = Rect.fromLTWH(0, 0, 512, 512);
    final corner = scene?.kin == Scene.solar ? 40.0 : 112.0;
    final shape = scene?.kin == Scene.solar ? _cut(box, 92) : (Path()..addRRect(RRect.fromRectAndRadius(box, Radius.circular(corner))));
    canvas.drawPath(
      shape,
      Paint()
        ..shader = ui.Gradient.linear(box.topCenter, box.bottomCenter, [
          Color.lerp(tileTop, tile, 0.35)!,
          tile,
        ]),
    );
    canvas.save();
    canvas.clipPath(shape);
    _edge(canvas, box, shape);

    // The letter: a thin stroke, a thick one, and their feet. On the grid of
    // tools/brand/make_logo.py, which draws the icon.
    canvas.save();
    canvas.translate(256, 256);
    canvas.scale(0.5);
    canvas.translate(-526, -513);
    final letter = Paint()..color = ink;
    canvas.drawPath(
      Path()
        ..addPolygon(const [Offset(474, 252), Offset(505, 320), Offset(302, 772), Offset(252, 772)], true)
        ..addPolygon(const [Offset(446, 232), Offset(570, 232), Offset(824, 772), Offset(694, 772)], true),
      letter,
    );
    for (final (left, right) in const [(180.0, 374.0), (630.0, 872.0)]) {
      canvas.drawRRect(RRect.fromLTRBR(left, 750, right, 794, const Radius.circular(22)), letter);
    }

    // The voice, where the crossbar would be: the accent, with its own light
    // round it.
    for (final (x, height) in const [(424.0, 104.0), (490.0, 206.0), (556.0, 132.0)]) {
      final bar = RRect.fromLTRBR(x - 22, 636 - height / 2, x + 22, 636 + height / 2, const Radius.circular(22));
      canvas.drawRRect(
        bar.inflate(8),
        Paint()
          ..color = accent.withValues(alpha: 0.3)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 16),
      );
      canvas.drawRRect(bar, Paint()..color = accent);
    }
    canvas.restore();
    canvas.restore();
    canvas.restore();
  }

  /// The solar scene's tile, a hull plate: a square with two corners cut.
  static Path _cut(Rect r, double c) => Path()
    ..moveTo(r.left + c, r.top)
    ..lineTo(r.right, r.top)
    ..lineTo(r.right, r.bottom - c)
    ..lineTo(r.right - c, r.bottom)
    ..lineTo(r.left, r.bottom)
    ..lineTo(r.left, r.top + c)
    ..close();

  /// The scene's rim round the tile.
  void _edge(Canvas c, Rect box, Path shape) {
    // A scene with its own material rims the tile in it, not its kin's.
    if (scene case final own? when paintBrandRim(c, box, shape, own)) return;
    switch (scene?.kin) {
      case null:
        return;
      // Rimmed in paintBrandRim.
      case Scene.morris || Scene.botanical || Scene.ukiyoe || Scene.marble || Scene.topoDay || Scene.topoNight || Scene.glassDay || Scene.glassNight || Scene.thermal:
        return;
      case Scene.dungeon:
        // Rusted iron with four rivets.
        c.drawPath(
          shape,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 30
            ..shader = ui.Gradient.linear(box.topLeft, box.bottomRight,
                [sceneInk(scene!, const Color(0xFF3A1D0E)), sceneInk(scene!, const Color(0xFF8A4A24)), sceneInk(scene!, const Color(0xFF4A2412)), sceneInk(scene!, const Color(0xFF7A3E1C))], const [0, 0.35, 0.65, 1]),
        );
        for (final p in const [Offset(58, 58), Offset(454, 58), Offset(58, 454), Offset(454, 454)]) {
          c.drawCircle(p, 14,
              Paint()..shader = ui.Gradient.radial(p - const Offset(4, 4), 16, [sceneInk(scene!, const Color(0xFFD08A4C)), sceneInk(scene!, const Color(0xFF6A3416)), sceneInk(scene!, const Color(0xFF140804))], const [0, 0.45, 1]));
        }
      case Scene.sketch:
        // A chalk ring.
        paintChalk(c, shape, width: 12, alpha: 0.85, seed: 3, amp: 5);
      case Scene.forest:
        // Bark and moss.
        c.drawPath(
          shape,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 26
            ..shader = ui.Gradient.linear(box.topLeft, box.bottomRight,
                [sceneInk(scene!, const Color(0xFF5E3B1F)), sceneInk(scene!, const Color(0xFF2E5A2E)), sceneInk(scene!, const Color(0xFF3A2414)), sceneInk(scene!, const Color(0xFF3F8A42))], const [0, 0.4, 0.7, 1]),
        );
      case Scene.solar || Scene.silverWitch || Scene.blackRose || Scene.silverDragon || Scene.oldTome:
        // A neon line inside the hull.
        c.drawPath(
          shape,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 22
            ..color = sceneInk(scene!, const Color(0xFF3FE0F0)).withValues(alpha: 0.35)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
        );
        c.drawPath(
          shape,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 8
            ..color = sceneInk(scene!, const Color(0xFF9FF6FF)),
        );
    }
  }

  @override
  bool shouldRepaint(BrandPainter old) =>
      old.tile != tile || old.tileTop != tileTop || old.ink != ink || old.accent != accent || old.scene != scene;
}

/// Mark plus the quiet wordmark. Shared by library and reader so the two
/// surfaces read as one product.
class BrandLockup extends StatelessWidget {
  const BrandLockup({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        BrandMark(size: compact ? 22 : 28),
        const SizedBox(width: 10),
        Text(
          'Anagnost',
          style: Skin.heading(context, size: compact ? 16 : 20),
        ),
      ],
    );
  }
}
