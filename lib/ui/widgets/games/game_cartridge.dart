// Les jeux en cartouches : chaque famille de consoles a sa forme, dessinée
// par VJOD (aucune marque), et la jaquette sert d'étiquette.
import 'package:flutter/material.dart';
import 'package:server_core/server_core.dart';

import '../../../data/services/games/local_game_thumbnails.dart';

/// Les familles de consoles, dans l'ordre des filtres de Jeux.
enum GameFamily {
  sixteen('16 bits', 0.72, 1.34),
  eight('8 bits', 0.72, 1.34),
  portable('Portable', 0.98, 1.02),
  disc('À disques', 0.9, 1.08),
  other('Autres', 0.72, 1.34);

  const GameFamily(this.label, this.ratio, this.widthFactor);

  final String label;

  /// Hauteur sur largeur.
  final double ratio;

  /// Sa largeur, comparée à une affiche.
  final double widthFactor;
}

final _disc = RegExp(
  r'playstation|\bps ?[12x]\b|\bpsx\b|\bpsp\b|dreamcast|\bdc\b|game ?cube|\bngc\b|\bgc\b|saturn|mega[- ]?cd|sega[- ]?cd|pc engine cd|turbografx[- ]?cd|3do|neo ?geo ?cd|\bcd[- ]?i\b|\bwii\b',
);
final _portable = RegExp(
  r'game ?boy|\bgb[ac]?\b|game ?gear|\bgg\b|\bsegagg\b|lynx|wonder ?swan|\bwsc?\b|neo[- ]?geo pocket|\bngpc?\b|nintendo ds|\bnds\b|virtual boy|\bvb\b',
);
final _eight = RegExp(
  r'(?<!super )nintendo entertainment|\bnes\b|famicom|\bfds\b|master system|\bsms\b|\bsegams\b|\batari ?(2600|5200|7800)|colecovision|intellivision|sg[- ]?1000',
);
final _sixteen = RegExp(
  r'super nintendo|super famicom|\bsnes\b|\bsfc\b|mega ?drive|genesis|\bsegamd\b|\b32x\b|pc engine|turbografx|\bpce\b|supergrafx',
);

/// La famille d'une console, d'après ses noms (celui du serveur, de RomM ou
/// de l'appareil). Inconnue : « Autres », jamais un faux « 16 bits ».
/// Pur, testé.
GameFamily gameFamilyOf({String id = '', String name = '', String core = ''}) {
  final label =
      libretroThumbnailSystem(core)?.label ?? libretroThumbnailSystem(id)?.label ?? '';
  final text = '$label | $name | ${id.replaceAll(RegExp('[-_]+'), ' ')}'.toLowerCase();
  // Un « Super Famicom » contient « Famicom », un « PC Engine CD » contient
  // « PC Engine » : le plus précis passe d'abord.
  if (_disc.hasMatch(text)) return GameFamily.disc;
  if (_portable.hasMatch(text)) return GameFamily.portable;
  if (_sixteen.hasMatch(text)) return GameFamily.sixteen;
  if (_eight.hasMatch(text)) return GameFamily.eight;
  return GameFamily.other;
}

GameFamily gameFamilyOfSystem(GameSystem s) =>
    gameFamilyOf(id: s.id, name: s.name, core: s.core);

/// La cartouche autour de son étiquette. Des dégradés fixes, aucun flou :
/// une petite box la dessine comme une simple image.
class GameCartridge extends StatelessWidget {
  final GameFamily family;

  /// La jaquette, coupée à la taille de l'étiquette.
  final Widget label;

  const GameCartridge({super.key, required this.family, required this.label});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final w = box.maxWidth, h = box.maxHeight;
      final edge = switch (family) {
        GameFamily.sixteen || GameFamily.other => EdgeInsets.fromLTRB(w * .12, h * .08, w * .12, h * .14),
        GameFamily.eight => EdgeInsets.fromLTRB(w * .11, h * .12, w * .11, h * .22),
        GameFamily.portable => EdgeInsets.fromLTRB(w * .09, h * .2, w * .09, h * .2),
        GameFamily.disc => EdgeInsets.fromLTRB(w * .13, h * .03, w * .03, h * .03),
      };
      return CustomPaint(
        painter: _ShellPainter(family),
        child: Padding(
          padding: edge,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(family == GameFamily.disc ? 2 : 4),
            child: label,
          ),
        ),
      );
    },
  );
}

class _ShellPainter extends CustomPainter {
  final GameFamily family;
  const _ShellPainter(this.family);

  static Paint _fill(Rect r, List<Color> colors, List<double> stops, {bool across = false}) => Paint()
    ..shader = LinearGradient(
      begin: across ? Alignment.centerLeft : Alignment.topCenter,
      end: across ? Alignment.centerRight : Alignment.bottomCenter,
      colors: colors,
      stops: stops,
    ).createShader(r);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final r = Offset.zero & size;
    switch (family) {
      case GameFamily.sixteen || GameFamily.other:
        final body = RRect.fromRectAndCorners(
          r,
          topLeft: Radius.circular(w * .055),
          topRight: Radius.circular(w * .055),
          bottomLeft: Radius.circular(w * .025),
          bottomRight: Radius.circular(w * .025),
        );
        canvas.drawRRect(
          body,
          _fill(r, const [
            Color(0xFF17181B),
            Color(0xFF3C3D44),
            Color(0xFF26272C),
            Color(0xFF28292E),
            Color(0xFF42434A),
            Color(0xFF17181B),
          ], const [0, .04, .09, .91, .96, 1], across: true),
        );
        canvas.save();
        canvas.clipRRect(body);
        final groove = Paint()..color = const Color(0x99000000);
        canvas.drawRect(Rect.fromLTWH(w * .07, 0, w * .01, h), groove);
        canvas.drawRect(Rect.fromLTWH(w * .92, 0, w * .01, h), groove);
        canvas.drawRect(Rect.fromLTWH(0, 0, w, 1.5), Paint()..color = const Color(0xFF6A6B73));
        canvas.drawRect(Rect.fromLTWH(0, h * .95, w, h * .05), Paint()..color = const Color(0xFF0F1012));
        canvas.restore();
      case GameFamily.eight:
        // Le bas rentre des deux côtés, là où elle s'enfonce.
        final body = Path()
          ..addRRect(RRect.fromRectAndCorners(
            Rect.fromLTWH(0, 0, w, h * .84),
            topLeft: Radius.circular(w * .035),
            topRight: Radius.circular(w * .035),
          ))
          ..addRect(Rect.fromLTWH(w * .08, h * .83, w * .84, h * .17));
        canvas.drawPath(
          body,
          _fill(r, const [Color(0xFFF6CB45), Color(0xFFE5AA25), Color(0xFFB97E12)], const [0, .6, 1]),
        );
        final rib = Paint()..color = const Color(0x8C8A6006);
        for (var y = h * .26; y < h * .78; y += h * .05) {
          canvas.drawRect(Rect.fromLTWH(0, y, w * .07, h * .015), rib);
          canvas.drawRect(Rect.fromLTWH(w * .93, y, w * .07, h * .015), rib);
        }
        canvas.drawRect(Rect.fromLTWH(w * .08, h * .965, w * .84, h * .035), Paint()..color = const Color(0xFF8F620A));
      case GameFamily.portable:
        final body = RRect.fromRectAndCorners(
          r,
          topLeft: Radius.circular(w * .08),
          topRight: Radius.circular(w * .08),
          bottomLeft: Radius.circular(w * .03),
          bottomRight: Radius.circular(w * .03),
        );
        canvas.drawRRect(
          body,
          _fill(r, const [Color(0xFF666871), Color(0xFF3E4048), Color(0xFF303138), Color(0xFF212227)],
              const [0, .12, .7, 1]),
        );
        canvas.drawOval(
          Rect.fromCenter(center: Offset(w / 2, h * .905), width: w * .42, height: h * .085),
          Paint()..color = const Color(0xFF1A1B1F),
        );
        final line = Paint()..color = const Color(0x66000000);
        canvas.drawRect(Rect.fromLTWH(w * .14, h * .07, w * .72, h * .012), line);
        canvas.drawRect(Rect.fromLTWH(w * .14, h * .115, w * .72, h * .012), line);
      case GameFamily.disc:
        final body = RRect.fromRectAndRadius(r, Radius.circular(w * .02));
        canvas.drawRRect(body, Paint()..color = const Color(0xFF26282D));
        canvas.save();
        canvas.clipRRect(body);
        canvas.drawRect(Rect.fromLTWH(0, 0, w * .11, h), Paint()..color = const Color(0xFF0E0E11));
        final rib = Paint()..color = const Color(0x33FFFFFF);
        for (var y = h * .06; y < h * .95; y += h * .06) {
          canvas.drawRect(Rect.fromLTWH(w * .025, y, w * .06, 1), rib);
        }
        canvas.restore();
        canvas.drawRRect(
          body.deflate(.75),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5
            ..color = const Color(0x4DFFFFFF),
        );
    }
  }

  @override
  bool shouldRepaint(_ShellPainter old) => old.family != family;
}
