import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/games/local_games.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('vjod_local_games_');
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  File write(String relative, [String content = 'x']) {
    final file = File(p.join(tmp.path, relative));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content);
    return file;
  }

  String abs(String relative) => p.normalize(p.join(tmp.path, relative));

  group('détection du système', () {
    test('par le nom du dossier, alias tolérants', () {
      expect(localGameSystemFor('Super Nintendo/Zelda.sfc'), 'snes');
      expect(localGameSystemFor('super-famicom/Zelda.smc'), 'snes');
      expect(localGameSystemFor('SNES/Zelda.zip'), 'snes');
      expect(localGameSystemFor('Game Boy Color/Pokemon.gbc'), 'gb');
      expect(localGameSystemFor('Mega Drive/Sonic.bin'), 'segaMD');
      expect(localGameSystemFor('PlayStation/Crash.iso'), 'psx');
      expect(localGameSystemFor('PSP/Daxter.iso'), 'psp');
      expect(localGameSystemFor('PSP/Daxter.pbp'), 'psp');
      expect(localGameSystemFor('Arcade/sf2.zip'), 'arcade');
      expect(localGameSystemFor('MAME/sf2.zip'), 'arcade');
      expect(localGameSystemFor('Atari 2600/Pitfall.bin'), 'atari2600');
      expect(localGameSystemFor('Super Nintendo (SNES)/Zelda.sfc'), 'snes');
      expect(localGameSystemFor('Roms/N64/Mario.z64'), 'n64');
      expect(localGameSystemFor('N64\\Mario.z64'), 'n64');
    });

    test('noms de dossiers des autres frontends (ES-DE, RomM, RetroArch)', () {
      const slugs = {
        'nes': 'nes', 'famicom': 'nes', 'snes': 'snes', 'sfc': 'snes',
        'superfamicom': 'snes', 'gb': 'gb', 'gbc': 'gb', 'gba': 'gba',
        'n64': 'n64', 'nds': 'nds', 'psx': 'psx', 'ps1': 'psx',
        'playstation': 'psx', 'psp': 'psp', 'megadrive': 'segaMD',
        'genesis': 'segaMD', 'md': 'segaMD', 'mastersystem': 'segaMS',
        'sms': 'segaMS', 'gamegear': 'segaGG', 'gg': 'segaGG',
        'pcengine': 'pce', 'tg16': 'pce', 'turbografx16': 'pce',
        'atari2600': 'atari2600', 'atari7800': 'atari7800',
        'atarilynx': 'lynx', 'lynx': 'lynx', 'wonderswan': 'ws',
        'wonderswancolor': 'ws', 'ws': 'ws', 'wsc': 'ws', 'ngp': 'ngp',
        'ngpc': 'ngp', 'virtualboy': 'vb', 'vb': 'vb', 'arcade': 'arcade',
        'fbneo': 'arcade', 'mame': 'arcade',
      };
      for (final entry in slugs.entries) {
        expect(localGameSystemForFolder(entry.key), entry.value,
            reason: entry.key);
        expect(localGameSystemForFolder(entry.key.toUpperCase()), entry.value,
            reason: entry.key.toUpperCase());
      }
      expect(localGameSystemForFolder('Sega - Mega Drive - Genesis'), 'segaMD');
      expect(localGameSystemForFolder('Sony - PlayStation'), 'psx');
      expect(localGameSystemForFolder('FBNeo - Arcade Games'), 'arcade');
      expect(localGameSystemForFolder('Photos'), isNull);
    });

    test('par l\'extension seule', () {
      expect(localGameSystemFor('Mario.nes'), 'nes');
      expect(localGameSystemFor('Zelda.sfc'), 'snes');
      expect(localGameSystemFor('Tetris.gbc'), 'gb');
      expect(localGameSystemFor('Metroid.gba'), 'gba');
      expect(localGameSystemFor('Sonic.gen'), 'segaMD');
      expect(localGameSystemFor('Alex.sms'), 'segaMS');
      expect(localGameSystemFor('Shinobi.gg'), 'segaGG');
      expect(localGameSystemFor('Mario.v64'), 'n64');
      expect(localGameSystemFor('Mario.nds'), 'nds');
      expect(localGameSystemFor('Daxter.cso'), 'psp');
      expect(localGameSystemFor('Crash.chd'), 'psx');
      expect(localGameSystemFor('Crash.cue'), 'psx');
      expect(localGameSystemFor('Bonk.pce'), 'pce');
      expect(localGameSystemFor('Pitfall.a26'), 'atari2600');
      expect(localGameSystemFor('Galaga.a78'), 'atari7800');
      expect(localGameSystemFor('Chip.lnx'), 'lynx');
      expect(localGameSystemFor('Klonoa.wsc'), 'ws');
      expect(localGameSystemFor('Sonic.ngc'), 'ngp');
      expect(localGameSystemFor('Wario.vb'), 'vb');
    });

    test('ambigus, inconnus, cachés et BIOS : null', () {
      expect(localGameSystemFor('Sonic.bin'), isNull);
      expect(localGameSystemFor('Jeu.iso'), isNull);
      expect(localGameSystemFor('sf2.zip'), isNull);
      expect(localGameSystemFor('readme.txt'), isNull);
      expect(localGameSystemFor('SNES/readme.txt'), isNull);
      expect(localGameSystemFor('PlayStation/scph1001.bin'), isNull);
      expect(localGameSystemFor('.cache.nes'), isNull);
      expect(localGameSystemFor('Jeu'), isNull);
    });
  });

  test('titres nettoyés', () {
    expect(localGameTitleFor('Super Mario World (USA) [!].sfc'),
        'Super Mario World');
    expect(localGameTitleFor('Metroid_Fusion_(Europe).gba'), 'Metroid Fusion');
    expect(localGameTitleFor('Final Fantasy VII.m3u'), 'Final Fantasy VII');
    expect(localGameTitleFor('(Proto).nes'), '(Proto)');
  });

  group('scan d\'un dossier', () {
    // Ils étaient recopiés dans la mémoire de l'appareil au premier jeu lancé.
    test('un jeu dans un format non lu n\'est pas pris pour un BIOS', () async {
      write('PSP/Daxter.cso');
      write('PSP/ppge_atlas.zim', 'bios');
      write('PSP/Patapon.chd');
      write('PSP/Lumines.7z');
      write('PSP/Tekken.dat').openSync(mode: FileMode.append)
        ..truncateSync(33 * 1024 * 1024)
        ..closeSync();

      final scan = await scanLocalGames(tmp);
      expect(scan.games.single.biosPaths, [abs('PSP/ppge_atlas.zim')]);
      expect(scan.skipped, 3);
      // Patapon.chd et Lumines.7z se disent ; Tekken.dat n'est pas un jeu.
      expect(scan.unsupported, 2);
      expect(scan.archives, 1);
    });

    test('jeux, BIOS, .cue, .m3u, fichiers inconnus et cachés', () async {
      write('SNES/Super Mario World (USA) [!].sfc', 'snes rom');
      write('SNES/readme.txt');
      write('gba/Metroid_Fusion_(Europe).gba');
      write('Tetris.gb');
      write('._Tetris.gb');
      write('.cache/Hidden.nes');
      write('inconnu.xyz');
      write('Jeu.iso');
      write('PlayStation/scph5501.bin', 'bios');

      // A .cue with two tracks.
      write('PlayStation/Crash/Crash Bandicoot (Europe).cue',
          'FILE "Crash Bandicoot (Europe) (Track 1).bin" BINARY\n'
          '  TRACK 01 MODE2/2352\n'
          'FILE "Crash Bandicoot (Europe) (Track 2).bin" BINARY\n'
          '  TRACK 02 AUDIO\n');
      write('PlayStation/Crash/Crash Bandicoot (Europe) (Track 1).bin',
          '0123456789');
      write('PlayStation/Crash/Crash Bandicoot (Europe) (Track 2).bin', '01234');

      // A multi-disc game with a .m3u.
      write('PlayStation/FF7/Final Fantasy VII.m3u',
          '#EXTM3U\nFinal Fantasy VII (Disc 1).cue\nFinal Fantasy VII (Disc 2).cue\n');
      for (final disc in [1, 2]) {
        write('PlayStation/FF7/Final Fantasy VII (Disc $disc).cue',
            'FILE "Final Fantasy VII (Disc $disc).bin" BINARY\n');
        write('PlayStation/FF7/Final Fantasy VII (Disc $disc).bin');
      }

      final scan = await scanLocalGames(tmp);
      final byTitle = {for (final g in scan.games) g.title: g};

      expect(byTitle.keys, unorderedEquals([
        'Super Mario World',
        'Metroid Fusion',
        'Tetris',
        'Crash Bandicoot',
        'Final Fantasy VII',
      ]));
      // readme.txt, inconnu.xyz, Jeu.iso. Hidden files are not counted.
      expect(scan.skipped, 3);
      // Jeu.iso se lit : il lui manque seulement le dossier de sa console.
      expect(scan.unsupported, 0);

      final mario = byTitle['Super Mario World']!;
      expect(mario.system, 'snes');
      expect(mario.path, abs('SNES/Super Mario World (USA) [!].sfc'));
      expect(mario.fileName, 'Super Mario World (USA) [!].sfc');
      expect(mario.sizeBytes, 8);
      expect(mario.biosPaths, isEmpty);

      expect(byTitle['Metroid Fusion']!.system, 'gba');
      expect(byTitle['Tetris']!.system, 'gb');
      expect(byTitle['Tetris']!.biosPaths, isEmpty);

      final crash = byTitle['Crash Bandicoot']!;
      expect(crash.system, 'psx');
      expect(crash.fileName, 'Crash Bandicoot (Europe).cue');
      expect(crash.biosPaths, [abs('PlayStation/scph5501.bin')]);
      final cueSize =
          File(abs('PlayStation/Crash/Crash Bandicoot (Europe).cue'))
              .lengthSync();
      expect(crash.sizeBytes, cueSize + 15);

      final ff7 = byTitle['Final Fantasy VII']!;
      expect(ff7.system, 'psx');
      expect(ff7.fileName, 'Final Fantasy VII.m3u');
      expect(ff7.biosPaths, [abs('PlayStation/scph5501.bin')]);
    });

    test('dossier absent : liste vide', () async {
      final scan = await scanLocalGames(Directory(p.join(tmp.path, 'absent')));
      expect(scan.games, isEmpty);
      expect(scan.skipped, 0);
    });

    test('gamelist.xml : nom, image locale et description', () async {
      write('snes/Zelda (USA).sfc');
      write('snes/Mario (USA).sfc');
      write('snes/media/zelda.png', 'png');
      write('snes/gamelist.xml', '''
<?xml version="1.0"?>
<gameList>
  <game>
    <path>./Zelda (USA).sfc</path>
    <name>The Legend of Zelda: A Link to the Past</name>
    <image>./media/zelda.png</image>
    <desc>Link &amp; Zelda contre Ganon.</desc>
  </game>
  <game>
    <path>./Mario (USA).sfc</path>
    <name>Super Mario World</name>
    <image>./media/absente.png</image>
  </game>
</gameList>
''');

      final scan = await scanLocalGames(tmp);
      final byFile = {for (final g in scan.games) g.fileName: g};

      final zelda = byFile['Zelda (USA).sfc']!;
      expect(zelda.title, 'The Legend of Zelda: A Link to the Past');
      expect(zelda.imagePath, abs('snes/media/zelda.png'));
      expect(zelda.description, 'Link & Zelda contre Ganon.');

      final mario = byFile['Mario (USA).sfc']!;
      expect(mario.title, 'Super Mario World');
      expect(mario.imagePath, isNull, reason: 'image absente du disque');
      expect(mario.description, isNull);

      // gamelist.xml is metadata, not an unknown file; media/zelda.png is.
      expect(scan.skipped, 1);
    });

    test('identifiant stable : local: + sha1 du chemin absolu', () async {
      write('NES/Mario.nes');
      write('NES/Zelda.nes');
      final first = await scanLocalGames(tmp);
      final second = await scanLocalGames(tmp);
      final mario = first.games.firstWhere((g) => g.fileName == 'Mario.nes');
      expect(mario.id,
          'local:${sha1.convert(utf8.encode(abs('NES/Mario.nes')))}');
      expect(mario.id, LocalGame.idFor(abs('NES/Mario.nes')));
      expect(first.games.map((g) => g.id).toList(),
          second.games.map((g) => g.id).toList());
      expect(first.games.map((g) => g.id).toSet().length, 2);
    });
  });

  test('aller-retour JSON', () {
    final game = LocalGame(
      id: LocalGame.idFor('/roms/snes/Zelda.sfc'),
      path: '/roms/snes/Zelda.sfc',
      title: 'Zelda',
      fileName: 'Zelda.sfc',
      system: 'snes',
      sizeBytes: 1048576,
      modified: DateTime.fromMicrosecondsSinceEpoch(1765400000123456),
      biosPaths: const ['/roms/snes/bios.bin'],
      imagePath: '/roms/snes/media/zelda.png',
      description: 'Une aventure.',
    );
    final decoded = jsonDecode(jsonEncode(game.toJson()));
    final back = LocalGame.fromJson(decoded as Map<String, Object?>);
    expect(back.toJson(), game.toJson());
    expect(back.modified, game.modified);
    expect(back.biosPaths, game.biosPaths);

    final bare = LocalGame.fromJson({
      'path': '/roms/nes/Mario.nes',
      'system': 'nes',
    });
    expect(bare.id, LocalGame.idFor('/roms/nes/Mario.nes'));
    expect(bare.imagePath, isNull);
    expect(bare.biosPaths, isEmpty);
  });

  test('LocalGamesStore : dossier choisi, scan, sauvegarde et relecture',
      () async {
    final roms = Directory(p.join(tmp.path, 'roms'))..createSync();
    final support = Directory(p.join(tmp.path, 'support'));
    File(p.join(roms.path, 'NES', 'Mario.nes'))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('nes');

    final store = LocalGamesStore(storageDirectory: () async => support);
    var notified = 0;
    store.addListener(() => notified++);
    await store.load();
    expect(store.games, isEmpty);

    await store.setRoot(roms.path);
    expect(store.rootPath, p.normalize(roms.path));
    expect(store.games.single.title, 'Mario');
    expect(store.lastScan, isNotNull);
    expect(store.scanning, isFalse);
    expect(notified, greaterThan(0));
    final id = store.games.single.id;
    expect(store.byId(id)?.system, 'nes');
    expect(File(p.join(support.path, 'local_games.json')).existsSync(), isTrue);

    final reloaded = LocalGamesStore(storageDirectory: () async => support);
    await reloaded.load();
    expect(reloaded.rootPath, p.normalize(roms.path));
    expect(reloaded.byId(id)?.path, store.games.single.path);
    expect(reloaded.lastScan, isNotNull);

    // A missing folder keeps the last list.
    roms.deleteSync(recursive: true);
    expect(await reloaded.rescan(), isNull);
    expect(reloaded.games, hasLength(1));

    await reloaded.setRoot(null);
    expect(reloaded.rootPath, isNull);
    expect(reloaded.games, isEmpty);
  });

  test('LocalGamesStore : les fichiers écartés se retiennent', () async {
    final support = Directory(p.join(tmp.path, 'support'));
    write('roms/Mega Drive/Sonic.7z');
    write('roms/Mega Drive/notes.txt');
    final store = LocalGamesStore(storageDirectory: () async => support);
    await store.setRoot(p.join(tmp.path, 'roms'));
    expect(store.games, isEmpty);
    expect(store.unsupportedFiles, 1);

    final reloaded = LocalGamesStore(storageDirectory: () async => support);
    await reloaded.load();
    expect(reloaded.unsupportedFiles, 1);
    expect(reloaded.unsupportedArchives, 1);
    await reloaded.setRoot(null);
    expect(reloaded.unsupportedFiles, 0);
  });

  test('LocalGamesStore : nouvelle recherche seulement après 10 minutes',
      () async {
    final roms = Directory(p.join(tmp.path, 'roms'))..createSync();
    final support = Directory(p.join(tmp.path, 'support'));
    final store = LocalGamesStore(storageDirectory: () async => support);

    // No folder: nothing to scan.
    expect(store.scanIsStale(), isFalse);
    expect(await store.rescanIfStale(), isNull);

    await store.setRoot(roms.path);
    final last = store.lastScan!;
    expect(store.games, isEmpty);
    expect(
      store.scanIsStale(now: last.add(const Duration(minutes: 9))),
      isFalse,
    );
    expect(
      store.scanIsStale(now: last.add(const Duration(minutes: 11))),
      isTrue,
    );

    File(p.join(roms.path, 'NES', 'Zelda.nes'))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('nes');
    expect(
      await store.rescanIfStale(now: last.add(const Duration(minutes: 5))),
      isNull,
    );
    expect(store.games, isEmpty);

    final scan = await store.rescanIfStale(
      now: last.add(const Duration(minutes: 11)),
    );
    expect(scan, isNotNull);
    expect(store.games.single.title, 'Zelda');
  });
}
