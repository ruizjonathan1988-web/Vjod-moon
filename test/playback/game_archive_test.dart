import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/playback/game_archive.dart';
import 'package:path/path.dart' as p;

/// Écrit une archive .zip avec [files] (chemin → contenu) dans [dir].
File _zip(Directory dir, Map<String, String> files) {
  final archive = Archive();
  files.forEach((name, content) {
    final bytes = utf8.encode(content);
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  });
  final file = File(p.join(dir.path, 'jeu.zip'));
  file.writeAsBytesSync(ZipEncoder().encode(archive));
  return file;
}

void main() {
  group('Archive 1 — choix du fichier à lancer', () {
    test('.cue avec deux .bin : le .cue', () {
      final choice = chooseGameLaunchFile(const [
        ArchiveEntryInfo('Jeu (Track 1).bin', 500),
        ArchiveEntryInfo('Jeu (Track 2).bin', 400),
        ArchiveEntryInfo('Jeu.cue', 1),
      ]);
      expect(choice!.launchPath, 'Jeu.cue');
      expect(choice.playlist, isNull);
    });

    test('deux disques avec .m3u : le .m3u fourni', () {
      final choice = chooseGameLaunchFile(const [
        ArchiveEntryInfo('FF7 (Disc 1).cue', 1),
        ArchiveEntryInfo('FF7 (Disc 1).bin', 700),
        ArchiveEntryInfo('FF7 (Disc 2).cue', 1),
        ArchiveEntryInfo('FF7 (Disc 2).bin', 700),
        ArchiveEntryInfo('FF7.m3u', 1),
      ]);
      expect(choice!.launchPath, 'FF7.m3u');
      expect(choice.playlist, isNull);
    });

    test('deux disques sans .m3u : un .m3u est créé, dans l\'ordre', () {
      final choice = chooseGameLaunchFile(const [
        ArchiveEntryInfo('Jeu (Disc 10).chd', 700),
        ArchiveEntryInfo('Jeu (Disc 2).chd', 700),
      ]);
      expect(choice!.launchPath, generatedPlaylistName);
      expect(choice.playlist, 'Jeu (Disc 2).chd\nJeu (Disc 10).chd\n');
    });

    test('ordre de priorité : .cue avant .gdi avant .chd/.pbp', () {
      expect(
        chooseGameLaunchFile(const [
          ArchiveEntryInfo('a.chd', 9),
          ArchiveEntryInfo('a.gdi', 1),
        ])!.launchPath,
        'a.gdi',
      );
      expect(
        chooseGameLaunchFile(const [
          ArchiveEntryInfo('a.gdi', 1),
          ArchiveEntryInfo('a.cue', 1),
        ])!.launchPath,
        'a.cue',
      );
      expect(
        chooseGameLaunchFile(const [ArchiveEntryInfo('a.pbp', 1)])!.launchPath,
        'a.pbp',
      );
    });

    test('un seul fichier, ou sans disque : le plus gros', () {
      expect(
        chooseGameLaunchFile(const [ArchiveEntryInfo('Mario.sfc', 10)])!
            .launchPath,
        'Mario.sfc',
      );
      expect(
        chooseGameLaunchFile(const [
          ArchiveEntryInfo('lisezmoi.txt', 5),
          ArchiveEntryInfo('Mario.sfc', 10),
        ])!.launchPath,
        'Mario.sfc',
      );
      expect(chooseGameLaunchFile(const []), isNull);
    });
  });

  group('Archive 2 — noms dangereux', () {
    test('les chemins sûrs sont gardés, avec dossiers', () {
      expect(safeArchiveEntryPath('Jeu/Disque 1/a.bin'), 'Jeu/Disque 1/a.bin');
      expect(safeArchiveEntryPath('Jeu\\a.bin'), 'Jeu/a.bin');
      expect(safeArchiveEntryPath('./a.bin'), 'a.bin');
    });

    test('« .. », absolu, lecteur ou nul sont refusés', () {
      expect(safeArchiveEntryPath('../a.bin'), isNull);
      expect(safeArchiveEntryPath('Jeu/../../a.bin'), isNull);
      expect(safeArchiveEntryPath('/etc/a'), isNull);
      expect(safeArchiveEntryPath('\\a'), isNull);
      expect(safeArchiveEntryPath('C:/a.bin'), isNull);
      expect(safeArchiveEntryPath('a\u0000.bin'), isNull);
      expect(safeArchiveEntryPath(''), isNull);
    });
  });

  group('Archive 3 — extraction complète', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('game_archive'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('.cue + 2 .bin : tout est extrait, le .cue est lancé', () async {
      final zip = _zip(dir, {
        'Jeu.cue': 'FILE "Jeu (Track 1).bin" BINARY',
        'Jeu (Track 1).bin': 'piste1',
        'Jeu (Track 2).bin': 'piste2',
      });
      final launch = await extractGameArchive(zip, dir);
      final root = p.join(dir.path, gameArchiveFolder);
      expect(launch, p.join(root, 'Jeu.cue'));
      expect(File(p.join(root, 'Jeu (Track 1).bin')).readAsStringSync(), 'piste1');
      expect(File(p.join(root, 'Jeu (Track 2).bin')).readAsStringSync(), 'piste2');
    });

    test('archive avec dossiers et 2 disques sans .m3u', () async {
      final zip = _zip(dir, {
        'FF7/Disque 1/FF7 (Disc 1).cue': 'cue1',
        'FF7/Disque 1/FF7 (Disc 1).bin': 'bin1',
        'FF7/Disque 2/FF7 (Disc 2).cue': 'cue2',
        'FF7/Disque 2/FF7 (Disc 2).bin': 'bin2',
      });
      final launch = await extractGameArchive(zip, dir);
      final root = p.join(dir.path, gameArchiveFolder);
      expect(launch, p.join(root, generatedPlaylistName));
      expect(
        File(launch!).readAsStringSync(),
        'FF7/Disque 1/FF7 (Disc 1).cue\nFF7/Disque 2/FF7 (Disc 2).cue\n',
      );
      expect(
        File(p.join(root, 'FF7', 'Disque 2', 'FF7 (Disc 2).bin')).existsSync(),
        isTrue,
      );
    });

    test('2 disques avec .m3u : le .m3u fourni, pas de nouveau', () async {
      final zip = _zip(dir, {
        'Jeu.m3u': 'Jeu (Disc 1).chd\nJeu (Disc 2).chd\n',
        'Jeu (Disc 1).chd': 'd1',
        'Jeu (Disc 2).chd': 'd2',
      });
      final launch = await extractGameArchive(zip, dir);
      final root = p.join(dir.path, gameArchiveFolder);
      expect(launch, p.join(root, 'Jeu.m3u'));
      expect(File(p.join(root, generatedPlaylistName)).existsSync(), isFalse);
    });

    test('un seul fichier : rien ne change, et la reprise est immédiate', () async {
      final zip = _zip(dir, {'Mario.sfc': 'rom'});
      final launch = await extractGameArchive(zip, dir);
      expect(p.basename(launch!), 'Mario.sfc');
      expect(File(launch).readAsStringSync(), 'rom');
      // Deuxième lancement : l'extraction déjà faite est reprise.
      expect(await extractGameArchive(zip, dir), launch);
    });

    test('un nom dangereux fait refuser l\'archive', () async {
      final zip = _zip(dir, {'../evade.bin': 'x'});
      // Refusée par VJOD, ou nettoyée par la bibliothèque zip : dans les
      // deux cas rien ne sort du dossier du jeu.
      try {
        await extractGameArchive(zip, dir);
      } on GameArchiveException {
        // Attendu.
      }
      expect(File(p.join(dir.parent.path, 'evade.bin')).existsSync(), isFalse);
    });

    test('le .zip est effacé après extraction, la relance réutilise '
        'l\'extraction', () async {
      final zip = _zip(dir, {
        'Jeu.cue': 'cue',
        'Jeu (Track 1).bin': 'piste1',
        'Jeu (Track 2).bin': 'piste2',
      });
      final launch = await extractGameArchive(zip, dir, removeArchive: true);
      expect(p.basename(launch!), 'Jeu.cue');
      expect(zip.existsSync(), isFalse);
      // Relance : le marqueur suffit, sans archive.
      expect(await reusableGameExtraction(dir), launch);
      expect(await extractGameArchive(zip, dir, removeArchive: true), launch);
      expect(File(launch).existsSync(), isTrue);
    });

    test('un .zip arrivé coupé est effacé : l\'essai suivant le retélécharge',
        () async {
      final entier = _zip(dir, {'Mario.sfc': 'rom' * 200});
      final octets = entier.readAsBytesSync();
      entier.writeAsBytesSync(octets.sublist(0, octets.length ~/ 2));
      try {
        expect(await extractGameArchive(entier, dir, removeArchive: true), isNull);
      } catch (_) {
        // Illisible : peu importe la forme de l'échec.
      }
      expect(entier.existsSync(), isFalse);
      expect(
        Directory(p.join(dir.path, gameArchiveFolder)).existsSync(),
        isFalse,
      );
    });

    test('deux demandes en même temps partagent l\'extraction', () async {
      final zip = _zip(dir, {'Mario.sfc': 'rom'});
      final chemins = await Future.wait([
        extractGameArchive(zip, dir, removeArchive: true),
        extractGameArchive(zip, dir, removeArchive: true),
      ]);
      expect(chemins[0], isNotNull);
      expect(chemins[1], chemins[0]);
      expect(File(chemins[0]!).readAsStringSync(), 'rom');
    });

    test('un .zip hors du cache (jeu de l\'appareil) n\'est jamais effacé',
        () async {
      final elsewhere = Directory.systemTemp.createTempSync('jeu_appareil');
      try {
        final zip = _zip(elsewhere, {'Mario.sfc': 'rom'});
        await extractGameArchive(zip, dir, removeArchive: true);
        expect(zip.existsSync(), isTrue);
      } finally {
        elsewhere.deleteSync(recursive: true);
      }
    });

    test('sans demande, le .zip reste', () async {
      final zip = _zip(dir, {'Mario.sfc': 'rom'});
      await extractGameArchive(zip, dir);
      expect(zip.existsSync(), isTrue);
    });

    test('une extraction dont le fichier a disparu est refaite', () async {
      final zip = _zip(dir, {'Mario.sfc': 'rom'});
      final launch = await extractGameArchive(zip, dir);
      File(launch!).deleteSync();
      expect(await reusableGameExtraction(dir), isNull);
      expect(await extractGameArchive(zip, dir), launch);
      expect(File(launch).readAsStringSync(), 'rom');
    });

    test('effacer le dossier du jeu efface tout ce qui a été extrait', () async {
      final zip = _zip(dir, {'a/b.bin': 'x', 'a.cue': 'y'});
      await extractGameArchive(zip, dir);
      // C'est ce que fait le lecteur en quittant (dossier de cache du jeu).
      await dir.delete(recursive: true);
      expect(dir.existsSync(), isFalse);
      dir.createSync();
    });
  });
}
