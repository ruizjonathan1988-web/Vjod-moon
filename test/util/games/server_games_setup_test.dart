import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/games/server_games_setup.dart';
import 'package:server_core/server_core.dart';

import 'server_games_fakes.dart';

void main() {
  group('configuration de Moonbase', () {
    final folders = [
      fakeFolder('Films', 'f1', ['/films']),
      fakeFolder('Retro Games', 'g1', ['/games']),
      fakeFolder('Jeux', 'j1', ['/jeux']),
    ];

    test('liste vide : médiathèques reconnues à leur nom', () {
      expect(effectiveGameLibraryIds({}, folders), ['g1']);
      expect(isMarkedGameLibrary({}, folders, 'g1'), isTrue);
      // « Jeux » ne contient ni game, ni rom, ni emulat.
      expect(isMarkedGameLibrary({}, folders, 'j1'), isFalse);
    });

    test('cocher garde les autres réglages et les jeux reconnus', () {
      final config = {
        'GamesEnabled': false,
        'GameLibraryIds': <String>[],
        'PublicServerUrl': 'https://exemple',
        'SeerrEnabled': true,
      };
      final next = withGameLibrary(config, folders, 'j1', marked: true);
      expect(next['GameLibraryIds'], ['g1', 'j1']);
      expect(next['GamesEnabled'], isTrue);
      expect(next['PublicServerUrl'], 'https://exemple');
      expect(next['SeerrEnabled'], isTrue);
      // La configuration lue n'est pas modifiée.
      expect(config['GameLibraryIds'], isEmpty);
    });

    test('pas de doublon, même avec des tirets ou des majuscules', () {
      final config = {
        'GamesEnabled': true,
        'GameLibraryIds': ['AB-CD'],
      };
      final next = withGameLibrary(config, folders, 'abcd', marked: true);
      expect(next['GameLibraryIds'], ['abcd']);
    });

    test('décocher retire seulement cette médiathèque', () {
      final config = {
        'GamesEnabled': true,
        'GameLibraryIds': ['g1', 'j1'],
      };
      final next = withGameLibrary(config, folders, 'g1', marked: false);
      expect(next['GameLibraryIds'], ['j1']);
      expect(next['GamesEnabled'], isTrue);
    });
  });

  group('dossiers', () {
    test('sous-dossiers de consoles triés, sans fichiers ni cachés', () {
      final names = consoleFolderNames([
        {'Name': 'snes', 'Type': 'Directory'},
        {'Name': '.cache', 'Type': 'Directory'},
        {'Name': 'lisez-moi.txt', 'Type': 'File'},
        {'Name': 'GBA', 'Type': 'Directory'},
        {'Name': 'psx', 'Type': 'Directory'},
      ]);
      expect(names, ['GBA', 'psx', 'snes']);
    });

    test('un chemin se reconnaît avec ou sans barre finale', () {
      final folders = [
        fakeFolder('Jeux', 'j1', ['/home/jon/media/Jeux/']),
      ];
      expect(libraryForPath(folders, '/home/jon/media/Jeux')?.itemId, 'j1');
      expect(libraryForPath(folders, '/home/jon/media'), isNull);
    });
  });

  group('mise en place complète', () {
    late FakeLibraries libraries;
    late FakePlugins plugins;
    late FakeItems items;
    late ServerGamesSetup setup;

    void build(
      List<VirtualFolderInfo> folders, {
      Set<String> existing = const {'/media/Jeux'},
      Map<String, dynamic>? config,
    }) {
      libraries = FakeLibraries(folders);
      plugins = FakePlugins(config ?? {'GamesEnabled': false});
      items = FakeItems();
      setup = ServerGamesSetup(
        libraries: libraries,
        plugins: plugins,
        environment: FakeEnvironment(existing),
        items: items,
      );
    }

    test('crée la médiathèque mixte, la coche et analyse elle seule', () async {
      build([fakeFolder('Films', 'f1', ['/films'])]);
      final result = await setup.setUp(path: '/media/Jeux');
      expect(result.created, isTrue);
      expect(libraries.added, ['Jeux']);
      expect(libraries.addedType, isNull, reason: 'Contenu mixte');
      expect(plugins.saved.single['GameLibraryIds'], ['nouvel-id']);
      expect(plugins.saved.single['GamesEnabled'], isTrue);
      expect(items.refreshed, ['nouvel-id']);
    });

    test('dossier déjà dans une médiathèque : rien n\'est recréé', () async {
      build([
        fakeFolder('Mes jeux', 'm1', ['/media/Jeux']),
      ]);
      final result = await setup.setUp(path: '/media/Jeux/');
      expect(result.created, isFalse);
      expect(libraries.added, isEmpty);
      expect(libraries.addedPaths, isEmpty);
      expect(plugins.saved.single['GameLibraryIds'], ['m1']);
    });

    test('même nom qu\'une médiathèque : le dossier y est ajouté', () async {
      build([
        fakeFolder('Jeux', 'j1', ['/autre']),
      ]);
      final result = await setup.setUp(path: '/media/Jeux', name: 'jeux');
      expect(result.created, isFalse);
      expect(libraries.added, isEmpty);
      expect(libraries.addedPaths, ['Jeux:/media/Jeux']);
      expect(items.refreshed, ['j1']);
    });

    test('dossier absent : message clair, rien n\'est touché', () async {
      build(const [], existing: const {});
      await expectLater(
        setup.setUp(path: '/media/Jeux'),
        throwsA(
          isA<ServerGamesSetupException>().having(
            (e) => e.message,
            'message',
            contains('crée-le d\'abord'),
          ),
        ),
      );
      expect(libraries.added, isEmpty);
      expect(plugins.saved, isEmpty);
      expect(items.refreshed, isEmpty);
    });
  });
}
