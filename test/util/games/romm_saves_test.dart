// Les parties des jeux RomM : une coupure au mauvais moment ne doit jamais
// faire perdre une partie, ni ici ni sur un autre appareil.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/games/game_cleanup.dart';
import 'package:moonfin/util/games/romm.dart';
import 'package:moonfin/util/games/romm_service.dart';
// Transitive via path_provider, seulement pour ce faux de test.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _FauxDossiers extends PathProviderPlatform {
  _FauxDossiers(this._racine);

  final Directory _racine;

  @override
  Future<String?> getApplicationSupportPath() async => '${_racine.path}/support';

  @override
  Future<String?> getApplicationCachePath() async => '${_racine.path}/cache';
}

typedef _Partie = ({int id, List<int> contenu, DateTime le});

/// RomM en mémoire : ses parties, et de quoi le couper.
class _FauxRomm implements HttpClientAdapter {
  bool coupe = false;
  String? pageDErreur;
  int? jeuRetire;
  final Map<String, _Partie> parties = {};
  final List<String> appels = [];

  void ranger(String nom, List<int> contenu, DateTime le) => parties[nom] = (
    id: parties[nom]?.id ?? parties.length + 1,
    contenu: contenu,
    le: le,
  );

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (coupe) {
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'coupé',
      );
    }
    final chemin = options.uri.path;
    appels.add('${options.method} $chemin');
    final page = pageDErreur;
    if (page != null) return ResponseBody.fromString(page, 200);

    if (options.uri.queryParameters['rom_id'] == '$jeuRetire') {
      return ResponseBody.fromString('{"detail":"Not found"}', 404);
    }
    if (options.method == 'POST') {
      final brut = <int>[];
      await for (final bloc in requestStream!) {
        brut.addAll(bloc);
      }
      // Une seule pièce : son contenu va de la ligne vide à la fin.
      final texte = latin1.decode(brut);
      final nom = RegExp('filename="([^"]+)"').firstMatch(texte)!.group(1)!;
      final debut = texte.indexOf('\r\n\r\n') + 4;
      final fin = texte.lastIndexOf('\r\n--');
      ranger(nom, brut.sublist(debut, fin), DateTime.now().toUtc());
      return ResponseBody.fromString(
        jsonEncode({'updated_at': parties[nom]!.le.toIso8601String()}),
        200,
      );
    }
    final contenu = RegExp(r'/states/(\d+)/content$').firstMatch(chemin);
    if (contenu != null) {
      final id = int.parse(contenu.group(1)!);
      return ResponseBody.fromBytes(
        parties.values.firstWhere((p) => p.id == id).contenu,
        200,
      );
    }
    return ResponseBody.fromString(
      jsonEncode([
        for (final MapEntry(key: nom, value: partie) in parties.entries)
          {
            'id': partie.id,
            'file_name': nom,
            // Comme sa base : à la seconde.
            'updated_at': '${partie.le.toIso8601String().substring(0, 19)}Z',
          },
      ]),
      200,
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  const cle = 'lr-snes-42';
  const nom = 'lr-snes-42--jon1.state';
  const autre = 'lr-snes-42--jon1--autre.state';

  late Directory racine;
  late _FauxRomm romm;

  /// Un autre lancement de l'appli, sur le même appareil.
  RommGamesApi ouvrir() => RommGamesApi(
    'https://h/romm',
    'rmm_jeton',
    dio: Dio()..httpClientAdapter = romm,
    owner: () => 'Jon-1',
  );

  Future<void> attendre(bool Function() fini) async {
    for (var i = 0; i < 300 && !fini(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(fini(), isTrue);
  }

  DateTime ilYA(Duration duree) => DateTime.now().toUtc().subtract(duree);

  setUp(() async {
    racine = await Directory.systemTemp.createTemp('vjod_parties_romm');
    PathProviderPlatform.instance = _FauxDossiers(racine);
    romm = _FauxRomm();
  });

  tearDown(() async => racine.delete(recursive: true));

  group('lire une partie', () {
    test('RomM muet et rien sur l\'appareil : une erreur, pas « aucune '
        'partie »', () async {
      romm.coupe = true;
      await expectLater(
        ouvrir().getSave(cle),
        throwsA(isA<RommException>()),
      );
    });

    test('une page d\'erreur rendue en 200 n\'est pas « aucune partie »',
        () async {
      romm.pageDErreur = '<html>maintenance</html>';
      await expectLater(
        ouvrir().getSave(cle),
        throwsA(isA<RommException>()),
      );
    });

    test('RomM répond sans partie : aucune partie', () async {
      expect(await ouvrir().getSave(cle), isNull);
    });

    test('RomM muet : la dernière partie lue ici reprend', () async {
      romm.ranger(nom, [1], ilYA(const Duration(hours: 1)));
      expect(await ouvrir().getSave(cle), [1]);
      romm.coupe = true;
      expect(await ouvrir().getSave(cle), [1]);
    });

    test('la même version n\'est téléchargée qu\'une fois', () async {
      romm.ranger(nom, [1], ilYA(const Duration(hours: 1)));
      expect(await ouvrir().getSave(cle), [1]);
      expect(await ouvrir().getSave(cle), [1]);
      expect(romm.appels.where((a) => a.endsWith('/content')), hasLength(1));
      // Une version neuve, elle, est relue.
      romm.ranger(nom, [2], ilYA(const Duration(minutes: 5)));
      expect(await ouvrir().getSave(cle), [2]);
    });
  });

  group('RomM coupé en quittant le jeu', () {
    Future<void> jouerPuisQuitterSansRomm() async {
      romm.ranger(nom, [1], ilYA(const Duration(days: 2)));
      final api = ouvrir();
      expect(await api.getSave(cle), [1]);
      romm.coupe = true;
      // Enregistrée quand même : on peut quitter, et c'est dit une fois.
      await api.putSave(cle, [2]);
      expect(RommGamesApi.lastSaveKeptHere, isTrue);
      expect(RommGamesApi.takeKeptNotice(), rommSaveKeptMessage);
      expect(RommGamesApi.takeKeptNotice(), isNull);
      // RomM muet : le jeu reste ici, il ne pourrait pas être repris.
      expect(
        shouldForgetServerGameFile(isLocalGame: false, progressOnServer: true),
        isFalse,
      );
      romm.coupe = false;
      expect(romm.parties[nom]!.contenu, [1]);
    }

    test('le lancement suivant reprend la partie d\'ici, et RomM la reçoit',
        () async {
      await jouerPuisQuitterSansRomm();
      expect(await ouvrir().getSave(cle), [2]);
      await attendre(() => romm.parties[nom]!.contenu.first == 2);
      // Attend la fin de cet envoi, qui note encore que RomM l'a reçue.
      await ouvrir().sendPendingSaves();
      // Rien n'a été mis de côté : personne d'autre n'a joué.
      expect(romm.parties.containsKey(autre), isFalse);
    });

    test('elle repart aussi sans rouvrir le jeu', () async {
      await jouerPuisQuitterSansRomm();
      expect(RommGamesApi.savesWaiting, isTrue);
      await ouvrir().sendPendingSaves();
      expect(romm.parties[nom]!.contenu, [2]);
      expect(RommGamesApi.savesWaiting, isFalse);
      expect(RommGamesApi.lastSaveKeptHere, isFalse);
      // Une seule fois.
      romm.appels.clear();
      await ouvrir().sendPendingSaves();
      expect(romm.appels, isEmpty);
    });

    test('une partie refusée (jeu retiré de RomM) ne retient pas les autres',
        () async {
      await jouerPuisQuitterSansRomm();
      final api = ouvrir();
      romm.coupe = true;
      for (final jeu in ['lr-snes-7', 'lr-snes-77', 'lr-snes-777']) {
        await api.putSave(jeu, [9]);
      }
      romm.coupe = false;
      romm.jeuRetire = 77;
      await ouvrir().sendPendingSaves();
      expect(
        romm.parties.keys,
        unorderedEquals([
          nom,
          'lr-snes-7--jon1.state',
          'lr-snes-777--jon1.state',
        ]),
      );
    });

    test('rejouée depuis sur un autre appareil : la plus récente passe '
        'devant, la nôtre reste à côté dans RomM', () async {
      await jouerPuisQuitterSansRomm();
      romm.ranger(nom, [3], DateTime.now().toUtc().add(const Duration(hours: 1)));
      expect(await ouvrir().getSave(cle), [3]);
      expect(romm.parties[nom]!.contenu, [3]);
      expect(romm.parties[autre]!.contenu, [2]);
    });

    test('le renvoi tardif n\'écrase pas non plus une partie plus récente',
        () async {
      await jouerPuisQuitterSansRomm();
      romm.ranger(nom, [3], DateTime.now().toUtc().add(const Duration(hours: 1)));
      await ouvrir().sendPendingSaves();
      expect(romm.parties[nom]!.contenu, [3]);
      expect(romm.parties[autre]!.contenu, [2]);
    });
  });

  test('RomM coupé au lancement : la partie d\'un autre appareil, jamais lue '
      'ici, est mise de côté au lieu d\'être écrasée', () async {
    romm.ranger(nom, [1], ilYA(const Duration(days: 2)));
    expect(await ouvrir().getSave(cle), [1]);
    romm.ranger(nom, [3], ilYA(const Duration(hours: 1)));
    romm.coupe = true;
    final api = ouvrir();
    expect(await api.getSave(cle), [1]);
    romm.coupe = false;
    await api.putSave(cle, [4]);
    expect(romm.parties[nom]!.contenu, [4]);
    expect(romm.parties[autre]!.contenu, [3]);
  });

  test('d\'habitude : une partie, un seul fichier dans RomM', () async {
    final api = ouvrir();
    expect(await api.getSave(cle), isNull);
    await api.putSave(cle, [1]);
    await api.putSave(cle, [2]);
    expect(await api.getSave(cle), [2]);
    await api.putSave(cle, [3]);
    expect(romm.parties.keys, [nom]);
    expect(romm.parties[nom]!.contenu, [3]);
  });

  test('les réglages des émulateurs restent sur l\'appareil', () async {
    final api = ouvrir();
    await api.putSave('reglages', [7], kind: 'settings');
    expect(await api.getSave('reglages', kind: 'settings'), [7]);
    expect(romm.appels, isEmpty);
  });

  test('deux dates à moins d\'une seconde sont la même version', () {
    expect(
      sameRommVersion('2026-12-23T10:00:00.700000Z', '2026-12-23T10:00:01Z'),
      isTrue,
    );
    expect(
      sameRommVersion('2026-12-23T10:00:00Z', '2026-12-23T10:00:05Z'),
      isFalse,
    );
    expect(sameRommVersion('', '2026-12-23T10:00:00Z'), isFalse);
  });
}
