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

  test('rien de retenu : on ne pose pas de question', () async {
    expect(await mark.changed(), isFalse);
    await pile().writeAsBytes([1, 2, 3]);
    expect(await mark.changed(), isFalse);
  });

  test('sauvegarder dans le jeu change la pile', () async {
    await pile().writeAsBytes([1, 2, 3]);
    await mark.remember();
    expect(await mark.changed(), isFalse);

    await pile().writeAsBytes([1, 2, 4]);
    expect(await mark.changed(), isTrue);

    await mark.remember();
    expect(await mark.changed(), isFalse);
  });

  test('une première sauvegarde dans le jeu compte aussi', () async {
    // Le jeu n'avait pas encore de pile quand VJOD a sauvegardé.
    await mark.remember();
    expect(await mark.changed(), isFalse);
    await pile().writeAsBytes([1]);
    expect(await mark.changed(), isTrue);
  });

  test('pile effacée : la sauvegarde VJOD reste la seule', () async {
    await pile().writeAsBytes([1]);
    await mark.remember();
    await pile().delete();
    expect(await mark.changed(), isFalse);
  });

  test('« Celle du jeu » vaut pour cette sauvegarde VJOD-là, même si le jeu '
      'sauvegarde encore', () async {
    final save = Uint8List.fromList([9, 9]);
    await pile().writeAsBytes([1]);
    await mark.remember();
    await pile().writeAsBytes([2]);
    expect(await mark.hasRefused(save), isFalse);

    await mark.refuse(save);
    expect(await mark.hasRefused(save), isTrue);
    // La marque n'a pas bougé : la sauvegarde VJOD n'est pas reprise en douce.
    expect(await mark.changed(), isTrue);
    await pile().writeAsBytes([3]);
    expect(await mark.hasRefused(save), isTrue);
    expect(await mark.hasRefused(Uint8List.fromList([8, 8])), isFalse);

    // Reprendre ou enregistrer une sauvegarde VJOD remet tout à plat.
    await mark.remember();
    expect(await mark.hasRefused(save), isFalse);
    expect(await mark.changed(), isFalse);
  });

  test('une grosse sauvegarde se compare aussi', () async {
    await mark.refuse(Uint8List(600 * 1024));
    expect(await mark.hasRefused(Uint8List(600 * 1024)), isTrue);
    expect(
      await mark.hasRefused(Uint8List(600 * 1024)..[599 * 1024] = 1),
      isFalse,
    );
  });

  test('la pile retenue est celle d\'avant l\'envoi, pas celle d\'après', () async {
    await pile().writeAsBytes([1]);
    final seen = await mark.current();
    await pile().writeAsBytes([2]);
    await mark.remember(seen: seen);
    expect(await mark.changed(), isTrue);
  });

  test('chaque jeu a sa marque', () async {
    await pile().writeAsBytes([1]);
    await mark.remember();
    await pile().writeAsBytes([2]);
    final other = GamePileMark(dir.path, 'autre');
    await File(p.join(dir.path, 'autre.srm')).writeAsBytes([2]);
    expect(await mark.changed(), isTrue);
    expect(await other.changed(), isFalse);
  });
}
