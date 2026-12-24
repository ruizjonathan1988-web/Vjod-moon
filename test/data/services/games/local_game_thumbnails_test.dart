import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/games/local_game_thumbnails.dart';
import 'package:path/path.dart' as p;

final Uint8List _png = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0, //
]);

void main() {
  group('Adresse libretro', () {
    test('dossier, type et encodage des espaces', () {
      final url = libretroThumbnailUrl('nes', 'Super Mario Bros. (World)');
      expect(
        url.toString(),
        'https://thumbnails.libretro.com/Nintendo%20-%20Nintendo%20Entertainment%20System/Named_Boxarts/Super%20Mario%20Bros.%20(World).png',
      );
    });

    test('caractères interdits remplacés par _', () {
      expect(libretroSafeName(r'A&B*C/D:E`F<G>H?I\J|K"L'), 'A_B_C_D_E_F_G_H_I_J_K_L');
      final url = libretroThumbnailUrl(
        'snes',
        'Tom & Jerry: Test?',
        kind: 'Named_Snaps',
      )!;
      expect(url.pathSegments, [
        'Nintendo - Super Nintendo Entertainment System',
        'Named_Snaps',
        'Tom _ Jerry_ Test_.png',
      ]);
      expect(url.toString(), isNot(contains('?')));
    });

    test('clés de système du serveur, sans tenir compte de la casse', () {
      expect(libretroThumbnailFolders('segaMD'), ['Sega - Mega Drive - Genesis']);
      expect(libretroThumbnailFolders('SEGAMD'), ['Sega - Mega Drive - Genesis']);
      expect(libretroThumbnailFolders('psx'), ['Sony - PlayStation']);
      expect(libretroThumbnailFolders('pce'), ['NEC - PC Engine - TurboGrafx 16']);
      expect(libretroThumbnailFolders('arcade').first, 'FBNeo - Arcade Games');
      expect(libretroThumbnailFolders('gb'), contains('Nintendo - Game Boy Color'));
      expect(libretroThumbnailFolders('inconnu'), isEmpty);
      expect(libretroThumbnailUrl('inconnu', 'Jeu'), isNull);
      expect(libretroThumbnailUrl('nes', '   '), isNull);
    });

    test('nom de système affiché', () {
      expect(localGameSystemLabel('segaMD'), 'Mega Drive');
      expect(localGameSystemLabel('xyz'), 'XYZ');
    });
  });

  group('Noms candidats', () {
    test('tel quel, sans étiquettes, puis avec les régions', () {
      expect(libretroNameCandidates('Sonic the Hedgehog (USA, Europe) [!]'), [
        'Sonic the Hedgehog (USA, Europe) [!]',
        'Sonic the Hedgehog',
        'Sonic the Hedgehog (USA)',
        'Sonic the Hedgehog (Europe)',
        'Sonic the Hedgehog (World)',
        'Sonic the Hedgehog (France)',
        'Sonic the Hedgehog (Japan)',
      ]);
    });

    test('pas de doublon quand le nom n\'a pas d\'étiquette', () {
      final names = libretroNameCandidates('Tetris');
      expect(names.first, 'Tetris');
      expect(names.where((n) => n == 'Tetris'), hasLength(1));
      expect(names, hasLength(6));
    });

    test('le nom canonique No-Intro passe en premier', () {
      final names = libretroNameCandidates(
        'smw',
        canonicalName: ' Super Mario World (USA) ',
      );
      expect(names.take(2), ['Super Mario World (USA)', 'smw']);
      expect(
        libretroNameCandidates('Tetris (World)', canonicalName: 'Tetris (World)')
            .where((n) => n == 'Tetris (World)'),
        hasLength(1),
      );
    });

    test('nom vide : aucun candidat', () {
      expect(libretroNameCandidates('  '), isEmpty);
    });

    test('extension de ROM retirée, pas le point d\'un titre', () {
      expect(stripRomExtension('Tetris (World).gb'), 'Tetris (World)');
      expect(stripRomExtension('Sonic.7z'), 'Sonic');
      expect(stripRomExtension('Dr. Mario'), 'Dr. Mario');
    });
  });

  group('Cache disque', () {
    late Directory root;
    late DateTime now;
    late List<Uri> requests;

    setUp(() {
      root = Directory.systemTemp.createTempSync('vjod_thumbs_');
      now = DateTime.utc(2026, 12, 1);
      requests = <Uri>[];
    });

    tearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    LocalGameThumbnails service(Future<Uint8List?> Function(Uri) fetch) =>
        LocalGameThumbnails(
          fetch: (url) {
            requests.add(url);
            return fetch(url);
          },
          cacheRoot: () async => root,
          now: () => now,
        );

    test('garde le premier PNG trouvé et ne refait pas de requête', () async {
      final thumbs = service(
        (url) async => url.pathSegments.last == 'Tetris (World).png' ? _png : null,
      );
      final file = await thumbs.thumbnailFor('gb', 'Tetris.gb');
      expect(file, isNotNull);
      expect(p.isWithin(p.join(root.path, 'games', 'thumbs'), file!.path), isTrue);
      expect(file.path, endsWith('.png'));
      expect(file.readAsBytesSync(), _png);
      final first = requests.length;
      expect(first, greaterThan(1));

      final again = await service((_) async => fail('pas de requête'))
          .thumbnailFor('gb', 'Tetris.gb');
      expect(again?.path, file.path);
      expect(requests, hasLength(first));
    });

    test('un échec est mémorisé puis réessayé après 7 jours', () async {
      final thumbs = service((_) async => null);
      expect(await thumbs.thumbnailFor('nes', 'Inconnu'), isNull);
      final asked = requests.length;
      // Every candidate in the single NES folder was tried.
      expect(asked, libretroNameCandidates('Inconnu').length);
      final misses = Directory(p.join(root.path, 'games', 'thumbs'))
          .listSync()
          .where((f) => f.path.endsWith('.none'));
      expect(misses, hasLength(1));

      now = now.add(const Duration(days: 6));
      expect(await thumbs.thumbnailFor('nes', 'Inconnu'), isNull);
      expect(requests, hasLength(asked));

      now = now.add(const Duration(days: 2));
      expect(await thumbs.thumbnailFor('nes', 'Inconnu'), isNull);
      expect(requests, hasLength(asked * 2));
    });

    test('une erreur réseau n\'est pas mémorisée', () async {
      var offline = true;
      final thumbs = service((_) async {
        if (offline) throw const SocketException('hors ligne');
        return _png;
      });
      expect(await thumbs.thumbnailFor('nes', 'Zelda'), isNull);
      expect(requests, hasLength(1));
      offline = false;
      expect(await thumbs.thumbnailFor('nes', 'Zelda'), isNotNull);
    });

    test('un contenu qui n\'est pas un PNG est ignoré', () async {
      final thumbs = service((_) async => Uint8List.fromList('<html>'.codeUnits));
      expect(await thumbs.thumbnailFor('nes', 'Faux'), isNull);
    });

    test('nom canonique demandé en premier', () async {
      final thumbs = service((_) async => _png);
      final file = await thumbs.thumbnailFor(
        'snes',
        'smw.sfc',
        canonicalName: 'Super Mario World (USA)',
      );
      expect(file, isNotNull);
      expect(requests, hasLength(1));
      expect(requests.single.pathSegments.last, 'Super Mario World (USA).png');
    });

    test('un nom canonique arrivé plus tard ignore l\'ancien échec', () async {
      var known = false;
      final thumbs = service(
        (url) async =>
            known && url.pathSegments.last == 'Super Mario World (USA).png'
            ? _png
            : null,
      );
      expect(await thumbs.thumbnailFor('snes', 'smw.sfc'), isNull);
      known = true;
      expect(
        await thumbs.thumbnailFor(
          'snes',
          'smw.sfc',
          canonicalName: 'Super Mario World (USA)',
        ),
        isNotNull,
      );
    });

    test('système inconnu : aucune requête', () async {
      final thumbs = service((_) async => _png);
      expect(await thumbs.thumbnailFor('inconnu', 'Jeu'), isNull);
      expect(requests, isEmpty);
    });

    test('au plus 2 requêtes en même temps', () async {
      var active = 0;
      var peak = 0;
      final thumbs = service((_) async {
        active++;
        if (active > peak) peak = active;
        await Future<void>.delayed(const Duration(milliseconds: 5));
        active--;
        return null;
      });
      await Future.wait([
        for (final name in ['A', 'B', 'C', 'D', 'E'])
          thumbs.thumbnailFor('snes', name),
      ]);
      expect(peak, 2);
      expect(requests, hasLength(5 * 6));
    });

    test('la carte à l\'écran passe devant celles déjà dépassées', () async {
      final gate = Completer<void>();
      final thumbs = service((_) async {
        await gate.future;
        return _png;
      });
      final all = <Future<File?>>[];
      for (final name in ['A', 'B', 'C', 'D']) {
        all.add(thumbs.thumbnailFor('snes', name));
        // Le temps de regarder le cache, puis de faire la queue.
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      gate.complete();
      await Future.wait(all);
      expect(
        [for (final url in requests) url.pathSegments.last],
        ['A.png', 'B.png', 'D.png', 'C.png'],
      );
    });

    test('deux demandes simultanées pour le même jeu partagent le travail', () async {
      final thumbs = service((_) async => _png);
      final results = await Future.wait([
        thumbs.thumbnailFor('nes', 'Metroid'),
        thumbs.thumbnailFor('nes', 'Metroid.nes'),
      ]);
      expect(results[0]?.path, results[1]?.path);
      expect(requests, hasLength(1));
    });
  });
}
