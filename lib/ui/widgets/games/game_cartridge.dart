// Les jeux dans la coque de leur console : une image déjà percée, posée sur la
// jaquette. Ni découpe ni flou à l'affichage : une petite box la dessine comme
// deux simples images.
import 'package:flutter/material.dart';

import '../../../util/games/vjod_consoles.dart';
import '../vjod/vjod_section.dart';
import '../vjod/vjod_widgets.dart';

export '../../../util/games/vjod_consoles.dart';

/// La coque autour de sa jaquette.
class GameCartridge extends StatelessWidget {
  final GameShell shell;

  /// La jaquette, vue par la fenêtre de la coque.
  final Widget label;

  /// Choisi : un liseré ivoire suit le contour de la coque.
  final bool lit;

  const GameCartridge({super.key, required this.shell, required this.label, this.lit = false});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final w = box.maxWidth, h = box.maxHeight;
      final r = shell.window;
      final plain = shell.name.isEmpty;
      Widget image({Color? color}) => Image.asset(
        shell.asset,
        fit: BoxFit.fill,
        color: color,
        colorBlendMode: color == null ? null : BlendMode.srcIn,
        filterQuality: FilterQuality.medium,
        excludeFromSemantics: true,
      );
      return Stack(
        clipBehavior: Clip.none,
        children: [
          if (lit)
            Positioned(
              left: -2.5,
              top: -2.5,
              right: -2.5,
              bottom: -2.5,
              child: plain ? ColoredBox(color: vjodInk) : image(color: vjodInk),
            ),
          if (plain) const Positioned.fill(child: ColoredBox(color: Color(0xFF0D0E12))),
          // Des clés fixes : le liseré vient et part sans recharger la jaquette.
          Positioned(
            key: const ValueKey('jaquette'),
            left: r.left * w,
            top: r.top * h,
            width: r.width * w,
            height: r.height * h,
            child: ClipRect(child: label),
          ),
          if (!plain) Positioned.fill(key: const ValueKey('coque'), child: image()),
        ],
      );
    },
  );
}

/// Les mesures d'une rangée de coques : cinq de front sur la télé, toutes
/// posées sur la même tablette.
class GameShelfFit {
  /// D'un jeu au suivant.
  final double pitch;
  final double maxWidth;
  final double maxHeight;

  const GameShelfFit._(this.pitch, this.maxWidth, this.maxHeight);

  factory GameShelfFit.of(double width, {double scale = 1, double side = 16}) {
    final room = width - 2 * side;
    if (width < 600) return GameShelfFit._(148 * scale, 134 * scale, 128 * scale);
    // Une marge calculée pour tomber juste peut donner 4,9999999 colonnes.
    final columns = (room / (170 * scale) + 1e-6).floor().clamp(3, 24);
    return GameShelfFit._(room / columns, 142 * scale, 122 * scale);
  }

  /// La taille d'une coque : ni plus haute ni plus large que la place.
  Size sizeOf(GameShell shell) {
    final byHeight = maxHeight * shell.ratio;
    final w = byHeight < maxWidth ? byHeight : maxWidth;
    return Size(w, w / shell.ratio);
  }

  /// La hauteur de la rangée : celle de sa plus haute coque.
  double slotOf(Iterable<GameShell> shells) =>
      shells.fold(0, (tallest, s) => sizeOf(s).height > tallest ? sizeOf(s).height : tallest);
}

/// La tablette sous les coques, sans lumière à elle : deux dégradés fixes.
class GameShelfPlank extends StatelessWidget {
  final double scale;
  const GameShelfPlank({super.key, this.scale = 1});

  /// Ce qui passe derrière le bas des coques, et ce qui dépasse dessous.
  static const behind = 11.0;
  static const below = 12.0;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: SizedBox(
      height: (behind + below) * scale,
      child: CustomPaint(painter: _PlankPainter(scale), size: Size.infinite),
    ),
  );
}

class _PlankPainter extends CustomPainter {
  final double scale;
  const _PlankPainter(this.scale);

  static Paint _down(Rect r, Color top, Color bottom) => Paint()
    ..shader = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [top, bottom],
    ).createShader(r);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, edge = 14 * scale, inset = 28 * scale;
    final top = Rect.fromLTWH(0, 0, w, edge);
    canvas.drawPath(
      Path()
        ..moveTo(inset, 0)
        ..lineTo(w - inset, 0)
        ..lineTo(w, edge)
        ..lineTo(0, edge)
        ..close(),
      _down(top, const Color(0xFF24262F), const Color(0xFF3B3E4A)),
    );
    final front = Rect.fromLTRB(0, edge, w, size.height);
    canvas.drawRect(front, _down(front, const Color(0xFF2C2F3A), const Color(0xFF1B1D25)));
    canvas.drawRect(Rect.fromLTWH(0, edge, w, 1), Paint()..color = const Color(0xFF6D707C));
  }

  @override
  bool shouldRepaint(_PlankPainter old) => old.scale != scale;
}

/// La lumière du seul jeu choisi, de la couleur de Jeux : une lueur derrière
/// lui et une réglette sous la tablette. Des dégradés fixes, aucun flou.
class GameShelfLight extends StatelessWidget {
  final double height;
  final double scale;

  const GameShelfLight({super.key, required this.height, this.scale = 1});

  /// Du bas de la coque au titre.
  static const gap = 30.0;

  @override
  Widget build(BuildContext context) {
    final s = scale;
    final color = VjodSection.jeux.color;
    // Un rond de lumière étiré à la place voulue.
    Widget glow(double alpha) => FittedBox(
      fit: BoxFit.fill,
      child: SizedBox.square(
        dimension: 100,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              colors: [color.withValues(alpha: alpha), color.withValues(alpha: 0)],
            ),
          ),
        ),
      ),
    );
    return IgnorePointer(
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: -46 * s,
            right: -46 * s,
            top: -40 * s,
            height: height + 66 * s,
            child: glow(0.6),
          ),
          Positioned(
            left: -20 * s,
            right: -20 * s,
            top: height + GameShelfPlank.below * s - 10 * s,
            height: 24 * s,
            child: glow(0.5),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: height + GameShelfPlank.below * s,
            height: 3.5 * s,
            child: ColoredBox(color: Color.lerp(color, Colors.white, 0.18)!),
          ),
        ],
      ),
    );
  }
}
