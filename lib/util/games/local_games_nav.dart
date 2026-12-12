import '../../data/models/aggregated_library.dart';
import '../../data/services/games/local_games.dart';
import '../game_library.dart';
import 'merged_game_library.dart';

/// Name of the entry that opens the device games when the server has no
/// games library.
const String localGamesNavName = 'Jeux';

/// [libraries] with a « Jeux » entry for the games stored on the device,
/// added when there are some and no server games library is listed (no
/// Moonbase plugin, or the list could not be loaded offline). With a server
/// games library, the device games already show inside it.
///
/// [hasLocalGames] defaults to [LocalGamesStore.instance] having games.
List<AggregatedLibrary> withLocalGamesLibrary(
  List<AggregatedLibrary> libraries, {
  bool? hasLocalGames,
}) {
  bool local;
  try {
    local = hasLocalGames ?? LocalGamesStore.instance.games.isNotEmpty;
  } catch (_) {
    local = false;
  }
  if (!local) return libraries;
  for (final library in libraries) {
    if (library.id == localGamesLibraryId) return libraries;
    if (isGameLibrary(library.id, library.collectionType, library.name)) {
      return libraries;
    }
  }
  return [
    ...libraries,
    const AggregatedLibrary(
      id: localGamesLibraryId,
      name: localGamesNavName,
      collectionType: 'games',
      serverId: '',
    ),
  ];
}
