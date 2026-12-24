// Les sauvegardes rangées sur l'appareil, quand il n'y a plus de place.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/playback/local_game_launch.dart';
import 'package:moonfin/playback/local_game_saves.dart';

void main() {
  late Directory dir;
  late LocalDeviceGamesApi saves;

  File fileOf(String key) => File(localGameSaveFilePath(dir.path, key));

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('local_game_saves_test');
    saves = LocalDeviceGamesApi(dir.path);
  });

  tearDown(() => dir.delete(recursive: true));

  test('une sauvegarde s\'écrit, se relit, se remplace et s\'oublie', () async {
    expect(await saves.getSave('jeu'), isNull);
    expect(await saves.deleteSave('jeu'), isFalse);
    await saves.putSave('jeu', [1]);
    await saves.putSave('jeu', [2]);
    expect(await saves.getSave('jeu'), [2]);
    expect(await saves.deleteSave('jeu'), isTrue);
    expect(await saves.getSave('jeu'), isNull);
  });

  test('une écriture ratée ne laisse pas de morceau qui garde la place', () async {
    // Un dossier plein à la place du fichier : l'écriture à côté passe, le
    // remplacement échoue.
    final blocked = fileOf('jeu');
    await File('${blocked.path}/dedans').create(recursive: true);
    await expectLater(
      saves.putSave('jeu', [1, 2, 3]),
      throwsA(isA<FileSystemException>()),
    );
    expect(File('${blocked.path}.tmp').existsSync(), isFalse);
  });

  group('appareil presque plein', () {
    test('la copie d\'avant laisse sa place à la nouvelle sauvegarde', () async {
      var previousKept = true;
      var writes = 0;
      await writeOrMakeRoom(
        () async {
          writes++;
          if (previousKept) throw const FileSystemException('plein');
        },
        () async {
          previousKept = false;
          return true;
        },
      );
      expect(writes, 2);
      expect(previousKept, isFalse);
    });

    test('rien à libérer, ou toujours plein : l\'erreur remonte', () async {
      var writes = 0;
      Future<void> full() async {
        writes++;
        throw const FileSystemException('plein');
      }

      await expectLater(
        writeOrMakeRoom(full, () async => false),
        throwsA(isA<FileSystemException>()),
      );
      expect(writes, 1);
      await expectLater(
        writeOrMakeRoom(full, () async => true),
        throwsA(isA<FileSystemException>()),
      );
      expect(writes, 3);
    });

    test('la place suffit : la copie d\'avant reste', () async {
      await writeOrMakeRoom(
        () async {},
        () async => fail('la copie d\'avant ne devait pas partir'),
      );
    });
  });
}
