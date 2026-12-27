import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/playback/game_pile_mark.dart';
import 'package:moonfin/util/game_cores.dart';
import 'package:path/path.dart' as p;

/// Dreamcast, GameCube et PSP : l'émulateur range la carte lui-même. Chaque
/// profil a la sienne, copiée de la commune, qui ne bouge pas.
void main() {
  late Directory root;
  late String saves;
  late String system;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('game_cards_test');
    saves = p.join(root.path, 'saves');
    system = p.join(root.path, 'system');
    await Directory(saves).create();
    await Directory(system).create();
  });

  tearDown(() => root.delete(recursive: true));

  Future<File> write(String path, List<int> bytes) async {
    final file = File(path);
    await file.parent.create(recursive: true);
    return file.writeAsBytes(bytes);
  }

  Future<GamePilePlace> place(
    String coreId, {
    String owner = 'alice',
    String gameId = 'jeu',
    String content = 'Mon jeu.v2.chd',
    String? cardOption,
    bool fresh = false,
  }) => GamePilePlace.prepare(
    saveDir: saves,
    systemDir: system,
    gameId: gameId,
    owner: owner,
    coreId: coreId,
    contentPath: p.join('roms', content),
    cardOption: cardOption,
    fresh: fresh,
  );

  for (final (coreId, inside) in [
    ('dolphin', 'User/GC/EUR/Card A/01-GZLP-zelda.gci'),
    ('ppsspp', 'PSP/SAVEDATA/ULES00125DATA/DATA.BIN'),
  ]) {
    test('$coreId : deux profils, deux parties, l\'original intact', () async {
      final shared = await write(p.join(saves, inside), [1, 2]);
      final alice = await place(coreId);
      final bob = await place(coreId, owner: 'bob');
      expect(alice.saveDir, isNot(bob.saveDir));
      final hers = File(p.join(alice.saveDir, inside));
      final his = File(p.join(bob.saveDir, inside));
      expect(await hers.readAsBytes(), [1, 2]);

      await hers.writeAsBytes([7]);
      await place(coreId);
      expect(await hers.readAsBytes(), [7]);
      expect(await his.readAsBytes(), [1, 2]);
      expect(await shared.readAsBytes(), [1, 2]);
    });

    test('$coreId : une copie interrompue recommence du début', () async {
      await write(p.join(saves, inside), [1, 2]);
      final top = inside.split('/').take(2).join('/');
      final dir = p.join(saves, 'cartes--alice', coreId);
      await write(p.join(dir, '$top.tmp', 'moitie.bin'), [0]);
      await place(coreId);
      expect(await File(p.join(dir, inside)).readAsBytes(), [1, 2]);
      expect(await File(p.join(dir, top, 'moitie.bin')).exists(), isFalse);
      expect(await Directory(p.join(dir, '$top.tmp')).exists(), isFalse);
    });

    test('$coreId : copie impossible, l\'erreur se voit', () async {
      await write(p.join(saves, inside), [1, 2]);
      final top = inside.split('/').take(2).join('/');
      final dir = p.join(saves, 'cartes--alice', coreId);
      // Un fichier barre la route au dossier.
      await write(p.join(dir, top.split('/').first), [0]);
      await expectLater(place(coreId), throwsA(isA<FileSystemException>()));
      expect(await File(p.join(saves, inside)).readAsBytes(), [1, 2]);
    });

    test('$coreId : personne de connecté, rien ne bouge', () async {
      expect((await place(coreId, owner: '')).saveDir, saves);
    });
  }

  File shared([String port = 'A1']) =>
      File(p.join(system, 'dc', 'vmu_save_$port.bin'));
  File mine(GamePilePlace at, [String port = 'A1']) =>
      File(p.join(at.saveDir, 'Mon jeu.v2.$port.bin'));

  test('Dreamcast : une carte par profil et par jeu', () async {
    await write(shared().path, [1, 2]);
    await write(shared('B1').path, [3, 4]);
    final alice = await place('flycast');
    final bob = await place('flycast', owner: 'bob');
    final other = await place('flycast', gameId: 'autre');
    expect({alice.saveDir, bob.saveDir, other.saveDir}, hasLength(3));
    for (final at in [alice, bob, other]) {
      expect(await mine(at).readAsBytes(), [1, 2]);
      expect(await mine(at, 'B1').readAsBytes(), [3, 4]);
    }

    await mine(alice).writeAsBytes([9]);
    await place('flycast');
    expect(await mine(alice).readAsBytes(), [9]);
    expect(await mine(bob).readAsBytes(), [1, 2]);
    expect(await shared().readAsBytes(), [1, 2]);
  });

  test('Dreamcast : renommée par l\'émulateur, la carte commune ne revient '
      'pas', () async {
    await write(shared().path, [1, 2]);
    final alice = await place('flycast');
    await mine(alice).rename(p.join(alice.saveDir, 'T-1234.A1.bin'));
    await place('flycast');
    expect(await mine(alice).exists(), isFalse);
  });

  test('Dreamcast : une copie interrompue se termine', () async {
    await write(shared().path, [1, 2]);
    await write(shared('A2').path, [3, 4]);
    final dir = p.join(saves, 'cartes--alice', 'flycast', 'jeu');
    await write(p.join(dir, 'Mon jeu.v2.A1.bin'), [1, 2]);
    final alice = await place('flycast');
    expect(await mine(alice, 'A2').readAsBytes(), [3, 4]);
  });

  test('Dreamcast : copie impossible, l\'erreur se voit et la suivante '
      'réessaie', () async {
    await write(shared().path, [1, 2]);
    final dir = p.join(saves, 'cartes--alice', 'flycast', 'jeu');
    final block = Directory(p.join(dir, 'Mon jeu.v2.A1.bin.tmp'));
    await block.create(recursive: true);
    await expectLater(place('flycast'), throwsA(isA<FileSystemException>()));
    await block.delete();
    expect(await mine(await place('flycast')).readAsBytes(), [1, 2]);
  });

  test('Dreamcast : sans profil, le jeu garde quand même la carte', () async {
    await write(shared().path, [1, 2]);
    expect(await mine(await place('flycast', owner: '')).readAsBytes(), [1, 2]);
  });

  test('Dreamcast : un match ne reprend la carte de personne', () async {
    await write(shared().path, [1, 2]);
    final match = await place('flycast', owner: '', fresh: true);
    expect(await mine(match).exists(), isFalse);
  });

  test('Dreamcast : les cartes « une par jeu » suivent si le réglage était '
      'mis', () async {
    await write(shared().path, [1]);
    await write(shared('A2').path, [2]);
    final own = await write(p.join(saves, 'T-1234.A1.bin'), [5]);
    await write(p.join(saves, 'T-1234.A2.bin'), [6]);

    final off = await place('flycast', cardOption: 'disabled');
    expect(await File(p.join(off.saveDir, 'T-1234.A1.bin')).exists(), isFalse);

    final one = await place('flycast', owner: 'bob', cardOption: 'VMU A1');
    expect(await File(p.join(one.saveDir, 'T-1234.A1.bin')).readAsBytes(), [5]);
    expect(await File(p.join(one.saveDir, 'T-1234.A2.bin')).exists(), isFalse);
    expect(await mine(one, 'A2').readAsBytes(), [2]);
    expect(await own.readAsBytes(), [5]);
  });

  test('Dreamcast : sauvegarder dans le jeu se remarque, renommer non',
      () async {
    await write(shared().path, [1, 2]);
    final alice = await place('flycast');
    expect(await alice.mark.news(), GamePileNews.unknown);
    await alice.mark.remember();
    expect(await alice.mark.news(), GamePileNews.none);

    final renamed = await mine(
      alice,
    ).rename(p.join(alice.saveDir, 'T-1234.A1.bin'));
    expect(await alice.mark.news(), GamePileNews.none);

    await renamed.writeAsBytes([1, 3]);
    expect(await alice.mark.news(), GamePileNews.changed);
    final save = Uint8List.fromList([9]);
    await alice.mark.refuse(save);
    expect(await alice.mark.hasRefused(save), isTrue);
  });

  test('Dreamcast : un réglage enregistré ne remet pas la carte commune', () {
    for (final tier in GameDeviceTier.values) {
      final options = withCoreOptionDefaults('flycast', {
        dreamcastCardOption: 'disabled',
      }, tier: tier)!;
      expect(options[dreamcastCardOption], 'All VMUs');
    }
    expect(isRequiredCoreOption('flycast', dreamcastCardOption), isTrue);
    expect(isRequiredCoreOption('snes9x', dreamcastCardOption), isFalse);
  });
}
