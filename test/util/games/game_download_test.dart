// Le téléchargement d'un jeu : jamais un fichier coupé pris pour le jeu, un
// seul transfert à la fois, et la place de l'appareil respectée.
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/platform/device_storage.dart';
import 'package:moonfin/playback/local_game_saves.dart';
import 'package:moonfin/util/game_storage.dart';
import 'package:moonfin/util/games/game_download.dart';
import 'package:moonfin/util/games/game_keep.dart';
import 'package:moonfin/util/games/game_ready.dart';
import 'package:path/path.dart' as p;
// Transitive via path_provider, seulement pour ce faux de test.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:server_core/server_core.dart';

class _FauxDossiers extends PathProviderPlatform {
  _FauxDossiers(this._racine);

  final Directory _racine;

  @override
  Future<String?> getApplicationSupportPath() async => '${_racine.path}/support';

  @override
  Future<String?> getApplicationCachePath() async => '${_racine.path}/cache';
}

class _FauxServeur extends Mock implements MediaServerClient {}

/// Un serveur de jeux dont chaque envoi se termine quand le test le dit.
class _FauxJeux extends LocalDeviceGamesApi {
  _FauxJeux() : super('');

  final List<String> envois = [];
  final List<String> arretes = [];
  final List<Completer<void>> _debuts = [];
  final List<Completer<void>> _fins = [];
  List<int> contenu = [1, 2, 3, 4];

  /// Attend que l'envoi [n] ait écrit son premier octet.
  Future<void> debut(int n) async {
    while (_debuts.length <= n) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await _debuts[n].future;
  }

  void finir(int n) => _fins[n].complete();

  @override
  Future<GameDetail?> getGame(String libraryId, String gameId) async =>
      GameDetail(
        id: gameId,
        title: 'Jeu',
        system: 'gc',
        core: 'gc',
        fileName: 'jeu.iso',
        sizeBytes: 4,
        bios: const [],
      );

  @override
  Future<void> downloadRom(
    String libraryId,
    String gameId,
    String destPath, {
    void Function(int received, int total)? onProgress,
  }) async {
    final debut = Completer<void>();
    final fin = Completer<void>();
    fin.future.ignore();
    envois.add(destPath);
    _debuts.add(debut);
    _fins.add(fin);
    await File(destPath).writeAsBytes([1]);
    onProgress?.call(1, 4);
    debut.complete();
    await fin.future;
    await File(destPath).writeAsBytes(contenu);
    onProgress?.call(contenu.length, 4);
  }

  /// Un BIOS arrive en deux morceaux ; [coupeBios] : la box s'éteint entre les
  /// deux, rien n'est nettoyé.
  bool coupeBios = false;
  final List<String> envoisBios = [];

  @override
  Future<void> downloadBios(
    String libraryId,
    String biosId,
    String destPath,
  ) async {
    envoisBios.add(destPath);
    await File(destPath).writeAsBytes([1]);
    if (coupeBios) throw StateError('éteinte');
    await File(destPath).writeAsBytes([1, 2, 3, 4]);
  }

  @override
  void cancelRomDownload(String destPath) {
    arretes.add(destPath);
    _fins[envois.indexOf(destPath)].completeError(StateError('arrêté'));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory racine;
  late Directory dossier;
  late File rom;
  late _FauxJeux jeux;

  /// Ce que l'appareil dit de sa place libre (null : il ne dit rien).
  int? libre;

  GameDownload demander({
    void Function(int received, int total)? onProgress,
    int taille = 4,
  }) => GameDownload.start(
    jeux,
    libraryId: 'bib',
    gameId: 'jeu',
    file: rom,
    expectedBytes: taille,
    onProgress: onProgress,
  );

  List<String> restes() => [
    for (final f in dossier.listSync())
      if (f.path.endsWith('.part')) p.basename(f.path),
  ];

  setUp(() async {
    racine = await Directory.systemTemp.createTemp('vjod_telechargement');
    PathProviderPlatform.instance = _FauxDossiers(racine);
    dossier = await GameStorage.romDir('bib', 'jeu');
    rom = File(p.join(dossier.path, 'jeu.iso'));
    jeux = _FauxJeux();
    libre = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel(DeviceStorage.channelName),
          (call) async => libre,
        );
    await GetIt.instance.reset();
  });

  tearDown(() async {
    await GetIt.instance.reset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel(DeviceStorage.channelName),
          null,
        );
    await racine.delete(recursive: true);
  });

  group('un BIOS coupé ne passe jamais pour le BIOS', () {
    const bios = GameBios(id: 'b', fileName: 'bios.bin', sizeBytes: 4);
    late File fichier;
    Future<void> prendre([GameBios b = bios]) =>
        fetchGameBios(jeux, libraryId: 'bib', bios: b, file: fichier);

    setUp(() => fichier = File(p.join(dossier.path, 'bios.bin')));

    test('éteinte en plein envoi : il est repris au lancement suivant',
        () async {
      jeux.coupeBios = true;
      await expectLater(prendre(), throwsStateError);
      expect(await fichier.exists(), isFalse);
      jeux.coupeBios = false;
      await prendre();
      expect(await fichier.readAsBytes(), [1, 2, 3, 4]);
      expect(restes(), isEmpty);
      // Complet : il n'est plus redemandé.
      await prendre();
      expect(jeux.envoisBios, hasLength(2));
    });

    test('laissé coupé par une version d\'avant : repris', () async {
      await fichier.writeAsBytes([1]);
      await prendre();
      expect(await fichier.readAsBytes(), [1, 2, 3, 4]);
    });

    test('taille inconnue : celui qui est là sert', () async {
      await fichier.writeAsBytes([1]);
      await prendre(
        const GameBios(id: 'b', fileName: 'bios.bin', sizeBytes: 0),
      );
      expect(jeux.envoisBios, isEmpty);
    });
  });

  group('un fichier coupé ne passe jamais pour le jeu', () {
    test('le jeu ne prend son nom qu\'une fois arrivé en entier', () async {
      final demande = demander();
      await jeux.debut(0);
      expect(rom.existsSync(), isFalse);
      expect(restes(), hasLength(1));

      jeux.finir(0);
      await demande.done;
      expect(rom.readAsBytesSync(), [1, 2, 3, 4]);
      expect(restes(), isEmpty);
    });

    test('un fichier trop court laissé par une ancienne version est '
        'retéléchargé', () async {
      rom.writeAsBytesSync([1, 2]);
      final demande = demander();
      await jeux.debut(0);
      jeux.finir(0);
      await demande.done;
      expect(rom.readAsBytesSync(), [1, 2, 3, 4]);
    });

    test('un ancien témoin « .part » fait aussi retélécharger', () async {
      rom.writeAsBytesSync([9, 9, 9, 9]);
      File('${rom.path}.part').writeAsStringSync('');
      final demande = demander();
      await jeux.debut(0);
      jeux.finir(0);
      await demande.done;
      expect(rom.readAsBytesSync(), [1, 2, 3, 4]);
      expect(restes(), isEmpty);
    });

    group('jeu d\'arcade, au .zip jamais ouvert avant l\'émulateur', () {
      // Un .zip vide mais entier : sa table seule.
      final entier = [0x50, 0x4b, 0x05, 0x06, ...List.filled(18, 0)];
      late File zip;

      GameDownload demanderArcade() => GameDownload.start(
        jeux,
        libraryId: 'bib',
        gameId: 'jeu',
        file: zip,
        expectedBytes: 5000,
        keepsArchive: true,
      );

      setUp(() => zip = File(p.join(dossier.path, 'jeu.zip')));

      test('coupé par une ancienne version : retéléchargé', () async {
        zip.writeAsBytesSync([0x50, 0x4b, 0x03, 0x04, ...List.filled(400, 7)]);
        jeux.contenu = entier;
        final demande = demanderArcade();
        await jeux.debut(0);
        jeux.finir(0);
        await demande.done;
        expect(zip.readAsBytesSync(), entier);
      });

      test('entier, même plus petit qu\'annoncé : gardé', () async {
        zip.writeAsBytesSync(entier);
        await demanderArcade().done;
        expect(jeux.envois, isEmpty);
        expect(zip.readAsBytesSync(), entier);
      });
    });

    test('un jeu complet n\'est pas retéléchargé', () async {
      rom.writeAsBytesSync([5, 6, 7, 8]);
      await demander().done;
      expect(jeux.envois, isEmpty);
      expect(rom.readAsBytesSync(), [5, 6, 7, 8]);
    });

    test('un jeu arrivé plus court qu\'annoncé est refusé', () async {
      jeux.contenu = [1, 2];
      final demande = demander();
      final fin = expectLater(
        demande.done,
        throwsA(isA<GameDownloadException>()),
      );
      await jeux.debut(0);
      jeux.finir(0);
      await fin;
      expect(rom.existsSync(), isFalse);
      expect(restes(), isEmpty);
    });
  });

  group('un seul transfert par jeu', () {
    test('deux demandes partagent le même, et celle qui reste le garde',
        () async {
      final avances = <int>[];
      final premiere = demander();
      final seconde = demander(onProgress: (received, _) => avances.add(received));
      await jeux.debut(0);
      premiere.leave();
      expect(jeux.arretes, isEmpty);

      jeux.finir(0);
      await Future.wait([premiere.done, seconde.done]);
      expect(jeux.envois, hasLength(1));
      expect(avances, [1, 4]);
      expect(rom.existsSync(), isTrue);
    });

    test('la dernière qui part arrête tout, et l\'essai suivant repart à neuf',
        () async {
      final premiere = demander();
      final fin = expectLater(
        premiere.done,
        throwsA(isA<GameDownloadCancelled>()),
      );
      await jeux.debut(0);
      premiere.leave();
      expect(jeux.arretes, jeux.envois);

      final seconde = demander();
      await fin;
      await jeux.debut(1);
      expect(jeux.envois[1], isNot(jeux.envois[0]));
      jeux.finir(1);
      await seconde.done;
      expect(rom.readAsBytesSync(), [1, 2, 3, 4]);
      expect(restes(), isEmpty);
    });

    test('« Annuler » puis « Jouer » : la préparation repart, elle n\'attend '
        'pas l\'ancienne', () async {
      final serveur = _FauxServeur();
      when(() => serveur.gamesApi).thenReturn(jeux);
      GetIt.instance.registerSingleton<MediaServerClient>(serveur);

      final fin = expectLater(
        GameReady.prepare('bib', 'jeu'),
        throwsA(isA<GameDownloadCancelled>()),
      );
      await jeux.debut(0);
      expect(GameReady.progressOf('bib', 'jeu').value, 0.25);
      GameReady.cancel('bib', 'jeu');
      expect(GameReady.progressOf('bib', 'jeu').value, isNull);
      await fin;

      final chemin = GameReady.prepare('bib', 'jeu');
      await jeux.debut(1);
      jeux.finir(1);
      expect(await chemin, rom.path);
      expect(await GameReady.readyPath('bib', 'jeu'), rom.path);
      expect(GameReady.knownReady('jeu'), isTrue);

      // Effacé (ménage, réglages) : la pastille « Prêt » s'en va.
      await GameStorage.deleteAll();
      await GameReady.scanReady();
      expect(GameReady.knownReady('jeu'), isFalse);
    });
  });

  group('la place de l\'appareil', () {
    const mo = 1024 * 1024;

    test('un jeu trop gros le dit, sans rien télécharger', () async {
      libre = 300 * mo;
      await expectLater(
        demander(taille: 700 * mo).done,
        throwsA(
          isA<GameDownloadException>().having(
            (e) => e.message,
            'message',
            contains('Il manque 450 Mo'),
          ),
        ),
      );
      expect(jeux.envois, isEmpty);
    });

    test('la phrase parle en Go au-delà de 1 Go', () {
      expect(gameRoomMessage(1536 * mo), contains('Il manque 1,5 Go'));
    });

    test('appareil presque plein : le plus vieux jeu part, même loin de la '
        'limite des réglages', () async {
      Future<Directory> garder(String id, DateTime quand) async {
        final d = await GameStorage.romDir('bib', id);
        File(p.join(d.path, 'rom')).writeAsBytesSync(List.filled(100, 0));
        final dernier = File(p.join(d.path, gameLastUsedFile))
          ..writeAsStringSync('');
        dernier.setLastModifiedSync(quand);
        return d;
      }

      final vieux = await garder('vieux', DateTime(2026, 1, 1));
      final recent = await garder('recent', DateTime(2026, 12, 1));

      libre = keptGamesFreeMarginBytes + mo;
      await trimKeptGames();
      expect(vieux.existsSync(), isTrue);

      libre = keptGamesFreeMarginBytes - 50;
      await trimKeptGames();
      expect(vieux.existsSync(), isFalse);
      expect(recent.existsSync(), isTrue);
    });
  });
}
