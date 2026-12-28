import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../offline_aware_image.dart';
import 'vjod_card_lines.dart';
import 'vjod_widgets.dart';

/// Comment une rubrique range ses affiches : les films en grille de cadres
/// plats, les séries posées sur une planche fine.
enum VjodShelfKind {
  films(Color(0xFFDC7C9E), 'assets/halos/halo-films.webp'),
  series(Color(0xFFCC80C0), 'assets/halos/halo-series.webp');

  const VjodShelfKind(this.color, this.halo);

  /// La couleur de la rubrique, allumée sur la seule rangée active.
  final Color color;

  /// La lumière, déjà peinte floue : l'écran ne calcule aucun flou.
  final String halo;
}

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

/// La largeur d'affiche pour un écran étroit : un peu plus petite quand cela
/// en fait tenir une de plus par ligne. Sans cela, deux affiches se collent
/// aux bords d'un téléphone avec un grand trou au milieu.
double vjodShelfNarrowCard(double width, double cardWidth, double minGap) {
  final fit = vjodShelfFit(width, cardWidth, minGap);
  if (fit.gap < cardWidth / 2) return cardWidth;
  final more = fit.columns + 1;
  final tighter = (width - (more - 1) * minGap) / more;
  return tighter >= cardWidth * 0.78 ? tighter.floorToDouble() : cardWidth;
}

/// La grille des films : cinq cadres de front, trois sur un téléphone. Chaque
/// cadre laisse à son titre la largeur de sa case.
({double cell, double frame}) vjodFilmGrid(double width, double scale, {required bool narrow}) {
  final cell = width / (narrow ? 3 : 5);
  final wanted = narrow ? cell - 10 * scale : cell * 0.55;
  return (cell: cell, frame: wanted.clamp(40.0, narrow ? 120 * scale : 240 * scale));
}

/// Des affiches rangées sur autant d'étagères qu'il en faut, dans une
/// [VjodCardPage] : seules celles proches de l'écran sont construites.
class VjodShelves extends VjodSliverPart {
  final VjodShelfKind kind;
  final double width;
  final double cardWidth;
  final double minGap;
  final double scale;

  /// La première étagère garde une lueur quand rien n'est choisi.
  final bool lit;
  final bool still;

  /// La sélection de chaque affiche, dans l'ordre.
  final List<FocusNode> nodes;
  final Widget Function(int index) card;

  const VjodShelves({
    super.key,
    required this.kind,
    required this.width,
    required this.cardWidth,
    required this.minGap,
    required this.scale,
    required this.nodes,
    required this.card,
    this.lit = false,
    this.still = false,
  });

  @override
  Widget build(BuildContext context) {
    final fit = vjodShelfFit(width, cardWidth, minGap);
    return SliverList.builder(
      itemCount: (nodes.length / fit.columns).ceil(),
      itemBuilder: (context, line) {
        final from = line * fit.columns;
        final shelf = nodes.sublist(
          from,
          math.min(from + fit.columns, nodes.length),
        );
        return VjodShelfLine(
          kind: kind,
          count: shelf.length,
          cardWidth: cardWidth,
          gap: fit.gap,
          scale: scale,
          lit: lit && line == 0,
          still: still,
          nodes: shelf,
          card: (i) => card(from + i),
        );
      },
    );
  }
}

/// Une rangée d'affiches sur son étagère. La lumière suit l'affiche choisie :
/// seules sa place et sa transparence changent, jamais sa couleur.
class VjodShelfLine extends StatefulWidget {
  final VjodShelfKind kind;
  final int count;
  final double cardWidth;
  final double gap;
  final double scale;

  /// La première rangée garde une lueur quand rien n'est choisi.
  final bool lit;

  /// Petit appareil : la lumière se place sans glisser.
  final bool still;

  /// La sélection de chaque affiche, dans l'ordre : la lumière la suit même
  /// quand une affiche change de rangée sans perdre la sélection.
  final List<FocusNode> nodes;
  final Widget Function(int index) card;

  const VjodShelfLine({
    super.key,
    required this.kind,
    required this.count,
    required this.cardWidth,
    required this.gap,
    required this.scale,
    required this.nodes,
    required this.card,
    this.lit = false,
    this.still = false,
  });

  @override
  State<VjodShelfLine> createState() => _VjodShelfLineState();
}

class _VjodShelfLineState extends State<VjodShelfLine> {
  int? _focused;
  int _last = 0;

  @override
  void initState() {
    super.initState();
    _listen(widget.nodes);
    _read();
  }

  @override
  void didUpdateWidget(VjodShelfLine old) {
    super.didUpdateWidget(old);
    _unlisten(old.nodes);
    _listen(widget.nodes);
    _read();
  }

  @override
  void dispose() {
    _unlisten(widget.nodes);
    super.dispose();
  }

  void _listen(List<FocusNode> nodes) {
    for (final n in nodes) {
      n.addListener(_changed);
    }
  }

  void _unlisten(List<FocusNode> nodes) {
    for (final n in nodes) {
      n.removeListener(_changed);
    }
  }

  void _read() {
    final i = widget.nodes.indexWhere((n) => n.hasFocus);
    _focused = i < 0 ? null : i;
    if (i >= 0) _last = i;
  }

  void _changed() {
    if (mounted) setState(_read);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.scale;
    final w = widget.cardWidth;
    final posterH = w * 1.5;
    final active = _focused != null;
    final haloW = w * 4;
    final cards = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < widget.count; i++)
          Padding(
            padding: EdgeInsets.only(left: i == 0 ? 0 : widget.gap),
            child: SizedBox(
              width: w,
              child: widget.card(i),
            ),
          ),
      ],
    );
    // Les films n'ont pas d'étagère : la lumière est autour du cadre choisi.
    if (widget.kind == VjodShelfKind.films) {
      return Padding(padding: EdgeInsets.only(top: 8 * s, bottom: 14 * s), child: cards);
    }
    final topPad = 14 * s;
    return Padding(
      padding: EdgeInsets.only(bottom: 10 * s),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: w / 2 - haloW / 2,
            width: haloW,
            top: -20 * s,
            height: posterH + 60 * s,
            child: IgnorePointer(
              child: AnimatedSlide(
                duration: widget.still
                    ? Duration.zero
                    : const Duration(milliseconds: 240),
                curve: Curves.easeOutCubic,
                offset: Offset(_last * (w + widget.gap) / haloW, 0),
                child: AnimatedOpacity(
                  duration: widget.still
                      ? Duration.zero
                      : const Duration(milliseconds: 220),
                  opacity: active ? 0.8 : (widget.lit ? 0.35 : 0),
                  child: Image.asset(
                    widget.kind.halo,
                    fit: BoxFit.fill,
                    excludeFromSemantics: true,
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: -14 * s,
            right: -14 * s,
            top: topPad + posterH - 4 * s,
            child: _Plank(color: active ? widget.kind.color : vjodInk, on: active, scale: s),
          ),
          Padding(padding: EdgeInsets.only(top: topPad), child: cards),
        ],
      ),
    );
  }
}

/// La planche : deux dégradés fixes et un fil de lumière sur le bord.
class _Plank extends StatelessWidget {
  final Color color;
  final bool on;
  final double scale;
  const _Plank({required this.color, required this.on, required this.scale});

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Column(
      children: [
        ClipPath(
          clipper: const _PlankTop(),
          child: Container(
            height: 11 * scale,
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFF17181C), Color(0xFF2B2C32)],
              ),
            ),
          ),
        ),
        Container(
          height: 6 * scale,
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF1D1E23), Color(0xFF0E0F12)],
            ),
            border: Border(
              top: BorderSide(color: color.withValues(alpha: on ? 1 : 0.3)),
            ),
          ),
        ),
      ],
    ),
  );
}

class _PlankTop extends CustomClipper<Path> {
  const _PlankTop();

  @override
  Path getClip(Size size) => Path()
    ..moveTo(size.width * 0.02, 0)
    ..lineTo(size.width * 0.98, 0)
    ..lineTo(size.width, size.height)
    ..lineTo(0, size.height)
    ..close();

  @override
  bool shouldReclip(_PlankTop oldClipper) => false;
}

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
          child: _VjodArt(imageUrl: imageUrl, title: title, scale: s),
        ),
      ),
    ],
  );
}

/// L'affiche, ou son titre quand elle manque.
class _VjodArt extends StatelessWidget {
  final String? imageUrl;
  final String title;
  final double scale;
  const _VjodArt({required this.imageUrl, required this.title, required this.scale});

  @override
  Widget build(BuildContext context) {
    final s = scale;
    final name = Container(
      color: const Color(0xFF1B1C22),
      alignment: Alignment.center,
      padding: EdgeInsets.all(8 * s),
      child: Text(
        title,
        maxLines: 5,
        textAlign: TextAlign.center,
        overflow: TextOverflow.ellipsis,
        style: vjodDisplay(18 * s, height: 1.15),
      ),
    );
    final url = imageUrl;
    return SizedBox.expand(
      child: url == null
          ? name
          : OfflineAwareImage(imageUrl: url, fit: BoxFit.cover, errorWidget: (_, _, _) => name),
    );
  }
}

/// Sous le titre : la note et l'année, ou l'état d'une demande.
class _VjodUnder extends StatelessWidget {
  final String detail;
  final String? label;
  final Color? labelColor;
  final bool bright;
  final bool centered;
  final double scale;
  const _VjodUnder({
    required this.detail,
    required this.label,
    required this.labelColor,
    required this.bright,
    required this.scale,
    this.centered = false,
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
                color: bright ? Colors.white : vjodInk.withValues(alpha: label != null ? 0.9 : 0.65),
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

/// Une affiche sur son étagère : les deux tranches d'un coffret de série. Rien n'est posé dessus ; sans affiche, le titre est
/// écrit à la place.
class VjodShelfPoster extends StatelessWidget {
  final VjodShelfKind kind;
  final String? imageUrl;
  final String title;

  /// Sous l'affiche choisie, ou toujours au doigt : « ★ 8,1 · 2024 ».
  final String detail;
  final bool alwaysNamed;

  /// Ce qui n'est pas prêt : « À demander », « Demandé ».
  final String? label;
  final Color? labelColor;

  /// Remplace le détail, sous le titre (mode simple).
  final Widget? action;
  final double width;
  final double scale;
  final bool autofocus;
  final FocusNode? focusNode;
  final VoidCallback onTap;

  const VjodShelfPoster({
    super.key,
    required this.kind,
    required this.imageUrl,
    required this.title,
    required this.width,
    required this.scale,
    required this.onTap,
    this.detail = '',
    this.alwaysNamed = false,
    this.label,
    this.labelColor,
    this.action,
    this.autofocus = false,
    this.focusNode,
  });

  @override
  Widget build(BuildContext context) {
    final s = scale;
    final films = kind == VjodShelfKind.films;
    final name = Container(
      color: const Color(0xFF1B1C22),
      alignment: Alignment.center,
      padding: EdgeInsets.all(10 * s),
      child: Text(
        title,
        maxLines: 5,
        textAlign: TextAlign.center,
        overflow: TextOverflow.ellipsis,
        style: vjodDisplay(20 * s, height: 1.15),
      ),
    );
    final url = imageUrl;
    final art = url == null
        ? name
        : OfflineAwareImage(
            imageUrl: url,
            fit: BoxFit.cover,
            errorWidget: (_, _, _) => name,
          );
    return Semantics(
      button: true,
      label: [title, ?label].join(', '),
      child: VjodFocusable(
        autofocus: autofocus,
        focusNode: focusNode,
        onTap: onTap,
        builder: (context, focused) {
          final named = focused || alwaysNamed;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                height: width * 1.5,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(4),
                  boxShadow: vjodFocusRing(s, on: focused),
                ),
                child: films
                    ? DecoratedBox(
                        decoration: BoxDecoration(
                          color: const Color(0xFF131419),
                          borderRadius: BorderRadius.circular(3),
                          border: Border.all(color: const Color(0xFF6A6C75)),
                        ),
                        child: Padding(
                          padding: EdgeInsets.all(4 * s),
                          child: SizedBox.expand(child: art),
                        ),
                      )
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: ClipRRect(
                              borderRadius: const BorderRadius.horizontal(
                                left: Radius.circular(4),
                              ),
                              child: art,
                            ),
                          ),
                          _Spines(scale: s),
                        ],
                      ),
              ),
              // La place du texte est toujours gardée : rien ne saute quand la
              // sélection arrive.
              SizedBox(height: (films ? 9 : 20) * s),
              if (action != null) ...[
                ExcludeSemantics(
                  child: SizedBox(
                    height: MediaQuery.textScalerOf(context).scale(26 * s),
                    child: named ? _name(s) : null,
                  ),
                ),
                action!,
              ] else
                ExcludeSemantics(
                  child: SizedBox(
                    height: MediaQuery.textScalerOf(context).scale(44 * s),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (named)
                            _name(s),
                          if (label != null)
                            Row(
                              children: [
                                Container(
                                  width: 7 * s,
                                  height: 7 * s,
                                  decoration: BoxDecoration(
                                    color: labelColor ?? AppColorScheme.accent,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                SizedBox(width: 6 * s),
                                Flexible(child: _line(label!, s, 0.9)),
                              ],
                            )
                          else if (named && detail.isNotEmpty)
                            _line(detail, s, 0.65),
                        ],
                      ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _name(double s) => Text(
    title,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(
      color: vjodInk,
      fontSize: 16 * s,
      height: 1.3,
      fontWeight: FontWeight.w600,
    ),
  );

  Widget _line(String text, double s, double alpha) => Text(
    text,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(
      color: vjodInk.withValues(alpha: alpha),
      fontSize: 15 * s,
      height: 1.3,
    ),
  );
}

/// Les saisons rangées derrière : deux tranches claires, sans relief calculé.
class _Spines extends StatelessWidget {
  final double scale;
  const _Spines({required this.scale});

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: 5 * scale),
    child: SizedBox(
      width: 7 * scale,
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
