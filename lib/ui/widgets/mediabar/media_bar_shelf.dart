import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';

import '../vjod/vjod_wide_card.dart';
import '../vjod/vjod_widgets.dart';

/// La rangée que la bannière de VJOD porte sous « Ce soir » : ce qu'il y a à
/// reprendre, ou à défaut les autres idées de la soirée.
class MediaBarShelf {
  final String title;

  /// Zéro tant que la rangée arrive : sa place est tenue par des cartes vides.
  final int count;

  /// Le nom lu à voix haute d'une carte.
  final String Function(int index) label;
  final Widget Function(int index, double width, double scale, bool focused) card;
  final void Function(int index) onOpen;
  final void Function(int index)? onLongPress;

  /// La carte [index] vient d'être choisie à la télécommande.
  final void Function(int index)? onReached;

  const MediaBarShelf({
    required this.title,
    required this.count,
    required this.label,
    required this.card,
    required this.onOpen,
    this.onLongPress,
    this.onReached,
  });
}

/// Le dessin de [MediaBarShelf]. [selected] est la carte que tient la
/// télécommande, ou null : la rangée glisse pour la garder à l'écran.
class MediaBarShelfRow extends StatefulWidget {
  final MediaBarShelf shelf;
  final int? selected;
  final double scale;
  final double inset;

  const MediaBarShelfRow({
    super.key,
    required this.shelf,
    required this.selected,
    required this.scale,
    required this.inset,
  });

  static const cardWidth = 270.0;
  static const gap = 24.0;

  @override
  State<MediaBarShelfRow> createState() => _MediaBarShelfRowState();
}

class _MediaBarShelfRowState extends State<MediaBarShelfRow> {
  final _scroll = ScrollController();

  @override
  void didUpdateWidget(MediaBarShelfRow old) {
    super.didUpdateWidget(old);
    final at = widget.selected;
    if (at != null && at != old.selected) _reveal(at);
  }

  void _reveal(int index) {
    if (!_scroll.hasClients) return;
    final s = widget.scale;
    final step = (MediaBarShelfRow.cardWidth + MediaBarShelfRow.gap) * s;
    final position = _scroll.position;
    final start = index * step;
    final end = start + MediaBarShelfRow.cardWidth * s + 2 * widget.inset;
    var target = position.pixels;
    if (start < target) target = start;
    if (end > target + position.viewportDimension) {
      target = end - position.viewportDimension;
    }
    target = target.clamp(position.minScrollExtent, position.maxScrollExtent);
    if (target == position.pixels) return;
    _scroll.animateTo(
      target,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.scale;
    final shelf = widget.shelf;
    final width = MediaBarShelfRow.cardWidth * s;
    final height = VjodWideFace.heightFor(width);
    // La marge laisse au contour de la carte choisie la place de se dessiner.
    final ring = 8 * s;
    final waiting = shelf.count == 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: widget.inset),
          child: VjodRowHeader(title: shelf.title, scale: s),
        ),
        SizedBox(height: 4 * s),
        SizedBox(
          height: height + 2 * ring,
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(context).copyWith(
              scrollbars: false,
              dragDevices: PointerDeviceKind.values.toSet(),
            ),
            child: ListView.separated(
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              // La lumière de la carte choisie dépasse de la rangée.
              clipBehavior: Clip.none,
              padding: EdgeInsets.symmetric(horizontal: widget.inset, vertical: ring),
              itemCount: waiting ? 4 : shelf.count,
              separatorBuilder: (_, _) => SizedBox(width: MediaBarShelfRow.gap * s),
              itemBuilder: (context, index) {
                if (waiting) {
                  return Container(
                    width: width,
                    decoration: BoxDecoration(
                      color: vjodInk.withValues(alpha: 0.05),
                      borderRadius: BorderRadius.circular(10 * s),
                    ),
                  );
                }
                return Semantics(
                  button: true,
                  label: shelf.label(index),
                  excludeSemantics: true,
                  onTap: () => shelf.onOpen(index),
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      onTap: () => shelf.onOpen(index),
                      onLongPress: shelf.onLongPress == null
                          ? null
                          : () => shelf.onLongPress!(index),
                      onSecondaryTap: shelf.onLongPress == null
                          ? null
                          : () => shelf.onLongPress!(index),
                      child: shelf.card(index, width, s, widget.selected == index),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}
