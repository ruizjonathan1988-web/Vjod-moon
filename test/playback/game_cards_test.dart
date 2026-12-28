import 'dart:io';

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
    bool fresh = false,
  }) => GamePilePlace.prepare(
    saveDir: saves,
    systemDir: system,
    gameId: gameId,
    owner: owner,
    coreId: coreId,
    contentPath: p.join('roms', content),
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

  /// Ce que fait Flycast au lancement : la carte du disque, sinon celle au nom
  /// du fichier, qu'il renomme, sinon une neuve.
  Future<File> boot(
    GamePilePlace at,
    String disc, {
    String content = 'Mon jeu.v2',
  }) async {
    final own = File(p.join(at.saveDir, '$disc.A1.bin'));
    if (await own.exists()) return own;
    final legacy = File(p.join(at.saveDir, '$content.A1.bin'));
    if (!await legacy.exists()) return own.writeAsBytes([0, 1]);
    await own.writeAsBytes(await legacy.readAsBytes());
    await legacy.delete();
    return own;
  }

  Future<void> saveInGame(File card, List<int> bytes) async {
    await card.writeAsBytes(bytes);
    // Deux écritures dans la même seconde se distinguent quand même.
    await card.setLastModified(DateTime.now().add(const Duration(minutes: 1)));
  }

  test('Dreamcast : une carte par profil et par jeu', () async {
    await write(shared().path, [1, 2]);
    await write(shared('B1').path, [3, 4]);
    final alice = await place('flycast');
    final bob = await place('flycast', owner: 'bob');
    expect(alice.saveDir, isNot(bob.saveDir));
    expect(await mine(alice, 'B1').readAsBytes(), [3, 4]);

    final hers = await boot(alice, 'T-1');
    final his = await boot(bob, 'T-1');
    await saveInGame(hers, [9]);
    final other = await place('flycast', gameId: 'autre');
    expect(await (await boot(other, 'T-2')).readAsBytes(), [1, 2]);
    expect(await (await boot(await place('flycast'), 'T-1')).readAsBytes(), [9]);
    expect(await his.readAsBytes(), [1, 2]);
    expect(await shared().readAsBytes(), [1, 2]);
  });

  test('Dreamcast : le deuxième disque, ou le jeu rajouté au serveur, retrouve '
      'la partie', () async {
    await write(shared().path, [1, 2]);
    await saveInGame(await boot(await place('flycast'), 'T-1'), [9]);
    final again = await place(
      'flycast',
      gameId: 'nouveau-numero',
      content: 'Mon jeu disque 2.chd',
    );
    final card = await boot(again, 'T-1', content: 'Mon jeu disque 2');
    expect(await card.readAsBytes(), [9]);
  });

  test('Dreamcast : copie impossible, l\'erreur se voit et la suivante '
      'réessaie', () async {
    await write(shared().path, [1, 2]);
    final dir = p.join(saves, 'cartes--alice', 'flycast');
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

  test('Dreamcast : les cartes « une par jeu » d\'avant suivent', () async {
    await write(shared().path, [1]);
    final own = await write(p.join(saves, 'T-1.A1.bin'), [5]);
    final card = await boot(await place('flycast'), 'T-1');
    expect(await card.readAsBytes(), [5]);
    await saveInGame(card, [6]);
    await place('flycast');
    expect(await card.readAsBytes(), [6]);
    expect(await own.readAsBytes(), [5]);
  });

  test('Dreamcast : sauvegarder dans le jeu se remarque, jouer à un autre '
      'non', () async {
    await write(shared().path, [1, 2]);
    var alice = await place('flycast');
    expect(await alice.mark.news(), GamePileNews.unknown);
    final card = await boot(alice, 'T-1');
    await alice.mark.remember();
    expect(await alice.mark.news(), GamePileNews.none);

    final other = await place('flycast', gameId: 'autre', content: 'B.chd');
    await saveInGame(await boot(other, 'T-2', content: 'B'), [7, 8]);
    alice = await place('flycast');
    expect(await alice.mark.news(), GamePileNews.none);

    await saveInGame(card, [1, 3]);
    expect(await alice.mark.news(), GamePileNews.changed);
    alice = await place('flycast');
    expect(await alice.mark.news(), GamePileNews.changed);
  });

  test('Dreamcast : une carte déjà là compte avec les autres prises du disque',
      () async {
    await write(p.join(saves, 'T-1.A1.bin'), [1, 2]);
    var alice = await place('flycast');
    // Au démarrage, seule la prise B1 est créée.
    await write(p.join(alice.saveDir, 'T-1.B1.bin'), [0, 1]);
    await alice.mark.remember();
    await saveInGame(File(p.join(alice.saveDir, 'T-1.A1.bin')), [3, 4]);
    alice = await place('flycast');
    expect(await alice.mark.news(), GamePileNews.changed);
  });

  test('Dreamcast : écrite puis quittée sans qu\'on regarde, la carte est '
      'quand même à ce jeu', () async {
    await boot(await place('flycast'), 'T-1');
    final other = await place('flycast', gameId: 'autre', content: 'B.chd');
    await boot(other, 'T-2', content: 'B');
    await other.mark.remember();

    var alice = await place('flycast');
    await alice.mark.remember();
    // Le disque suivant porte un autre numéro.
    await write(p.join(alice.saveDir, 'T-9.A1.bin'), [5, 6]);
    await place('flycast', gameId: 'autre', content: 'B.chd');
    alice = await place('flycast');
    expect(await alice.mark.news(), GamePileNews.changed);
  });

  test('Dreamcast : reprise sur le deuxième disque, la partie faite sur le '
      'premier mérite la question', () async {
    await saveInGame(await boot(await place('flycast'), 'T-1'), [9, 1]);
    final second = await place('flycast', gameId: 'disque-2');
    expect(await second.mark.news(), GamePileNews.unknown);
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
