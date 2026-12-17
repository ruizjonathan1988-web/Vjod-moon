import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../playback/game_netplay_relay.dart';
import '../../screens/games/netplay_sheet.dart';
import '../vjod/vjod_widgets.dart';

/// VJOD 5.57 : la carte « Jouer à deux en ligne » en tête de Jeux. Un appui
/// montre les parties ouvertes par les amis (par Ma TV) pour les rejoindre.
/// Android seulement, et seulement si l'appareil connaît Ma TV.
class NetplayCard extends StatelessWidget {
  const NetplayCard({super.key, this.scale = 1});

  final double scale;

  /// La carte a sa place sur cet appareil.
  static bool get available =>
      !kIsWeb && Platform.isAndroid && NetplayRelayApi().available;

  @override
  Widget build(BuildContext context) {
    final s = scale;
    return VjodFocusable(
      onTap: () => showJoinRoomsSheet(context),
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
            Icon(Icons.people_alt_rounded, color: vjodInk, size: 30 * s),
            SizedBox(width: 14 * s),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Jouer à deux en ligne',
                    style: TextStyle(
                      color: vjodInk,
                      fontSize: 19 * s,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  SizedBox(height: 4 * s),
                  Text(
                    'Rejoindre une partie, ou ouvre un jeu pour en créer une',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: vjodInk.withValues(alpha: 0.7),
                      fontSize: 15 * s,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              color: vjodInk.withValues(alpha: 0.6),
              size: 28 * s,
            ),
          ],
        ),
      ),
    );
  }
}
