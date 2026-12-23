import 'dart:io';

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
