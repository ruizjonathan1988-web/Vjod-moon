import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../offline_aware_image.dart';
import 'vjod_card_lines.dart';
import 'vjod_widgets.dart';

/// Une rubrique posée sur ses étagères : les films s'accrochent sous une
/// rampe de lumière, les séries se posent sur une planche fine.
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
    final films = widget.kind == VjodShelfKind.films;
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
    // La rampe est au-dessus des films ; la planche, sous les séries, là où
    // finissent les affiches.
    final topPad = films ? 20 * s : 14 * s;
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
          if (films)
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: _Rail(color: active ? widget.kind.color : vjodInk, on: active, scale: s),
            )
          else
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

/// La rampe : un trait qui s'éteint aux deux bouts.
class _Rail extends StatelessWidget {
  final Color color;
  final bool on;
  final double scale;
  const _Rail({required this.color, required this.on, required this.scale});

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Container(
      height: 2 * scale,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            color.withValues(alpha: 0),
            color.withValues(alpha: on ? 0.9 : 0.4),
            color.withValues(alpha: on ? 0.9 : 0.4),
            color.withValues(alpha: 0),
          ],
          stops: const [0, 0.08, 0.92, 1],
        ),
      ),
    ),
  );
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

/// Une affiche sur son étagère : le cadre fin d'un film, les deux tranches
/// d'un coffret de série. Rien n'est posé dessus ; sans affiche, le titre est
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
