import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../data/services/vjod/arena/arena.dart';
import '../../navigation/destinations.dart';
import '../vjod/vjod_widgets.dart';

/// VJOD 5.89 : la carte « VJOD Arena » en tête de Jeux. Seulement si
/// l'appareil connaît Ma TV, qui garde les tournois.
class ArenaCard extends StatelessWidget {
  const ArenaCard({super.key, required this.libraryId, this.scale = 1});

  final String libraryId;
  final double scale;

  static bool get available => ArenaApi().available;

  @override
  Widget build(BuildContext context) {
    final s = scale;
    return VjodFocusable(
      onTap: () => context.push(Destinations.arenaOf(libraryId)),
      builder: (context, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: EdgeInsets.symmetric(horizontal: 18 * s, vertical: 14 * s),
        decoration: BoxDecoration(
          color: AppColorScheme.surface,
          borderRadius: BorderRadius.circular(10 * s),
          boxShadow: vjodFocusRing(s, on: focused),
        ),
        child: Row(
          children: [
            Icon(Icons.emoji_events_rounded, color: vjodInk, size: 30 * s),
            SizedBox(width: 14 * s),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'VJOD Arena',
                    style: TextStyle(color: vjodInk, fontSize: 19 * s, fontWeight: FontWeight.w700),
                  ),
                  SizedBox(height: 4 * s),
                  Text(
                    'Les tournois entre potes : le tableau, les matchs en direct, le palmarès',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: vjodInk.withValues(alpha: 0.7), fontSize: 15 * s),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: vjodInk.withValues(alpha: 0.6), size: 28 * s),
          ],
        ),
      ),
    );
  }
}
