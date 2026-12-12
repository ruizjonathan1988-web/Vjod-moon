import '../../data/models/aggregated_item.dart';
import '../../data/models/aggregated_library.dart';
import '../../data/models/home_row.dart';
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

/// The « Mes médias » row of the home screen with a « Jeux » tile for the
/// games stored on the device, under the same rule as
/// [withLocalGamesLibrary]: only when there are some and no tile of [row]
/// is already a games library. Other rows come back untouched.
///
/// [hasLocalGames] defaults to [LocalGamesStore.instance] having games.
HomeRow withLocalGamesTile(HomeRow row, {bool? hasLocalGames}) {
  if (row.rowType != HomeRowType.libraryTiles &&
      row.rowType != HomeRowType.libraryTilesSmall) {
    return row;
  }
  bool local;
  try {
    local = hasLocalGames ?? LocalGamesStore.instance.games.isNotEmpty;
  } catch (_) {
    local = false;
  }
  if (!local) return row;
  for (final item in row.items) {
    if (item.id == localGamesLibraryId) return row;
    if (isGameLibrary(
      item.id,
      item.rawData['CollectionType'] as String?,
      item.name,
    )) {
      return row;
    }
  }
  return row.copyWith(
    totalCount: row.totalCount + 1,
    items: [
      ...row.items,
      const AggregatedItem(
        id: localGamesLibraryId,
        serverId: '',
        rawData: {
          'Id': localGamesLibraryId,
          'Name': localGamesNavName,
          'CollectionType': 'games',
          'Type': 'CollectionFolder',
        },
      ),
    ],
  );
}
