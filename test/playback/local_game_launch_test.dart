import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/games/local_games.dart';
import 'package:moonfin/playback/local_game_launch.dart';
import 'package:moonfin/playback/local_game_saves.dart';
import 'package:moonfin/ui/navigation/destinations.dart';
import 'package:moonfin/util/game_cores.dart';
import 'package:path/path.dart' as p;

LocalGame _game(
  String path,
  String system, {
  List<String> bios = const [],
}) => LocalGame(
  id: LocalGame.idFor(path),
  path: path,
  title: p.basenameWithoutExtension(path),
  fileName: p.basename(path),
  system: system,
  sizeBytes: 1,
  modified: DateTime(2026),
  biosPaths: bios,
);

void main() {
  group('choix du core', () {
    const expected = {
      'nes': 'fceumm',
      'snes': 'snes9x',
      'gb': 'gambatte',
      'gba': 'mgba',
      'segaMD': 'genesis_plus_gx',
      'segaMS': 'genesis_plus_gx',
      'segaGG': 'genesis_plus_gx',
      'psx': 'pcsx_rearmed',
      'arcade': 'fbneo',
      'n64': 'mupen64plus_next',
      'psp': 'ppsspp',
      'nds': 'melonds',
      'pce': 'mednafen_pce_fast',
      'atari2600': 'stella',
      'atari7800': 'prosystem',
      'lynx': 'handy',
      'ws': 'mednafen_wswan',
      'ngp': 'mednafen_ngp',
      'vb': 'mednafen_vb',
      'dc': 'flycast',
      'gamecube': 'dolphin',
    };

    test('chaque console a son core sur Android et PC', () {
      for (final entry in expected.entries) {
        final choice = chooseLocalGameCore(
          entry.key,
          platform: LocalCorePlatform.downloads,
        );
        expect(choice.coreId, entry.value, reason: entry.key);
        expect(choice.error, isNull, reason: entry.key);
      }
    });

    test('la table couvre toutes les consoles du catalogue', () {
      final catalogSystems = {
        for (final core in gameCoreCatalog) ...core.emulatorJsSystemCores,
      };
      expect(expected.keys.toSet(), catalogSystems);
    });

    test('console inconnue : message en français, pas de core', () {
      final choice = chooseLocalGameCore(
        'dreamcast',
        platform: LocalCorePlatform.downloads,
      );
      expect(choice.coreId, isNull);
      expect(choice.error, contains("n'est pas encore prise en charge"));
    });

    test('Apple TV et iOS : seulement les cores embarqués', () {
      final snes = chooseLocalGameCore(
        'snes',
        platform: LocalCorePlatform.appleBundled,
      );
      expect(snes.coreId, 'snes9x');
      final n64 = chooseLocalGameCore(
        'n64',
        platform: LocalCorePlatform.appleBundled,
      );
      expect(n64.coreId, isNull);
      expect(n64.error, isNotNull);
    });

    test('macOS : les cores du paquet, pas FBNeo', () {
      expect(
        chooseLocalGameCore(
          'n64',
          platform: LocalCorePlatform.macOSBundled,
        ).coreId,
        'mupen64plus_next',
      );
      expect(
        chooseLocalGameCore(
          'arcade',
          platform: LocalCorePlatform.macOSBundled,
        ).coreId,
        isNull,
      );
    });

    test('appareil sans moteur natif : refus clair', () {
      final choice = chooseLocalGameCore(
        'nes',
        platform: LocalCorePlatform.unsupported,
      );
      expect(choice.coreId, isNull);
      expect(choice.error, isNotEmpty);
    });
  });

  group('BIOS', () {
    test('BIOS PlayStation manquant : message clair', () {
      final message = localMissingBiosMessage(
        'psx',
        '/jeux/PlayStation/Crash.cue',
        const ['readme.txt'],
      );
      expect(
        message,
        startsWith('Il manque le BIOS de la PlayStation : pose le fichier scph'),
      );
      expect(message, contains('à la racine du dossier PlayStation'));
      expect(message, isNot(contains('http')));
    });

    test('BIOS PlayStation présent : aucun message', () {
      for (final name in [
        'scph5501.bin',
        'SCPH1001.BIN',
        'PSXONPSP660.bin',
      ]) {
        expect(
          localMissingBiosMessage('psx', '/jeux/PSX/Crash.cue', [name]),
          isNull,
          reason: name,
        );
      }
    });

    test('Lynx sans lynxboot.img : message ; avec : rien', () {
      expect(
        localMissingBiosMessage('lynx', '/jeux/Lynx/a.lnx', const []),
        contains('lynxboot.img'),
      );
      expect(
        localMissingBiosMessage('lynx', '/jeux/Lynx/a.lnx', ['lynxboot.img']),
        isNull,
      );
    });

    test('PC Engine : BIOS exigé seulement pour les CD', () {
      expect(
        localMissingBiosMessage('pce', '/jeux/PCE/bonk.pce', const []),
        isNull,
      );
      expect(
        localMissingBiosMessage('pce', '/jeux/PCE/ys.cue', const []),
        contains('syscard3.pce'),
      );
    });

    test('consoles sans BIOS obligatoire : aucun message', () {
      for (final system in ['nes', 'snes', 'gba', 'n64', 'psp', 'arcade']) {
        expect(
          localMissingBiosMessage(system, '/jeux/x/jeu.bin', const []),
          isNull,
          reason: system,
        );
      }
    });

    test('noms attendus par les cores', () {
      expect(localBiosTargetName('psx', 'SCPH5501.BIN'), 'scph5501.bin');
      expect(localBiosTargetName('psx', 'psxonpsp660.bin'), 'PSXONPSP660.bin');
      expect(localBiosTargetName('lynx', 'LynxBoot.img'), 'lynxboot.img');
      expect(localBiosTargetName('arcade', 'neogeo.zip'), 'fbneo/neogeo.zip');
      expect(localBiosTargetName('gba', 'Mon BIOS.rom'), 'Mon BIOS.rom');
    });

    test('plan de copie : un fichier par nom attendu', () {
      final game = _game(
        '/jeux/PlayStation/Crash.cue',
        'psx',
        bios: const [
          '/jeux/PlayStation/SCPH5501.BIN',
          '/jeux/PlayStation/scph5501.bin',
          '/jeux/PlayStation/scph1001.bin',
        ],
      );
      final plan = localBiosCopyPlan(game);
      expect(plan.map((c) => c.target), ['scph5501.bin', 'scph1001.bin']);
      expect(plan.first.source, '/jeux/PlayStation/SCPH5501.BIN');
    });
  });

  group('sauvegardes', () {
    const saves = '/data/games/saves';
    final game = _game('/jeux/SNES/Mario.sfc', 'snes');
    final other = _game('/jeux/SNES/Zelda.sfc', 'snes');

    test('identifiant stable, sans « : », distinct par jeu', () {
      expect(localGameSaveId(game), localGameSaveId(game));
      expect(localGameSaveId(game), startsWith('local-'));
      expect(localGameSaveId(game), isNot(contains(':')));
      expect(localGameSaveId(game), isNot(localGameSaveId(other)));
      expect(localGameSaveIdFor(game.id), localGameSaveId(game));
    });

    test('clé d’état fixe et propre au jeu local', () {
      expect(localGameStateKey(game), 'lr-snes-${localGameSaveId(game)}');
      expect(localGameStateKey(game), isNot(localGameStateKey(other)));
    });

    test('chemins rangés dans le sous-dossier local, stables', () {
      final dir = localGameSaveDirPath(saves);
      expect(dir, p.join(saves, 'local'));
      final state = localGameSaveFilePath(saves, localGameStateKey(game));
      expect(state, localGameSaveFilePath(saves, localGameStateKey(game)));
      expect(p.isWithin(dir, state), isTrue);
      expect(p.basename(p.dirname(state)), 'state');
      final settings = localGameSaveFilePath(
        saves,
        'moonfin-native-snes9x-${localGameSaveId(game)}',
        kind: 'settings',
      );
      expect(p.basename(p.dirname(settings)), 'settings');
      // The server path keeps battery saves at the root of the save folder.
      final serverSram = p.join(saves, 'game1.srm');
      expect(p.isWithin(dir, serverSram), isFalse);
    });

    test('clés avec caractères interdits : nom sûr et sans collision', () {
      final a = localGameSaveFilePath(saves, 'a:b');
      final b = localGameSaveFilePath(saves, 'a/b');
      expect(p.basename(a), isNot(contains(':')));
      expect(p.isWithin(localGameSaveDirPath(saves), a), isTrue);
      expect(p.isWithin(localGameSaveDirPath(saves), b), isTrue);
      expect(a, isNot(b));
      expect(
        p.isWithin(
          localGameSaveDirPath(saves),
          localGameSaveFilePath(saves, '..'),
        ),
        isTrue,
      );
    });

    test('les sauvegardes restent sur l’appareil', () async {
      final tmp = await Directory.systemTemp.createTemp('vjod_local_saves');
      addTearDown(() => tmp.delete(recursive: true));
      final api = LocalDeviceGamesApi(tmp.path);
      final key = localGameStateKey(game);
      expect(await api.getSave(key), isNull);
      await api.putSave(key, [1, 2, 3]);
      await api.putSave('cfg', [9], kind: 'settings');
      expect(await api.getSave(key), [1, 2, 3]);
      expect(await api.getSave('cfg'), isNull);
      expect(await api.getSave('cfg', kind: 'settings'), [9]);
      expect(
        File(localGameSaveFilePath(tmp.path, key)).existsSync(),
        isTrue,
      );
      expect(api.downloadBios('l', 'b', '/x'), throwsUnsupportedError);
    });
  });

  group('route', () {
    test('adresse du lecteur local', () {
      expect(
        Destinations.localGamePlayerOf('local:abc'),
        '/local-game-player/local%3Aabc',
      );
      expect(
        Destinations.localGamePlayerOf('local:abc', startFresh: true),
        '/local-game-player/local%3Aabc?fresh=1',
      );
      expect(Destinations.isPlayerRoute('/local-game-player/x'), isTrue);
      expect(Destinations.routeReadsBackKey('/local-game-player/x'), isTrue);
    });
  });
}
