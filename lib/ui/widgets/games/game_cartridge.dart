// Les jeux dans la coque de leur console : une image déjà percée, posée sur la
// jaquette. Ni découpe ni flou à l'affichage : une petite box la dessine comme
// deux simples images.
import 'package:flutter/material.dart';

import '../../../util/games/vjod_consoles.dart';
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
      // Lue à sa taille à l'écran : moins de mémoire, et rien à réduire au dessin.
      final pixels = (w * MediaQuery.devicePixelRatioOf(context)).ceil().clamp(1, 480);
      Widget image({Color? color}) => Image.asset(
        shell.asset,
        cacheWidth: pixels,
        fit: BoxFit.fill,
        color: color,
        colorBlendMode: color == null ? null : BlendMode.srcIn,
        filterQuality: FilterQuality.low,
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
