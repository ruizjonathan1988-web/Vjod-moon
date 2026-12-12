import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/games/device_games_access.dart';
import 'package:path/path.dart' as p;

void main() {
  group('Libellés des volumes', () {
    test('le stockage principal s\'appelle « Mémoire de l\'appareil »', () {
      expect(
        deviceStorageLabel(
          const DeviceStorageVolume(
            path: '/storage/emulated/0',
            description: 'Espace de stockage interne partagé',
            primary: true,
          ),
        ),
        'Mémoire de l\'appareil',
      );
    });

    test('une clé USB garde sa marque, en français comme en anglais', () {
      for (final description in ['Clé USB SanDisk', 'SanDisk USB drive']) {
        expect(
          deviceStorageLabel(
            DeviceStorageVolume(
              path: '/storage/1A2B-3C4D',
              description: description,
              removable: true,
            ),
          ),
          'Clé USB SanDisk',
          reason: description,
        );
      }
    });

    test('une carte SD est nommée « Carte SD »', () {
      expect(
        deviceStorageLabel(
          const DeviceStorageVolume(
            path: '/storage/AAAA-BBBB',
            description: 'Samsung SD card',
            removable: true,
          ),
        ),
        'Carte SD Samsung',
      );
    });

    test('sans description, un volume amovible reste compréhensible', () {
      expect(
        deviceStorageLabel(
          const DeviceStorageVolume(path: '/storage/X', removable: true),
        ),
        'Clé USB ou carte SD',
      );
      expect(
        deviceStorageLabel(
          const DeviceStorageVolume(
            path: '/storage/X',
            description: 'Kingston',
            removable: true,
          ),
        ),
        'Stockage amovible Kingston',
      );
    });
  });

  group('Suggestions de dossiers Jeux', () {
    test('mémoire de l\'appareil d\'abord, puis les clés montées seulement', () {
      final suggestions = buildDeviceGamesFolderSuggestions(
        const [
          DeviceStorageVolume(
            path: '/storage/1A2B-3C4D',
            description: 'SanDisk USB drive',
            removable: true,
          ),
          DeviceStorageVolume(path: '/storage/emulated/0', primary: true),
          DeviceStorageVolume(
            path: '/storage/DEAD-BEEF',
            description: 'USB',
            removable: true,
            mounted: false,
          ),
        ],
        exists: (path) => path == '/storage/emulated/0/Jeux',
      );
      expect(suggestions.map((s) => s.path), [
        '/storage/emulated/0/Jeux',
        '/storage/1A2B-3C4D/Jeux',
      ]);
      expect(suggestions.map((s) => s.label), [
        'Mémoire de l\'appareil',
        'Clé USB SanDisk',
      ]);
      expect(suggestions.map((s) => s.exists), [true, false]);
      expect(suggestions.map((s) => s.volumeRoot), [
        '/storage/emulated/0',
        '/storage/1A2B-3C4D',
      ]);
      expect(suggestions.map((s) => s.removable), [false, true]);
    });

    test('deux clés de même nom se distinguent par leur dossier', () {
      final suggestions = buildDeviceGamesFolderSuggestions(
        const [
          DeviceStorageVolume(
            path: '/storage/1111-2222',
            description: 'Clé USB SanDisk',
            removable: true,
          ),
          DeviceStorageVolume(
            path: '/storage/3333-4444',
            description: 'Clé USB SanDisk',
            removable: true,
          ),
        ],
        exists: (_) => false,
      );
      expect(suggestions.map((s) => s.label), [
        'Clé USB SanDisk (1111-2222)',
        'Clé USB SanDisk (3333-4444)',
      ]);
    });

    test('un même volume listé deux fois ne donne qu\'une suggestion', () {
      final suggestions = buildDeviceGamesFolderSuggestions(
        const [
          DeviceStorageVolume(path: '/storage/emulated/0', primary: true),
          DeviceStorageVolume(path: '/storage/emulated/0/', primary: true),
        ],
        exists: (_) => false,
      );
      expect(suggestions, hasLength(1));
    });

    test('la racine du volume se déduit du dossier de l\'appli', () {
      expect(
        volumeRootFromAppDir('/storage/1A2B-3C4D/Android/data/org.x/files'),
        '/storage/1A2B-3C4D',
      );
      expect(volumeRootFromAppDir('/data/user/0/org.x'), isNull);
    });

    test('la description native est lue sans planter sur des valeurs vides', () {
      final volume = DeviceStorageVolume.fromMap({
        'path': '/storage/1A2B-3C4D',
        'description': '  ',
        'primary': false,
        'removable': true,
        'mounted': true,
      })!;
      expect(volume.description, isNull);
      expect(volume.removable, isTrue);
      expect(DeviceStorageVolume.fromMap({'path': ''}), isNull);
      expect(DeviceStorageVolume.fromMap('rien'), isNull);
    });
  });

  group('Écran ouvert pour l\'autorisation', () {
    test('les réponses natives se traduisent en écrans', () {
      expect(deviceGamesAccessScreenFromName('app'), DeviceGamesAccessScreen.app);
      expect(
        deviceGamesAccessScreenFromName('list'),
        DeviceGamesAccessScreen.list,
      );
      expect(
        deviceGamesAccessScreenFromName('details'),
        DeviceGamesAccessScreen.details,
      );
      expect(deviceGamesAccessScreenFromName(null), isNull);
    });

    test('chaque état a un message en français', () {
      for (final state in DeviceGamesAccessState.values) {
        expect(deviceGamesAccessMessage(state), isNotEmpty);
      }
      expect(
        deviceGamesAccessMessage(
          DeviceGamesAccessState.denied,
          openedScreen: DeviceGamesAccessScreen.details,
        ),
        contains('Accès à tous les fichiers'),
      );
    });
  });

  group('LISEZ-MOI', () {
    test('explique le rangement par console et la place des BIOS', () {
      expect(deviceGamesReadme, contains('un sous-dossier par console'));
      expect(deviceGamesReadme, contains('BIOS'));
      expect(deviceGamesReadme, contains('à la racine du dossier de cette console'));
    });

    test('tutoie et explique comment relancer la recherche', () {
      expect(deviceGamesReadme.toLowerCase(), isNot(contains('vous')));
      expect(deviceGamesReadme, contains('Rechercher de nouveaux jeux'));
    });

    test('ne parle d\'aucune source de jeux', () {
      final lower = deviceGamesReadme.toLowerCase();
      for (final word in ['télécharg', 'http', 'www', 'site', 'rom']) {
        expect(lower.contains(word), isFalse, reason: word);
      }
    });
  });

  group('Création du dossier Jeux', () {
    late Directory temp;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('vjod_jeux_');
    });

    tearDown(() async {
      if (await temp.exists()) await temp.delete(recursive: true);
    });

    test('crée Jeux, les dossiers de console et le LISEZ-MOI', () async {
      final created = await createDeviceGamesFolder(temp.path);
      expect(created, p.join(temp.path, 'Jeux'));
      final path = created!;
      for (final console in [
        'NES',
        'Super Nintendo',
        'Game Boy Advance',
        'PlayStation',
        'PSP',
      ]) {
        expect(
          await Directory(p.join(path, console)).exists(),
          isTrue,
          reason: console,
        );
      }
      final readme = File(p.join(path, 'LISEZ-MOI.txt'));
      expect(await readme.readAsString(), deviceGamesReadme);
    });

    test('garde ce qui est déjà dans le dossier', () async {
      final jeux = Directory(p.join(temp.path, 'Jeux', 'NES'));
      await jeux.create(recursive: true);
      final game = File(p.join(jeux.path, 'mon-jeu.nes'));
      await game.writeAsString('x');
      final readme = File(p.join(temp.path, 'Jeux', 'LISEZ-MOI.txt'));
      await readme.writeAsString('mes notes');

      expect(await createDeviceGamesFolder(temp.path), isNotNull);
      expect(await game.readAsString(), 'x');
      expect(await readme.readAsString(), 'mes notes');
    });

    test('renvoie null quand le dossier ne peut pas être créé', () async {
      final file = File(p.join(temp.path, 'pas-un-dossier'));
      await file.writeAsString('x');
      expect(await createDeviceGamesFolder(file.path), isNull);
    });
  });
}
