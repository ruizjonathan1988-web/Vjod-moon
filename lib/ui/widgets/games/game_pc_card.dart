import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../util/games/game_pc.dart';
import '../../../util/games/game_pc_service.dart';
import '../../../util/games/game_pc_share.dart';
import '../../navigation/destinations.dart';
import '../vjod/vjod_widgets.dart';

/// La carte « PC de ton pote » en tête de la bibliothèque de jeux : le voyant
/// libre / occupé / éteint et le nombre de jeux, et un appui ouvre l'écran
/// du PC. Visible d'emblée pour les profils qui peuvent ajouter un PC
/// (« À régler » tant qu'il n'y en a pas), et pour ceux qu'un ami a ajoutés
/// à son PC.
class GamePcCard extends StatefulWidget {
  final double scale;
  final FocusNode? focusNode;

  const GamePcCard({super.key, this.scale = 1, this.focusNode});

  @override
  State<GamePcCard> createState() => _GamePcCardState();
}

class _GamePcCardState extends State<GamePcCard> {
  GamePcConfig? _config;
  GamePcStatus? _status;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    var config = await GamePcStore.load();
    if (mounted) setState(() => _config = config);
    // Les PC réglés par les amis arrivent par Ma TV.
    if (await GamePcShare.pull()) config = await GamePcStore.load();
    if (!mounted) return;
    setState(() => _config = config);
    if (!config.isSet) return;
    final status = await GamePcSunshine.status(config);
    if (mounted) setState(() => _status = status);
  }

  Future<void> _open() async {
    await context.push(Destinations.gamePc);
    // La liste a pu changer sur l'écran du PC.
    if (mounted) unawaited(_load());
  }

  @override
  Widget build(BuildContext context) {
    final config = _config;
    if (config == null || (!config.isSet && !gamePcOwner)) {
      return const SizedBox.shrink();
    }
    final s = widget.scale;
    final status = _status;
    final label = config.isSet
        ? gamePcCardSubtitle(status?.state, config.games.length)
        : 'À régler : appuie ici, une seule fois pour tes amis';
    final color = switch (status?.state) {
      GamePcState.free => const Color(0xFF3DDC84),
      GamePcState.busy => const Color(0xFFFFB020),
      _ => vjodInk.withValues(alpha: 0.35),
    };
    return VjodFocusable(
      focusNode: widget.focusNode,
      onTap: _open,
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
            Icon(Icons.sports_esports_rounded, color: vjodInk, size: 30 * s),
            SizedBox(width: 14 * s),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    config.isSet ? config.label : 'PC de ton pote',
                    style: TextStyle(
                      color: vjodInk,
                      fontSize: 19 * s,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  SizedBox(height: 4 * s),
                  Row(
                    children: [
                      Container(
                        width: 10 * s,
                        height: 10 * s,
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                        ),
                      ),
                      SizedBox(width: 8 * s),
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: vjodInk.withValues(alpha: 0.7),
                            fontSize: 15 * s,
                          ),
                        ),
                      ),
                    ],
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
