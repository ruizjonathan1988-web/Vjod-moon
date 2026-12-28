// Un titre de l'Accueil a l'habit de son onglet : le film dans son cadre, la
// série en coffret, le jeu dans sa coque. Sa couleur n'arrive qu'une fois
// choisi.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../../data/models/aggregated_item.dart';
import '../../../data/services/vjod/vjod_collections.dart' show vjodFilterType;
import '../../screens/home/home_resume_key.dart';
import 'vjod_section.dart';

enum VjodTitleKind {
  film,
  series,
  game;

  /// La couleur du titre choisi : doré, rose, violet.
  Color get color => switch (this) {
    film => const Color(0xFFE8D2A8),
    series => VjodSection.series.color,
    game => VjodSection.jeux.color,
  };

  /// La même, assez claire pour du texte.
  Color get textColor => Color.lerp(color, Colors.white, 0.3)!;

  /// Ce qu'est [item], ou null pour ce qui n'a pas d'habit : une chaîne, un
  /// match, une émission, une personne, un raccourci. Pur, testé.
  static VjodTitleKind? of(AggregatedItem item) {
    if (item.rawData[homeResumeKey] case {'kind': 'game'}) return game;
    return switch (item.type) {
      'Movie' || 'movie' => film,
      'Series' || 'tv' || 'Season' || 'Episode' => series,
      _ => null,
    };
  }

  /// Une rangée de séries, et rien d'autre : la seule à poser ses titres sur
  /// une tablette. La carte « Tout voir » du bout ne compte pas. Pur, testé.
  static bool allSeries(Iterable<AggregatedItem> items) {
    var found = false;
    for (final i in items) {
      if (of(i) == series) {
        found = true;
      } else if (i.rawData['FilterType'] != vjodFilterType) {
        return false;
      }
    }
    return found;
  }
}

/// La lumière derrière le titre choisi : une image déjà peinte floue, teintée
/// puis étirée. Aucun flou à calculer, et rien de dessiné sous l'affiche, qui
/// le cacherait.
class VjodTitleHalo extends StatefulWidget {
  final VjodTitleKind kind;
  const VjodTitleHalo(this.kind, {super.key});

  static const reach = 28.0;

  @override
  State<VjodTitleHalo> createState() => _VjodTitleHaloState();
}

class _VjodTitleHaloState extends State<VjodTitleHalo> {
  static const _asset = AssetImage('assets/halos/halo-cadre.webp');
  ImageStream? _stream;
  ImageInfo? _info;
  late final _listener = ImageStreamListener((info, _) {
    setState(() {
      _info?.dispose();
      _info = info;
    });
    // Sans sa lumière, le titre choisi garde son contour.
  }, onError: (e, _) => debugPrint('[VJOD] halo illisible : $e'));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final stream = _asset.resolve(createLocalImageConfiguration(context));
    if (stream.key == _stream?.key) return;
    _stream?.removeListener(_listener);
    _stream = stream..addListener(_listener);
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    _info?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _HaloPainter(
      _info?.image,
      widget.kind == VjodTitleKind.film ? null : widget.kind.color,
    ),
    size: Size.infinite,
  );
}

/// Les huit bords de l'image, sans son milieu.
class _HaloPainter extends CustomPainter {
  final ui.Image? image;
  final Color? tint;
  const _HaloPainter(this.image, this.tint);

  /// Le coin de l'image, qui garde sa taille ; le reste s'étire.
  static const _corner = 54.0;

  @override
  void paint(Canvas canvas, Size size) {
    final image = this.image;
    if (image == null) return;
    final paint = Paint()..filterQuality = FilterQuality.low;
    if (tint case final tint?) paint.colorFilter = ColorFilter.mode(tint, BlendMode.srcIn);
    final w = image.width.toDouble(), h = image.height.toDouble();
    final fromX = [0.0, _corner, w - _corner, w], fromY = [0.0, _corner, h - _corner, h];
    final cx = math.min(_corner, size.width / 2), cy = math.min(_corner, size.height / 2);
    final toX = [0.0, cx, size.width - cx, size.width];
    final toY = [0.0, cy, size.height - cy, size.height];
    for (var y = 0; y < 3; y++) {
      for (var x = 0; x < 3; x++) {
        if (x == 1 && y == 1) continue;
        canvas.drawImageRect(
          image,
          Rect.fromLTRB(fromX[x], fromY[y], fromX[x + 1], fromY[y + 1]),
          Rect.fromLTRB(toX[x], toY[y], toX[x + 1], toY[y + 1]),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_HaloPainter old) => old.image != image || old.tint != tint;
}

/// Les saisons rangées derrière : deux tranches claires, sans relief calculé.
class VjodSpines extends StatelessWidget {
  final double scale;
  const VjodSpines({super.key, this.scale = 1});

  static const width = 7.0;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: 5 * scale),
    child: SizedBox(
      width: width * scale,
      child: const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              Color(0xFF07080C),
              Color(0xFF07080C),
              Color(0x59EDEBE6),
              Color(0x59EDEBE6),
              Color(0xFF07080C),
              Color(0xFF07080C),
              Color(0x2EEDEBE6),
              Color(0x2EEDEBE6),
            ],
            stops: [0, 0.3, 0.3, 0.5, 0.5, 0.8, 0.8, 1],
          ),
        ),
      ),
    ),
  );
}
