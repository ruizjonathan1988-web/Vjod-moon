import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/models/aggregated_library.dart';
import 'package:moonfin/data/models/home_row.dart';
import 'package:moonfin/util/games/game_pc.dart';
import 'package:moonfin/util/games/game_pc_service.dart';
import 'package:moonfin/util/games/local_games_nav.dart';
import 'package:moonfin/util/games/merged_game_library.dart';

/// Le PC de jeu dans la section « Jeux vidéo ».
void main() {
  const movies = AggregatedLibrary(
    id: 'movies',
    name: 'Films',
    collectionType: 'movies',
    serverId: 's',
  );
  HomeRow row(List<AggregatedItem> items) => HomeRow(
        id: 'libraryTiles',
        title: 'Mes médias',
        items: items,
        rowType: HomeRowType.libraryTiles,
        totalCount: items.length,
      );
  const filmsTile = AggregatedItem(
    id: 'movies',
    serverId: 's',
    rawData: {'Id': 'movies', 'Name': 'Films', 'CollectionType': 'movies'},
  );

  group('tuile « Jeux » avec le PC de jeu', () {
    test('le PC réglé suffit, sans jeux sur l\'appareil', () {
      final libs = withLocalGamesLibrary(
        [movies],
        hasLocalGames: false,
        hasGamePc: true,
      );
      expect(libs.map((l) => l.id), ['movies', localGamesLibraryId]);
      final tiles = withLocalGamesTile(
        row([filmsTile]),
        hasLocalGames: false,
        hasGamePc: true,
      );
      expect(tiles.items.map((i) => i.id), ['movies', localGamesLibraryId]);
      expect(tiles.items.last.name, 'Jeux');
    });

    test('ni PC ni jeux : pas de tuile', () {
      expect(
        withLocalGamesLibrary([movies], hasLocalGames: false, hasGamePc: false),
        [movies],
      );
      expect(
        withLocalGamesTile(row([filmsTile]),
                hasLocalGames: false, hasGamePc: false)
            .items
            .length,
        1,
      );
    });

    test('jamais deux tuiles « Jeux »', () {
      final once = withLocalGamesTile(
        row([filmsTile]),
        hasLocalGames: true,
        hasGamePc: true,
      );
      expect(
        withLocalGamesTile(once, hasLocalGames: true, hasGamePc: true)
            .items
            .length,
        2,
      );
    });

    test('par défaut, rien tant que le PC n\'est pas lu', () {
      expect(GamePcStore.configured, isFalse);
      expect(
        withLocalGamesLibrary([movies], hasLocalGames: false),
        [movies],
      );
    });
  });

  group('ligne de la carte « PC de jeu »', () {
    test('voyant inconnu puis connu, avec le nombre de jeux', () {
      expect(gamePcCardSubtitle(null, 0), 'Vérification…');
      expect(gamePcCardSubtitle(GamePcState.free, 1), 'Libre · 1 jeu');
      expect(gamePcCardSubtitle(GamePcState.busy, 12), 'Occupé · 12 jeux');
      expect(gamePcCardSubtitle(GamePcState.offline, 0),
          'Éteint ou injoignable');
    });
  });
}
