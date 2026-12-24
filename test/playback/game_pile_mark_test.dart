import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/playback/game_pile_mark.dart';
import 'package:path/path.dart' as p;

/// Savoir si le joueur a sauvegardé dans le jeu depuis la dernière sauvegarde
/// VJOD : reprendre celle-ci effacerait l'autre.
void main() {
  late Directory dir;
  late GamePileMark mark;

  File pile() => File(p.join(dir.path, 'jeu.srm'));

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('game_pile_mark_test');
    mark = GamePileMark(dir.path, 'jeu');
  });

  tearDown(() => dir.delete(recursive: true));

  test('rien de retenu : une pile remplie mérite la question', () async {
    expect(await mark.news(), GamePileNews.none);
    await pile().writeAsBytes([1, 2, 3]);
    expect(await mark.news(), GamePileNews.unknown);
  });

  test('une cartouche neuve n\'a rien à perdre', () async {
    for (final blank in [<int>[], List.filled(64, 0), List.filled(64, 255)]) {
      await pile().writeAsBytes(blank);
      expect(await mark.news(), GamePileNews.none);
    }
  });

  test('pile illisible : on demande plutôt que d\'effacer', () async {
    await pile().writeAsBytes([1, 2]);
    await Directory(p.join(dir.path, 'jeu.srm.vu')).create();
    expect(await mark.news(), GamePileNews.unknown);
  });

  test('sauvegarder dans le jeu change la pile', () async {
    await pile().writeAsBytes([1, 2, 3]);
    await mark.remember();
    expect(await mark.news(), GamePileNews.none);

    await pile().writeAsBytes([1, 2, 4]);
    expect(await mark.news(), GamePileNews.changed);

    await mark.remember();
    expect(await mark.news(), GamePileNews.none);
  });

  test('une première sauvegarde dans le jeu compte aussi', () async {
    // Le jeu n'avait pas encore de pile quand VJOD a sauvegardé.
    await mark.remember();
    expect(await mark.news(), GamePileNews.none);
    await pile().writeAsBytes([1, 0]);
    expect(await mark.news(), GamePileNews.changed);
  });

  test('pile effacée : la sauvegarde VJOD reste la seule', () async {
    await pile().writeAsBytes([1, 0]);
    await mark.remember();
    await pile().delete();
    expect(await mark.news(), GamePileNews.none);
  });

  test('« Celle du jeu » vaut pour cette sauvegarde VJOD-là, même si le jeu '
      'sauvegarde encore', () async {
    final save = Uint8List.fromList([9, 9]);
    await pile().writeAsBytes([1, 0]);
    await mark.remember();
    await pile().writeAsBytes([2, 0]);
    expect(await mark.hasRefused(save), isFalse);

    await mark.refuse(save);
    expect(await mark.hasRefused(save), isTrue);
    // La marque n'a pas bougé : la sauvegarde VJOD n'est pas reprise en douce.
    expect(await mark.news(), GamePileNews.changed);
    await pile().writeAsBytes([3, 0]);
    expect(await mark.hasRefused(save), isTrue);
    expect(await mark.hasRefused(Uint8List.fromList([8, 8])), isFalse);

    // Reprendre ou enregistrer une sauvegarde VJOD remet tout à plat.
    await mark.remember();
    expect(await mark.hasRefused(save), isFalse);
    expect(await mark.news(), GamePileNews.none);
  });

  test('une grosse sauvegarde se compare aussi', () async {
    await mark.refuse(Uint8List(600 * 1024));
    expect(await mark.hasRefused(Uint8List(600 * 1024)), isTrue);
    expect(
      await mark.hasRefused(Uint8List(600 * 1024)..[599 * 1024] = 1),
      isFalse,
    );
  });

  test(
    'la pile retenue est celle d\'avant l\'envoi, pas celle d\'après',
    () async {
      await pile().writeAsBytes([1, 0]);
      final seen = await mark.current();
      await pile().writeAsBytes([2, 0]);
      await mark.remember(seen: seen);
      expect(await mark.news(), GamePileNews.changed);
    },
  );

  test('chaque jeu a sa marque', () async {
    await pile().writeAsBytes([1, 0]);
    await mark.remember();
    await pile().writeAsBytes([2, 0]);
    final other = GamePileMark(dir.path, 'autre');
    await File(p.join(dir.path, 'autre.srm')).writeAsBytes([2, 0]);
    expect(await mark.news(), GamePileNews.changed);
    expect(await other.news(), GamePileNews.unknown);
  });

  Future<GamePilePlace> place({
    String owner = 'alice',
    String gameId = 'jeu',
    String coreId = 'snes9x',
  }) => GamePilePlace.prepare(
    saveDir: dir.path,
    gameId: gameId,
    owner: owner,
    coreId: coreId,
    contentPath: p.join('roms', 'Mon jeu.v2.nds'),
  );

  test(
    'chaque profil a sa pile, copiée de celle d\'avant une seule fois',
    () async {
      await pile().writeAsBytes([1, 2]);
      final alice = await place();
      final bob = await place(owner: 'bob');
      expect(alice.saveId, isNot(bob.saveId));
      final mine = File(p.join(alice.saveDir, '${alice.saveId}.srm'));
      final his = File(p.join(bob.saveDir, '${bob.saveId}.srm'));
      expect(await mine.readAsBytes(), [1, 2]);

      await mine.writeAsBytes([7, 8]);
      await place();
      expect(await mine.readAsBytes(), [7, 8]);
      expect(await his.readAsBytes(), [1, 2]);
      expect(await pile().readAsBytes(), [1, 2]);
    },
  );

  test('personne de connecté : la pile reste où elle était', () async {
    final nobody = await place(owner: '');
    expect((nobody.saveDir, nobody.saveId), (dir.path, 'jeu'));
  });

  test('un numéro de jeu qui sort du dossier n\'écrit rien', () async {
    final bad = await place(gameId: '../jeu');
    expect(bad.saveId, '../jeu');
    expect(dir.listSync(), isEmpty);
  });

  test('DS : la pile porte le nom du fichier du jeu', () async {
    await File(p.join(dir.path, 'Mon jeu.v2.sav')).writeAsBytes([1, 2]);
    final alice = await place(coreId: 'melonds');
    final bob = await place(owner: 'bob', coreId: 'melonds');
    expect(alice.saveDir, isNot(bob.saveDir));
    final sav = File(p.join(alice.saveDir, 'Mon jeu.v2.sav'));
    expect(await sav.readAsBytes(), [1, 2]);
    expect(await alice.mark.news(), GamePileNews.unknown);
    await alice.mark.remember();
    expect(await alice.mark.news(), GamePileNews.none);
    await sav.writeAsBytes([3, 4]);
    expect(await alice.mark.news(), GamePileNews.changed);
  });

  test('copie impossible : l\'erreur se voit, sans moitié de pile', () async {
    await pile().writeAsBytes([1, 2]);
    await Directory(p.join(dir.path, 'jeu--alice.srm.tmp')).create();
    await expectLater(place(), throwsA(isA<FileSystemException>()));
    expect(await File(p.join(dir.path, 'jeu--alice.srm')).exists(), isFalse);
  });

  test(
    'ce que VJOD avait retenu suit la pile : pas de question en trop',
    () async {
      final save = Uint8List.fromList([9, 9]);
      await pile().writeAsBytes([1, 2]);
      await mark.remember();
      expect(await (await place()).mark.news(), GamePileNews.none);

      await mark.refuse(save);
      expect(await (await place(owner: 'bob')).mark.hasRefused(save), isTrue);
    },
  );

  test('DS : la pile ne dépend pas du numéro du jeu', () async {
    final first = await place(coreId: 'melonds');
    final again = await place(coreId: 'melonds', gameId: 'autre-numero');
    expect(again.saveDir, first.saveDir);
    expect(again.saveId, isNot(first.saveId));
  });
}
