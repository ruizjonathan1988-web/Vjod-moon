import 'package:get_it/get_it.dart';

import '../../data/models/aggregated_item.dart';
import '../../data/models/aggregated_library.dart';
import '../../data/models/home_row.dart';
import '../../data/services/games/local_games.dart';
import '../game_library.dart';
import 'game_pc_service.dart';
import '../../preference/game_requests_preferences.dart';
import 'romm_service.dart';
import 'merged_game_library.dart';

/// Des jeux à montrer sans bibliothèque de jeux sur le serveur : ceux de
/// l'appareil, le PC de jeu d'un ami (réglé dans « PC de jeu ») ou RomM.
///
/// [hasLocalGames] vaut par défaut « [LocalGamesStore.instance] a des jeux »,
/// [hasGamePc] « [GamePcStore.configured] ».
bool _hasGames(bool? hasLocalGames, bool? hasGamePc) {
  bool local;
  try {
    local = hasLocalGames ?? LocalGamesStore.instance.games.isNotEmpty;
  } catch (_) {
    local = false;
  }
  return local ||
      (hasGamePc ??
          (GamePcStore.configured ||
              RommStore.configured ||
              _gameRequestsConfigured()));
}

/// VJOD : SeerrNG branché suffit à montrer « Jeux », pour y trouver
/// « Demander un jeu » et le bouton RomM même sans aucun jeu encore.
bool _gameRequestsConfigured() {
  try {
    final getIt = GetIt.instance;
    return getIt.isRegistered<GameRequestsPreferences>() &&
        getIt<GameRequestsPreferences>().isConfigured;
  } catch (_) {
    return false;
  }
}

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
  bool? hasGamePc,
}) {
  if (!_hasGames(hasLocalGames, hasGamePc)) return libraries;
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
HomeRow withLocalGamesTile(
  HomeRow row, {
  bool? hasLocalGames,
  bool? hasGamePc,
}) {
  if (row.rowType != HomeRowType.libraryTiles &&
      row.rowType != HomeRowType.libraryTilesSmall) {
    return row;
  }
  if (!_hasGames(hasLocalGames, hasGamePc)) return row;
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
