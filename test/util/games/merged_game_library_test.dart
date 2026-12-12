import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/models/aggregated_library.dart';
import 'package:moonfin/data/models/home_row.dart';
import 'package:moonfin/data/services/games/local_games.dart';
import 'package:moonfin/ui/widgets/games/game_origin_badge.dart';
import 'package:moonfin/ui/widgets/game/game_poster_card.dart';
import 'package:moonfin/util/game_library.dart';
import 'package:moonfin/util/games/local_games_nav.dart';
import 'package:moonfin/util/games/merged_game_library.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:server_core/server_core.dart';

GameSummary _server(String id, String title, String system, {String? file}) =>
    GameSummary(
      id: id,
      title: title,
      system: system,
      core: system,
      fileName: file ?? '$title.rom',
    );

LocalGame _local(String name, String system, {String? title}) => LocalGame(
  id: LocalGame.idFor('/roms/$system/$name'),
  path: '/roms/$system/$name',
  title: title ?? name.replaceAll(RegExp(r'\.[a-z0-9]+$'), ''),
  fileName: name,
  system: system,
  sizeBytes: 1024,
  modified: DateTime(2026),
);

GameSystem _system(String id, String name, int count) =>
    GameSystem(id: id, name: name, core: id, gameCount: count);

void main() {
  group('normalisation des titres', () {
    test('sans casse, accents, ponctuation ni étiquettes () []', () {
      expect(
        normalizeGameTitle('Super Mario Bros. 3 (USA) [!]'),
        normalizeGameTitle('super mario bros 3'),
      );
      expect(normalizeGameTitle('Pokémon - Version Rouge (France)'),
          'pokemonversionrouge');
      expect(normalizeGameTitle('Legend of Zelda, The'),
          normalizeGameTitle('The Legend of Zelda'));
      expect(normalizeGameTitle('Sonic & Knuckles'),
          normalizeGameTitle('Sonic and Knuckles'));
    });

    test('deux jeux différents restent différents', () {
      expect(
        normalizeGameTitle('Super Mario Bros. 2'),
        isNot(normalizeGameTitle('Super Mario Bros. 3')),
      );
    });
  });

  group('fusion des jeux d\'un système', () {
    test('jeux du serveur et de l\'appareil côte à côte', () {
      final merged = mergeGames(
        serverGames: [_server('s1', 'Chrono Trigger', 'snes')],
        localGames: [_local('Super Metroid (USA).sfc', 'snes')],
        system: 'snes',
      );
      expect(merged, hasLength(2));
      expect(merged[0].origin, GameOrigin.server);
      expect(merged[0].id, 's1');
      expect(merged[1].origin, GameOrigin.device);
      expect(merged[1].id, startsWith('local:'));
      expect(merged[1].hasServerVersion, isFalse);
    });

    test('seuls les jeux de l\'appareil du même système sont gardés', () {
      final merged = mergeGames(
        serverGames: const [],
        localGames: [
          _local('Sonic.md', 'segaMD'),
          _local('Tetris.gb', 'gb'),
        ],
        system: 'SEGAMD',
      );
      expect(merged.map((e) => e.title), ['Sonic']);
    });

    test('doublon → une seule entrée « Appareil » avec la version serveur', () {
      final merged = mergeGames(
        serverGames: [
          _server(
            's1',
            'Super Mario World',
            'snes',
            file: 'Super Mario World (USA).sfc',
          ),
        ],
        localGames: [_local('super mario world (Europe).sfc', 'snes')],
        system: 'snes',
      );
      expect(merged, hasLength(1));
      final entry = merged.single;
      expect(entry.origin, GameOrigin.device);
      expect(entry.isDuplicate, isTrue);
      expect(entry.hasServerVersion, isTrue);
      expect(entry.server!.id, 's1');
      expect(entry.id, entry.local!.id);
      // The grid keeps the device id so the device copy starts.
      expect(entry.toSummary().id, startsWith('local:'));
      // « Serveur » shows the server badge on it.
      expect(entry.badgeOrigin(GameOriginFilter.server), GameOrigin.server);
      expect(entry.badgeOrigin(GameOriginFilter.all), GameOrigin.device);
    });

    test('pas de doublon d\'un système à l\'autre', () {
      final merged = mergeGames(
        serverGames: [_server('s1', 'Tetris', 'gb')],
        localGames: [_local('Tetris.nes', 'nes')],
      );
      expect(merged, hasLength(2));
      expect(merged.every((e) => !e.isDuplicate), isTrue);
    });
  });

  group('filtre Tous · Serveur · Appareil', () {
    final merged = mergeGames(
      serverGames: [
        _server('s1', 'Chrono Trigger', 'snes'),
        _server('s2', 'Super Mario World', 'snes'),
      ],
      localGames: [
        _local('Super Mario World.sfc', 'snes'),
        _local('Super Metroid.sfc', 'snes'),
      ],
      system: 'snes',
    );

    test('Tous garde tout', () {
      expect(filterGamesByOrigin(merged, GameOriginFilter.all), hasLength(3));
    });

    test('Serveur garde les jeux que le serveur a, doublon compris', () {
      final titles = filterGamesByOrigin(
        merged,
        GameOriginFilter.server,
      ).map((e) => e.title);
      expect(titles, ['Chrono Trigger', 'Super Mario World']);
    });

    test('Appareil garde les jeux présents sur l\'appareil', () {
      final titles = filterGamesByOrigin(
        merged,
        GameOriginFilter.device,
      ).map((e) => e.title);
      expect(titles, ['Super Mario World', 'Super Metroid']);
    });

    test('valeur mémorisée inconnue → Tous', () {
      expect(GameOriginFilter.fromStorage('device'), GameOriginFilter.device);
      expect(GameOriginFilter.fromStorage(null), GameOriginFilter.all);
      expect(GameOriginFilter.fromStorage('??'), GameOriginFilter.all);
    });
  });

  group('liste des systèmes', () {
    test('un système qui n\'a que des jeux locaux apparaît avec son nombre', () {
      final systems = mergeGameSystems(
        serverSystems: [_system('snes', 'Super Nintendo', 10)],
        localGames: [
          _local('a.gba', 'gba'),
          _local('b.gba', 'gba'),
          _local('c.sfc', 'snes'),
        ],
        labelFor: (key) => key == 'gba' ? 'Game Boy Advance' : key,
      );
      expect(systems.map((s) => s.id), ['snes', 'gba']);
      final gba = systems[1];
      expect(gba.name, 'Game Boy Advance');
      expect(gba.server, isNull);
      expect(gba.localCount, 2);
      expect(gba.toGameSystem(GameOriginFilter.all).gameCount, 2);
      expect(systems[0].localCount, 1);
      expect(systems[0].countFor(GameOriginFilter.server), 10);
      expect(systems[0].countFor(GameOriginFilter.device), 1);
    });

    test('le filtre Serveur retire les systèmes de l\'appareil seul', () {
      final systems = mergeGameSystems(
        serverSystems: [_system('snes', 'Super Nintendo', 10)],
        localGames: [_local('a.gba', 'gba')],
      );
      expect(
        filterSystemsByOrigin(systems, GameOriginFilter.server).map((s) => s.id),
        ['snes'],
      );
      expect(
        filterSystemsByOrigin(systems, GameOriginFilter.device).map((s) => s.id),
        ['gba'],
      );
    });
  });

  group('compteurs sous Tous', () {
    test('un jeu présent des deux côtés ne compte qu\'une fois', () {
      final systems = mergeGameSystems(
        serverSystems: [_system('snes', 'Super Nintendo', 3)],
        localGames: [
          _local('Zelda (France).sfc', 'snes', title: 'Zelda (France)'),
          _local('Mario.sfc', 'snes'),
        ],
      );
      final snes = systems.single;
      expect(snes.needsDuplicateCheck, isTrue);
      expect(snes.countFor(GameOriginFilter.all), 5);
      final duplicates = countDuplicateGames(
        serverGames: [
          _server('1', 'Zelda', 'snes'),
          _server('2', 'Metroid', 'snes'),
          _server('3', 'F-Zero', 'snes'),
        ],
        localGames: [
          _local('Zelda (France).sfc', 'snes', title: 'Zelda (France)'),
          _local('Mario.sfc', 'snes'),
          _local('Zelda.gba', 'gba'),
        ],
        system: 'snes',
      );
      expect(duplicates, 1);
      final fixed = snes.withDuplicates(duplicates);
      expect(fixed.countFor(GameOriginFilter.all), 4);
      expect(fixed.toGameSystem(GameOriginFilter.all).gameCount, 4);
      expect(fixed.countFor(GameOriginFilter.server), 3);
      expect(fixed.countFor(GameOriginFilter.device), 2);
    });

    test('le total ne descend jamais sous le plus grand côté', () {
      expect(
        mergedGameCount(serverCount: 3, localCount: 2, duplicateCount: 9),
        3,
      );
      expect(
        mergedGameCount(serverCount: 3, localCount: 2, duplicateCount: -4),
        5,
      );
    });

    test('pas de vérification sans jeux des deux côtés', () {
      final systems = mergeGameSystems(
        serverSystems: [_system('snes', 'Super Nintendo', 3)],
        localGames: [_local('a.gba', 'gba')],
      );
      expect(systems.any((s) => s.needsDuplicateCheck), isFalse);
    });
  });

  group('entrée Jeux sans bibliothèque serveur', () {
    const movies = AggregatedLibrary(
      id: 'movies',
      name: 'Films',
      collectionType: 'movies',
      serverId: 's',
    );

    test('ajoutée quand l\'appareil a des jeux et le serveur aucune', () {
      final libs = withLocalGamesLibrary([movies], hasLocalGames: true);
      expect(libs.map((l) => l.id), ['movies', localGamesLibraryId]);
      expect(isGameLibrary(localGamesLibraryId, 'games', 'Jeux'), isTrue);
    });

    test('absente sans jeux sur l\'appareil', () {
      expect(
        withLocalGamesLibrary([movies], hasLocalGames: false),
        [movies],
      );
    });

    test('absente quand le serveur a déjà une bibliothèque de jeux', () {
      const games = AggregatedLibrary(
        id: 'retro',
        name: 'Games',
        collectionType: 'mixed',
        serverId: 's',
      );
      expect(
        withLocalGamesLibrary([movies, games], hasLocalGames: true)
            .map((l) => l.id),
        ['movies', 'retro'],
      );
    });
  });

  group('tuile Jeux dans Mes médias', () {
    AggregatedItem tile(String id, String name, String type) => AggregatedItem(
      id: id,
      serverId: 's',
      rawData: {'Id': id, 'Name': name, 'CollectionType': type},
    );
    HomeRow row(List<AggregatedItem> items, {HomeRowType? type}) => HomeRow(
      id: 'libraryTiles',
      title: 'Mes médias',
      items: items,
      rowType: type ?? HomeRowType.libraryTiles,
      totalCount: items.length,
    );

    test('ajoutée en dernier quand l\'appareil a des jeux', () {
      final result = withLocalGamesTile(
        row([tile('movies', 'Films', 'movies')]),
        hasLocalGames: true,
      );
      expect(result.items.map((i) => i.id), ['movies', localGamesLibraryId]);
      expect(result.items.last.name, 'Jeux');
      expect(result.totalCount, 2);
      expect(
        isGameLibrary(
          result.items.last.id,
          result.items.last.rawData['CollectionType'] as String?,
          result.items.last.name,
        ),
        isTrue,
      );
    });

    test('aussi dans la version en boutons', () {
      final result = withLocalGamesTile(
        row([tile('movies', 'Films', 'movies')], type: HomeRowType.libraryTilesSmall),
        hasLocalGames: true,
      );
      expect(result.items.last.id, localGamesLibraryId);
    });

    test('absente sans jeux, ou si le serveur a déjà une tuile de jeux', () {
      final plain = row([tile('movies', 'Films', 'movies')]);
      expect(withLocalGamesTile(plain, hasLocalGames: false).items.length, 1);
      final withGames = row([
        tile('movies', 'Films', 'movies'),
        tile('retro', 'Games', 'mixed'),
      ]);
      expect(
        withLocalGamesTile(withGames, hasLocalGames: true).items.map((i) => i.id),
        ['movies', 'retro'],
      );
    });

    test('jamais deux fois, et les autres rangées ne bougent pas', () {
      final once = withLocalGamesTile(
        row([tile('movies', 'Films', 'movies')]),
        hasLocalGames: true,
      );
      expect(withLocalGamesTile(once, hasLocalGames: true).items.length, 2);
      final other = row([tile('a', 'A', 'movies')], type: HomeRowType.resume);
      expect(withLocalGamesTile(other, hasLocalGames: true).items.length, 1);
    });
  });

  group('badge d\'origine', () {
    setUp(() => ThemeRegistry.setActiveById(ThemeRegistry.moonfinId));

    testWidgets('« Serveur » et « Appareil » lisibles sur la jaquette', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                GamePosterCard(
                  title: 'Chrono Trigger',
                  fileName: 'Chrono Trigger.sfc',
                  seed: 's1',
                  loadArtwork: false,
                  onTap: () {},
                  badge: const GameOriginBadge(origin: GameOrigin.server),
                ),
                const GameOriginBadge(origin: GameOrigin.device, large: true),
              ],
            ),
          ),
        ),
      );
      expect(find.text('Serveur'), findsOneWidget);
      expect(find.text('Appareil'), findsOneWidget);
      final big = tester.widget<Text>(find.text('Appareil'));
      expect(big.style!.fontSize, greaterThanOrEqualTo(13));
    });
  });
}
