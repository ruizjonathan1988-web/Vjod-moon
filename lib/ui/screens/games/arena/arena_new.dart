import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../data/services/vjod/arena/arena.dart';
import '../../../../playback/game_netplay.dart';
import '../../../../util/game_cores.dart';
import '../../../../util/games/game_search.dart';
import '../../../navigation/destinations.dart';
import '../../../widgets/vjod/vjod_action_sheet.dart';
import 'arena_widgets.dart';

/// Un tournoi peut se jouer sur ce jeu : Ma TV est là, VJOD a la console, et
/// le jeu n'est pas connu comme solo.
bool arenaFits({required String core, int? players}) =>
    ArenaApi().available && gameCoreSupported(core) && netplayFitsPlayers(players);

ArenaGame arenaGameOf({
  required String libraryId,
  required String gameId,
  required String core,
  required String title,
}) => ArenaGame(
  title: title,
  core: core,
  route: Destinations.gamePlayerOf(libraryId, gameId, core: core, name: title),
);

/// Choisit la formule, ouvre le tournoi et montre sa page.
Future<void> startArenaCup(BuildContext context, ArenaGame game) async {
  final kind = await showVjodActionSheet(
    context,
    title: 'Nouveau tournoi',
    subtitle: game.title,
    actions: const [
      VjodSheetAction('elim', Icons.account_tree_rounded, 'Élimination directe, de 2 à 16 joueurs'),
      VjodSheetAction('poule', Icons.groups_rounded, 'Tout le monde se rencontre, de 3 à 8 joueurs'),
    ],
  );
  if (kind == null || !context.mounted) return;
  final me = arenaMe();
  final api = ArenaApi();
  final reply = await api.create(me: me, game: game, pool: kind == 'poule', players: [me]);
  api.close();
  if (!context.mounted) return;
  final cup = reply.value;
  if (cup == null) {
    arenaSay(context, reply.error);
    return;
  }
  await context.push(Destinations.arenaCupOf(cup.id));
}

/// Choisit d'abord le jeu (la loupe de Jeux), puis comme [startArenaCup].
Future<void> startArenaCupFromSearch(BuildContext context, String libraryId) async {
  final item = await context.push<GameSearchItem>('${Destinations.gameSearchOf(libraryId)}?choix=1');
  if (item == null || !context.mounted) return;
  await startArenaCup(
    context,
    arenaGameOf(
      libraryId: item.libraryId,
      gameId: item.game.id,
      core: item.game.core,
      title: item.game.title,
    ),
  );
}
