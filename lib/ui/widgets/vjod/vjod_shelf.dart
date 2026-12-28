import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../offline_aware_image.dart';
import 'vjod_card_lines.dart';
import 'vjod_empty.dart';
import 'vjod_plank.dart';
import 'vjod_section.dart';
import 'vjod_title_kind.dart';
import 'vjod_widgets.dart';

/// Comment une rubrique range ses affiches : les films en grille de cadres
/// plats, les séries posées sur une planche fine.
enum VjodShelfKind { films, series }

/// Combien d'affiches tiennent sur une étagère, et l'écart qui les répartit
/// sur toute la largeur.
({int columns, double gap}) vjodShelfFit(
  double width,
  double cardWidth,
  double minGap,
) {
  // Une largeur calculée pour tomber juste peut donner 2,9999999 colonnes.
  final columns = ((width + minGap) / (cardWidth + minGap) + 1e-6)
      .floor()
      .clamp(1, 24);
  final gap = columns < 2
      ? 0.0
      : (width - columns * cardWidth) / (columns - 1);
  return (columns: columns, gap: gap < 0 ? 0 : gap);
}

/// La grille des films : cinq cadres de front, trois sur un téléphone, à la
/// taille des affiches de Séries. Chaque cadre laisse à son titre la largeur de
/// sa case.
({double cell, double frame}) vjodFilmGrid(double width, double scale, {required bool narrow}) {
  final cell = width / (narrow ? 3 : 5);
  return (cell: cell, frame: vjodSeriesGrid(width, scale, narrow: narrow).poster);
}

/// Les séries sur leurs étagères : cinq de front, trois sur un téléphone. La
/// première touche la marge de gauche et la dernière celle de droite : la même
/// distance des deux côtés de la tablette. Le titre prend toute la case, un peu
/// plus large que l'affiche, sauf pour la dernière, dont la case est l'affiche.
({double cell, double poster}) vjodSeriesGrid(double width, double scale, {required bool narrow}) {
  final columns = narrow ? 3 : 5;
  final wanted = narrow
      ? (width - (columns - 1) * 12 * scale) / columns
      // Entre deux affiches, près de la moitié de l'une d'elles.
      : width / (columns + (columns - 1) * 0.47);
  final poster = wanted.clamp(40.0, narrow ? 140 * scale : 280 * scale);
  return (cell: (width - poster) / (columns - 1), poster: poster);
}

/// Des affiches rangées sur autant de lignes qu'il en faut, dans une
/// [VjodCardPage] : seules celles proches de l'écran sont construites.
class VjodShelves extends VjodSliverPart {
  final VjodShelfKind kind;
  final double width;

  /// La largeur d'une case, titre compris.
  final double cell;

  /// Celle de la case au bout d'une rangée pleine, [cell] sinon.
  final double? lastCell;

  /// La hauteur des affiches, pour poser la tablette.
  final double posterHeight;
  final double scale;
  final int count;
  final Widget Function(int index) card;

  const VjodShelves({
    super.key,
    required this.kind,
    required this.width,
    required this.cell,
    this.lastCell,
    required this.posterHeight,
    required this.scale,
    required this.count,
    required this.card,
  });

  @override
  Widget build(BuildContext context) {
    final last = lastCell ?? cell;
    final columns = 1 + vjodShelfFit(width - last, cell, 0).columns;
    return SliverList.builder(
      itemCount: (count / columns).ceil(),
      itemBuilder: (context, line) {
        final from = line * columns;
        final here = math.min(columns, count - from);
        return VjodShelfLine(
          kind: kind,
          count: here,
          cell: cell,
          lastCell: here == columns ? last : cell,
          posterHeight: posterHeight,
          scale: scale,
          card: (i) => card(from + i),
        );
      },
    );
  }
}

/// Une rangée : des cadres sans étagère pour les films, une tablette sobre
/// pour les séries. Rien n'y est allumé : la lumière vient de l'affiche
/// choisie, et la suit partout.
class VjodShelfLine extends StatelessWidget {
  final VjodShelfKind kind;
  final int count;
  final double cell;

  /// La case du bout, [cell] sinon.
  final double? lastCell;
  final double posterHeight;
  final double scale;
  final Widget Function(int index) card;

  const VjodShelfLine({
    super.key,
    required this.kind,
    required this.count,
    required this.cell,
    this.lastCell,
    required this.posterHeight,
    required this.scale,
    required this.card,
  });

  @override
  Widget build(BuildContext context) {
    final s = scale;
    final cards = Padding(
      padding: EdgeInsets.only(top: 14 * s, bottom: 14 * s),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < count; i++)
            SizedBox(width: i == count - 1 ? lastCell ?? cell : cell, child: card(i)),
        ],
      ),
    );
    if (kind == VjodShelfKind.films) return cards;
    final plank = vjodPlankScale(s);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: -22 * s,
          right: -22 * s,
          top: 14 * s + posterHeight - VjodPlank.behind * plank,
          child: VjodPlank(scale: plank),
        ),
        cards,
      ],
    );
  }
}

/// L'échelle de la tablette dans Séries, dont les mesures sont celles d'une
/// télé de 1280 points ; celles de la tablette, d'une télé de 960.
double vjodPlankScale(double scale) => scale * 4 / 3;

/// Un film dans son cadre plat : un voile léger au repos, une lumière dorée
/// autour du seul cadre choisi. Son titre, sur deux lignes, est toujours écrit
/// dessous : rien ne bouge quand la sélection arrive.
class VjodFilmFrame extends StatelessWidget {
  final String? imageUrl;
  final String title;

  /// « ★ 8,1 · 2024 ».
  final String detail;

  /// Pas encore prêt : l'affiche est plus sombre.
  final bool dimmed;

  /// « Demandé », à la place du détail.
  final String? label;
  final Color? labelColor;

  /// Remplace le détail, sous le titre (mode simple).
  final Widget? action;

  /// Largeur du cadre ; le titre prend toute la case.
  final double frameWidth;
  final double scale;
  final bool autofocus;
  final FocusNode? focusNode;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final FocusOnKeyEventCallback? onKeyEvent;
  final ValueChanged<bool>? onFocusChange;

  const VjodFilmFrame({
    super.key,
    required this.imageUrl,
    required this.title,
    required this.frameWidth,
    required this.scale,
    required this.onTap,
    this.detail = '',
    this.dimmed = false,
    this.label,
    this.labelColor,
    this.action,
    this.autofocus = false,
    this.focusNode,
    this.onLongPress,
    this.onKeyEvent,
    this.onFocusChange,
  });

  @override
  Widget build(BuildContext context) {
    final s = scale;
    return Semantics(
      button: true,
      label: [title, ?label].join(', '),
      child: VjodFocusable(
        autofocus: autofocus,
        focusNode: focusNode,
        onTap: onTap,
        onLongPress: onLongPress,
        onKeyEvent: onKeyEvent,
        onFocusChange: onFocusChange,
        builder: (context, focused) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Toute la case se choisit : Bas trouve toujours le cadre dessous.
            const SizedBox(width: double.infinity),
            AnimatedScale(
              scale: focused ? 1.04 : 1,
              duration: const Duration(milliseconds: 150),
              child: SizedBox(
                width: frameWidth,
                height: frameWidth * 1.5,
                child: _frame(focused, s),
              ),
            ),
            SizedBox(height: 10 * s),
            ExcludeSemantics(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 6 * s),
                child: Column(
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: vjodInk,
                        fontSize: 18 * s,
                        height: 1.2,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (action == null)
                      _VjodUnder(
                        detail: detail,
                        label: label,
                        labelColor: labelColor,
                        bright: focused,
                        centered: true,
                        scale: s,
                      ),
                  ],
                ),
              ),
            ),
            if (action case final action?)
              Padding(padding: EdgeInsets.fromLTRB(6 * s, 6 * s, 6 * s, 0), child: action),
          ],
        ),
      ),
    );
  }

  Widget _frame(bool focused, double s) => Stack(
    clipBehavior: Clip.none,
    children: [
      if (focused)
        const Positioned(
          left: -28,
          top: -28,
          right: -28,
          bottom: -28,
          // Une lumière déjà peinte floue, étirée : aucun flou à calculer.
          child: Image(
            image: AssetImage('assets/halos/halo-cadre.webp'),
            centerSlice: Rect.fromLTWH(54, 54, 4, 4),
            fit: BoxFit.fill,
            excludeFromSemantics: true,
          ),
        ),
      // Des clés fixes : la lumière vient et part sans recharger l'affiche.
      Positioned.fill(
        key: const ValueKey('cadre'),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xFF2A2A30),
            borderRadius: BorderRadius.circular(2),
            border: Border.all(color: const Color(0x14FFFFFF), width: 0.8),
          ),
        ),
      ),
      Positioned.fill(
        key: const ValueKey('affiche'),
        left: 5 * s,
        top: 5 * s,
        right: 5 * s,
        bottom: 5 * s,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: focused
              ? BoxDecoration(border: Border.all(color: const Color(0xE0E8D2A8), width: 1.5))
              : BoxDecoration(color: Color(dimmed ? 0x85000000 : 0x24000000)),
          child: _VjodArt(imageUrl: imageUrl, missing: VjodEmptyArt.film),
        ),
      ),
    ],
  );
}

/// L'affiche, ou un dessin quand elle manque : le titre est écrit dessous.
class _VjodArt extends StatelessWidget {
  final String? imageUrl;
  final VjodEmptyArt missing;
  const _VjodArt({required this.imageUrl, required this.missing});

  @override
  Widget build(BuildContext context) {
    final none = ColoredBox(
      color: const Color(0xFF1B1C22),
      child: FractionallySizedBox(
        widthFactor: 0.6,
        heightFactor: 0.6,
        child: Image.asset(missing.asset, fit: BoxFit.contain, excludeFromSemantics: true),
      ),
    );
    final url = imageUrl;
    return SizedBox.expand(
      child: url == null
          ? none
          : OfflineAwareImage(imageUrl: url, fit: BoxFit.cover, errorWidget: (_, _, _) => none),
    );
  }
}

/// Sous le titre : la note et l'année, ou l'état d'une demande.
class _VjodUnder extends StatelessWidget {
  final String detail;
  final String? label;
  final Color? labelColor;
  final bool bright;
  final Color brightColor;
  final bool centered;
  final double scale;
  const _VjodUnder({
    required this.detail,
    required this.label,
    required this.labelColor,
    required this.bright,
    required this.scale,
    this.centered = false,
    this.brightColor = Colors.white,
  });

  @override
  Widget build(BuildContext context) {
    final s = scale;
    final text = label ?? detail;
    if (text.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(top: 3 * s),
      child: Row(
        mainAxisAlignment: centered ? MainAxisAlignment.center : MainAxisAlignment.start,
        children: [
          if (label != null) ...[
            Container(
              width: 7 * s,
              height: 7 * s,
              decoration: BoxDecoration(
                color: labelColor ?? AppColorScheme.accent,
                shape: BoxShape.circle,
              ),
            ),
            SizedBox(width: 6 * s),
          ],
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: bright ? brightColor : vjodInk.withValues(alpha: label != null ? 0.9 : 0.65),
                fontSize: 16 * s,
                height: 1.3,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Une série sur son étagère : les deux tranches d'un coffret, et la lumière
/// de l'onglet sous la seule choisie. Son titre, sur deux lignes, est toujours
/// écrit dessous : rien ne bouge quand la sélection arrive.
class VjodShelfPoster extends StatelessWidget {
  /// De l'affiche à son titre : la place de la tablette.
  static double titleGap(double scale) => VjodPlankLight.gap * vjodPlankScale(scale);

  final String? imageUrl;
  final String title;

  /// « ★ 8,1 · 2024 ».
  final String detail;

  /// Pas encore prête : l'affiche est plus sombre.
  final bool dimmed;

  /// « Demandé », à la place du détail.
  final String? label;
  final Color? labelColor;

  /// Remplace le détail, sous le titre (mode simple).
  final Widget? action;

  /// Largeur de l'affiche ; le titre prend toute la case.
  final double width;
  final double scale;
  final bool autofocus;
  final FocusNode? focusNode;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final FocusOnKeyEventCallback? onKeyEvent;
  final ValueChanged<bool>? onFocusChange;

  const VjodShelfPoster({
    super.key,
    required this.imageUrl,
    required this.title,
    required this.width,
    required this.scale,
    required this.onTap,
    this.detail = '',
    this.dimmed = false,
    this.label,
    this.labelColor,
    this.action,
    this.autofocus = false,
    this.focusNode,
    this.onLongPress,
    this.onKeyEvent,
    this.onFocusChange,
  });

  @override
  Widget build(BuildContext context) {
    final s = scale;
    final plank = vjodPlankScale(s);
    final height = width * 1.5;
    return Semantics(
      button: true,
      label: [title, ?label].join(', '),
      child: VjodFocusable(
        autofocus: autofocus,
        focusNode: focusNode,
        onTap: onTap,
        onLongPress: onLongPress,
        onKeyEvent: onKeyEvent,
        onFocusChange: onFocusChange,
        builder: (context, focused) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // Toute la case se choisit : Bas trouve toujours l'affiche dessous.
            const SizedBox(width: double.infinity),
            SizedBox(
              width: width,
              height: height,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  if (focused)
                    Positioned.fill(
                      child: VjodPlankLight(
                        color: VjodSection.series.color,
                        height: height,
                        scale: plank,
                      ),
                    ),
                  // Une clé fixe : l'affiche ne se recharge pas quand la lumière
                  // arrive.
                  Positioned.fill(
                    key: const ValueKey('affiche'),
                    child: AnimatedScale(
                      scale: focused ? 1.04 : 1,
                      alignment: Alignment.bottomCenter,
                      duration: const Duration(milliseconds: 150),
                      child: _box(focused, s),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(height: titleGap(s)),
            ExcludeSemantics(
              child: Padding(
                padding: EdgeInsets.only(right: 10 * s),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: vjodInk,
                        fontSize: 18 * s,
                        height: 1.2,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (action == null)
                      _VjodUnder(
                        detail: detail,
                        label: label,
                        labelColor: labelColor,
                        bright: focused,
                        brightColor: Color.lerp(VjodSection.series.color, Colors.white, 0.3)!,
                        scale: s,
                      ),
                  ],
                ),
              ),
            ),
            if (action case final action?)
              Padding(
                padding: EdgeInsets.only(top: 6 * s),
                child: SizedBox(width: width, child: action),
              ),
          ],
        ),
      ),
    );
  }

  Widget _box(bool focused, double s) => DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(4),
      boxShadow: vjodFocusRing(s * 0.7, on: focused),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ClipRRect(
            borderRadius: const BorderRadius.horizontal(left: Radius.circular(4)),
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(color: Color(dimmed && !focused ? 0x85000000 : 0)),
              child: _VjodArt(imageUrl: imageUrl, missing: VjodEmptyArt.serie),
            ),
          ),
        ),
        VjodSpines(scale: s),
      ],
    ),
  );
}
