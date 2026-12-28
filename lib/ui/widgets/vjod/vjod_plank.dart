// La tablette des Séries et des Jeux, et sa lumière.
import 'package:flutter/material.dart';

/// La tablette sous une rangée, sans lumière à elle : deux dégradés fixes.
class VjodPlank extends StatelessWidget {
  final double scale;
  const VjodPlank({super.key, this.scale = 1});

  /// Ce qui passe derrière le bas des affiches, et ce qui dépasse dessous.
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

/// La lumière du seul élément choisi, de la couleur de l'onglet : une lueur
/// derrière lui et une réglette sous la tablette. Des dégradés fixes, aucun flou.
class VjodPlankLight extends StatelessWidget {
  final Color color;
  final double height;
  final double scale;

  const VjodPlankLight({super.key, required this.color, required this.height, this.scale = 1});

  /// Du bas de l'élément au titre.
  static const gap = 30.0;

  @override
  Widget build(BuildContext context) {
    final s = scale;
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
            top: height + VjodPlank.below * s - 10 * s,
            height: 24 * s,
            child: glow(0.5),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: height + VjodPlank.below * s,
            height: 3.5 * s,
            child: ColoredBox(color: Color.lerp(color, Colors.white, 0.18)!),
          ),
        ],
      ),
    );
  }
}
