// VJOD : chercher un jeu dans toute la bibliothèque (toutes les consoles,
// RomM, serveur et appareil), comme on cherche une chaîne dans Direct.
// Majuscules, accents et ponctuation ne comptent pas ; chaque mot tapé doit
// commencer un mot du titre ou du nom de fichier (« mario kart », « zelda »).
import 'package:server_core/server_core.dart';

import '../../data/services/games/local_games.dart';
import '../accent_folding.dart';
import '../game_browse_filter.dart';

/// Un jeu qu'on peut trouver : sa bibliothèque, le nom de sa console, sa
/// jaquette (vide si aucune) et, pour un jeu de l'appareil, le jeu lui-même.
class GameSearchItem {
  GameSearchItem({
    required this.libraryId,
    required this.systemName,
    required this.game,
    this.cover = '',
    this.local,
  }) : index = GameBrowseTextIndex(game.title, alternateText: game.fileName);

  final String libraryId;
  final String systemName;
  final GameSummary game;
  final String cover;
  final LocalGame? local;

  /// Préparé une fois : des milliers de jeux, une recherche à chaque lettre.
  final GameBrowseTextIndex index;

  /// Même jeu sur la même console (RomM et le serveur lisent souvent le même
  /// dossier) : on ne le montre qu'une fois.
  String get duplicateKey => '${index.sortKey}#${foldForSearch(systemName)}';
}

/// Où chercher depuis une bibliothèque, comme les rangées de l'écran Jeux :
/// RomM toujours (s'il est branché), y compris depuis la page « Jeux » de
/// l'appareil, qui montre ses rangées quand le serveur n'a pas de jeux ; le
/// serveur sauf depuis RomM ou l'appareil ; l'appareil sauf depuis RomM.
/// Pur, testé.
({bool romm, bool server, bool device}) gameSearchScope({
  required bool rommLibrary,
  required bool localLibrary,
}) => (romm: true, server: !rommLibrary && !localLibrary, device: !rommLibrary);

/// Les jeux qui répondent à [query] : ceux dont le titre commence par ce qui
/// est tapé d'abord, puis par ordre alphabétique ; un seul exemplaire d'un
/// même jeu sur une même console (le premier de [items] gagne) ; [max] au
/// plus. Rien tant que rien n'est tapé. Pur, testé.
List<GameSearchItem> searchGameItems(
  List<GameSearchItem> items,
  String query, {
  int max = 120,
}) {
  final words = gameBrowseQueryWords(query);
  if (words.isEmpty) return const [];
  final start = foldForSearch(query.trim());
  final seen = <String>{};
  final found = <GameSearchItem>[];
  for (final item in items) {
    if (!item.index.matches(queryWords: words)) continue;
    if (!seen.add(item.duplicateKey)) continue;
    found.add(item);
  }
  int rank(GameSearchItem i) => i.index.sortKey.startsWith(start) ? 0 : 1;
  found.sort((a, b) {
    final byRank = rank(a).compareTo(rank(b));
    if (byRank != 0) return byRank;
    final byTitle = a.index.sortKey.compareTo(b.index.sortKey);
    return byTitle != 0 ? byTitle : a.systemName.compareTo(b.systemName);
  });
  return found.length > max ? found.sublist(0, max) : found;
}
