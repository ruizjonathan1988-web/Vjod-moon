// « Reprendre » en tête de Jeux : les dernières parties, en cartouches.
import 'package:flutter/material.dart';

import '../../../data/services/games/local_games.dart';
import '../../../util/game_library.dart';
import '../../../util/games/recent_games.dart';
import '../game/game_poster_card.dart';
import '../vjod/vjod_plank.dart';
import '../vjod/vjod_widgets.dart';
import 'game_cartridge.dart';
import 'local_game_cover.dart';

/// La bibliothèque et le jeu d'une partie récente, lus dans l'adresse de sa
/// fiche (`/game/<bibliothèque>/<jeu>`), ou null. Pur, testé.
({String libraryId, String gameId})? recentGameIds(String route) {
  final List<String> parts;
  try {
    parts = Uri.parse(route).pathSegments;
  } on FormatException {
    return null;
  }
  if (parts.length != 3 || parts[0] != 'game') return null;
  if (parts[1].isEmpty || parts[2].isEmpty) return null;
  return (libraryId: parts[1], gameId: parts[2]);
}

class VjodRecentGames extends StatelessWidget {
  final List<RecentGame> games;
  final double scale;
  final double side;

  /// La dernière partie prend la sélection à l'ouverture, sur la télé.
  final bool autofocus;
  final ValueChanged<RecentGame> onOpen;

  const VjodRecentGames({
    super.key,
    required this.games,
    required this.onOpen,
    this.scale = 1,
    this.side = 16,
    this.autofocus = false,
  });

  @override
  Widget build(BuildContext context) {
    final s = scale;
    final fit = GameShelfFit.of(MediaQuery.sizeOf(context).width, scale: s, side: side);
    // Toutes les consoles se mêlent ici : chacune se pose sur la même tablette.
    final shells = [for (final g in games) _shellOf(g)];
    final slot = fit.slotOf(shells);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        VjodGameRowTitle('Reprendre', scale: s, side: side),
        VjodCartridgeRow(
          count: games.length,
          scale: s,
          side: side,
          fit: fit,
          slot: slot,
          card: (i) => _card(games[i], fit, shells[i], slot, autofocus && i == 0),
        ),
      ],
    );
  }

  static GameShell _shellOf(RecentGame g) {
    final ids = recentGameIds(g.route);
    final local = ids == null ? null : LocalGamesStore.instance.byId(ids.gameId);
    return gameShellOf(
      vjodConsoleOf(name: g.system, core: g.system),
      system: g.system,
      fileName: local?.fileName ?? '',
    );
  }

  Widget _card(RecentGame g, GameShelfFit fit, GameShell shell, double slot, bool autofocus) {
    final size = fit.sizeOf(shell);
    final ids = recentGameIds(g.route);
    final local = ids == null ? null : LocalGamesStore.instance.byId(ids.gameId);
    final cover = ids == null || local != null
        ? ''
        : gamesApiForLibrary(ids.libraryId)?.thumbUrl(libraryId: ids.libraryId, gameId: ids.gameId) ?? '';
    return GamePosterCard(
      key: ValueKey('reprendre-${g.route}'),
      shell: shell,
      shelfScale: scale,
      textWidth: fit.pitch - 14 * scale,
      imageUrl: cover.isEmpty ? null : cover,
      loadArtwork: cover.isNotEmpty || local != null,
      artwork: local == null
          ? null
          : LocalGameCover(system: local.system, title: local.title, fileName: local.fileName),
      title: g.title,
      caption: g.system.isEmpty
          ? null
          : vjodConsoleOf(name: g.system, core: g.system)?.label ?? g.system,
      fileName: '',
      seed: g.route,
      width: size.width,
      imageHeight: size.height,
      artworkSlotHeight: slot,
      autofocus: autofocus,
      onTap: () => onOpen(g),
    );
  }
}

/// Le titre d'une rangée de Jeux, comme sur les autres écrans.
class VjodGameRowTitle extends StatelessWidget {
  final String title;
  final double scale;
  final double side;

  /// L'icône de la console, devant le titre.
  final VjodConsole? console;
  const VjodGameRowTitle(this.title, {super.key, this.scale = 1, this.side = 16, this.console});

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(side, 22 * scale, side, 6 * scale),
    child: Row(
      children: [
        if (console case final console?) ...[
          GameConsoleIcon(console, height: 26 * scale),
          SizedBox(width: 10 * scale),
        ],
        Flexible(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: vjodInk, fontSize: 24 * scale, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    ),
  );
}

/// L'icône d'une console (sa manette, ou elle-même).
class GameConsoleIcon extends StatelessWidget {
  final VjodConsole console;
  final double height;
  const GameConsoleIcon(this.console, {super.key, required this.height});

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(maxWidth: height * 1.75),
    child: Image.asset(
      console.icon,
      height: height,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
      excludeFromSemantics: true,
    ),
  );
}

/// Des coques posées sur leur tablette, leur titre dessous.
class VjodCartridgeRow extends StatelessWidget {
  final int count;
  final double scale;
  final double side;
  final GameShelfFit fit;

  /// La hauteur de la plus haute coque de la rangée.
  final double slot;
  final Widget Function(int index) card;
  final Key? listKey;

  const VjodCartridgeRow({
    super.key,
    required this.count,
    required this.fit,
    required this.slot,
    required this.card,
    this.scale = 1,
    this.side = 16,
    this.listKey,
  });

  @override
  Widget build(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    // La place de grandir un peu quand un jeu est choisi.
    final top = 16 * scale;
    return SizedBox(
      height: top + slot + VjodPlankLight.gap * scale + 42 * textScale,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: 6 * scale,
            right: 6 * scale,
            top: top + slot - VjodPlank.behind * scale,
            child: VjodPlank(scale: scale),
          ),
          Positioned.fill(
            child: ListView.builder(
              key: listKey,
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              padding: EdgeInsets.fromLTRB(side, top, side, 0),
              itemExtent: fit.pitch,
              itemCount: count,
              itemBuilder: (context, i) => Align(alignment: Alignment.topLeft, child: card(i)),
            ),
          ),
        ],
      ),
    );
  }
}
