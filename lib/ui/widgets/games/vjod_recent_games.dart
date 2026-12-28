// « Reprendre » en tête de Jeux : les dernières parties, en cartouches.
import 'package:flutter/material.dart';

import '../../../data/services/games/local_games.dart';
import '../../../util/game_library.dart';
import '../../../util/games/recent_games.dart';
import '../game/game_poster_card.dart';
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
    final unit = VjodCartridgeRow.unit * s;
    // Toutes les familles se mêlent ici : chacune se pose sur la même ligne.
    var tallest = 0.0;
    for (final g in games) {
      final f = gameFamilyOf(name: g.system, core: g.system);
      final h = unit * f.widthFactor * f.ratio;
      if (h > tallest) tallest = h;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        VjodGameRowTitle('Reprendre', scale: s, side: side),
        VjodCartridgeRow(
          count: games.length,
          scale: s,
          side: side,
          imageHeight: tallest,
          card: (i) => _card(games[i], unit, tallest, autofocus && i == 0),
        ),
      ],
    );
  }

  Widget _card(RecentGame g, double unit, double slot, bool autofocus) {
    final family = gameFamilyOf(name: g.system, core: g.system);
    final width = unit * family.widthFactor;
    final ids = recentGameIds(g.route);
    final local = ids == null ? null : LocalGamesStore.instance.byId(ids.gameId);
    final cover = ids == null || local != null
        ? ''
        : gamesApiForLibrary(ids.libraryId)?.thumbUrl(libraryId: ids.libraryId, gameId: ids.gameId) ?? '';
    return GamePosterCard(
      key: ValueKey('reprendre-${g.route}'),
      family: family,
      imageUrl: cover.isEmpty ? null : cover,
      loadArtwork: cover.isNotEmpty || local != null,
      artwork: local == null
          ? null
          : LocalGameCover(system: local.system, title: local.title, fileName: local.fileName),
      title: g.title,
      caption: g.system.isEmpty ? null : g.system,
      fileName: '',
      seed: g.route,
      width: width,
      imageHeight: width * family.ratio,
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
  const VjodGameRowTitle(this.title, {super.key, this.scale = 1, this.side = 16});

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(side, 22 * scale, side, 6 * scale),
    child: Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(color: vjodInk, fontSize: 24 * scale, fontWeight: FontWeight.w700),
    ),
  );
}

/// Des cartouches côte à côte, leur titre dessous : la hauteur vient de
/// l'image, avec la place de grandir quand elle est choisie.
class VjodCartridgeRow extends StatelessWidget {
  final int count;
  final double scale;
  final double side;
  final double imageHeight;
  final Widget Function(int index) card;
  final Key? listKey;

  const VjodCartridgeRow({
    super.key,
    required this.count,
    required this.imageHeight,
    required this.card,
    this.scale = 1,
    this.side = 16,
    this.listKey,
  });

  /// La largeur d'une affiche, dont chaque famille tire la sienne.
  static const unit = 142.0;

  @override
  Widget build(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    return SizedBox(
      height: imageHeight * 1.14 + 6 + 42 * textScale,
      child: ListView.separated(
        key: listKey,
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        padding: EdgeInsets.fromLTRB(side, imageHeight * 0.14, side, 0),
        itemCount: count,
        separatorBuilder: (_, _) => SizedBox(width: 20 * scale),
        itemBuilder: (context, i) => card(i),
      ),
    );
  }
}
