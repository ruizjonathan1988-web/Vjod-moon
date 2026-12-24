// Les parties des jeux RomM : une coupure au mauvais moment ne doit jamais
// faire perdre une partie, ni ici ni sur un autre appareil.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/playback/local_game_launch.dart';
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

  /// Ma TV répond à sa place : 502 quand RomM se tait, 413 s'il refuse.
  int? codeMaTv;

  /// RomM bute sur ce jeu-là (500).
  int? jeuEnErreur;

  /// L'envoi est rangé, mais la réponse n'arrive jamais.
  bool reponsePerdue = false;

  /// Un envoi met ce temps à arriver.
  Duration envoiLent = Duration.zero;

  /// Un envoi commencé maintenant n'est rangé qu'une fois ceci terminé.
  Future<void>? barriere;

  /// La prochaine liste, ou le prochain contenu, n'arrive qu'une fois ceci
  /// terminé. Les suivants ne traînent pas.
  Future<void>? listeEnRetard, contenuEnRetard;
  final Map<String, _Partie> parties = {};
  final List<String> appels = [];

  /// Tout ce qui a été envoyé, dans l'ordre.
  final List<(String, List<int>)> envois = [];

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
    final code = codeMaTv;
    if (code != null) {
      return ResponseBody.fromString('{"error":"romm ne répond pas"}', code);
    }
    if (options.uri.queryParameters['rom_id'] == '$jeuEnErreur') {
      return ResponseBody.fromString('oups', 500);
    }
    final page = pageDErreur;
    if (page != null) return ResponseBody.fromString(page, 200);

    if (options.uri.queryParameters['rom_id'] == '$jeuRetire') {
      return ResponseBody.fromString('{"detail":"Not found"}', 404);
    }
    if (options.method == 'POST') {
      final retenu = barriere;
      final brut = <int>[];
      await for (final bloc in requestStream!) {
        brut.addAll(bloc);
      }
      // Une seule pièce : son contenu va de la ligne vide à la fin.
      final texte = latin1.decode(brut);
      final nom = RegExp('filename="([^"]+)"').firstMatch(texte)!.group(1)!;
      final debut = texte.indexOf('\r\n\r\n') + 4;
      final fin = texte.lastIndexOf('\r\n--');
      if (envoiLent > Duration.zero) await Future<void>.delayed(envoiLent);
      await retenu;
      ranger(nom, brut.sublist(debut, fin), DateTime.now().toUtc());
      envois.add((nom, parties[nom]!.contenu));
      if (reponsePerdue) {
        throw DioException.connectionError(
          requestOptions: options,
          reason: 'réponse perdue',
        );
      }
      return ResponseBody.fromString(
        jsonEncode({'updated_at': parties[nom]!.le.toIso8601String()}),
        200,
      );
    }
    final contenu = RegExp(r'/states/(\d+)/content$').firstMatch(chemin);
    if (contenu != null) {
      final id = int.parse(contenu.group(1)!);
      final octets = parties.values.firstWhere((p) => p.id == id).contenu;
      final retard = contenuEnRetard;
      contenuEnRetard = null;
      await retard;
      return ResponseBody.fromBytes(octets, 200);
    }
    final liste = jsonEncode([
      for (final MapEntry(key: nom, value: partie) in parties.entries)
        {
          'id': partie.id,
          'file_name': nom,
          // Comme sa base : à la seconde.
          'updated_at': '${partie.le.toIso8601String().substring(0, 19)}Z',
        },
    ]);
    final retard = listeEnRetard;
    listeEnRetard = null;
    await retard;
    return ResponseBody.fromString(liste, 200);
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
  RommGamesApi ouvrir({bool web = false}) => RommGamesApi(
    'https://h/romm',
    'rmm_jeton',
    dio: Dio()..httpClientAdapter = romm,
    owner: () => 'Jon-1',
    keepsCopies: !web,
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
    RommGamesApi.takeResumeNotice('42');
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

    group('le renvoi tardif croise la reprise du jeu', () {
      /// On reprend la partie de l'autre appareil, on joue, on sauvegarde.
      Future<void> rejouer(List<int>? reprise) async {
        expect(reprise, [3]);
        expect(RommGamesApi.takeResumeNotice('42'), rommAsideOursMessage);
        await ouvrir().putSave(cle, [4]);
        expect(romm.parties[nom]!.contenu, [4]);
        expect(romm.parties[autre]!.contenu, [2]);
        // Et ce n'est dit qu'une fois.
        expect(await ouvrir().getSave(cle), [4]);
        expect(RommGamesApi.takeResumeNotice('42'), isNull);
      }

      setUp(() async {
        await jouerPuisQuitterSansRomm();
        romm.ranger(
          nom,
          [3],
          DateTime.now().toUtc().add(const Duration(hours: 1)),
        );
        romm.appels.clear();
      });

      test('fini avant elle : la nôtre reste à côté, et c\'est dit', () async {
        final lecture = Completer<void>();
        romm.listeEnRetard = lecture.future;
        final reprise = ouvrir().getSave(cle);
        await attendre(() => romm.appels.isNotEmpty);
        await ouvrir().sendPendingSaves();
        expect(romm.parties[autre]!.contenu, [2]);
        lecture.complete();
        await rejouer(await reprise);
      });

      test('fini après elle : la nôtre reste à côté, et c\'est dit', () async {
        final envoi = Completer<void>();
        romm.barriere = envoi.future;
        final renvoi = ouvrir().sendPendingSaves();
        await attendre(() => romm.appels.any((a) => a.startsWith('POST')));
        romm.barriere = null;
        final reprise = await ouvrir().getSave(cle);
        envoi.complete();
        await renvoi;
        await rejouer(reprise);
      });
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

  group('RomM derrière Ma TV, qui répond 502 quand il se tait', () {
    test('en quittant, puis au premier renvoi, puis de retour : la partie '
        'part', () async {
      romm.ranger(nom, [1], ilYA(const Duration(days: 2)));
      final api = ouvrir();
      expect(await api.getSave(cle), [1]);
      romm.codeMaTv = 502;
      await api.putSave(cle, [2]);
      expect(RommGamesApi.takeKeptNotice(), rommSaveKeptMessage);
      // L'Accueil relit RomM pendant la panne.
      await api.sendPendingSaves();
      expect(RommGamesApi.savesWaiting, isTrue);
      romm.codeMaTv = null;
      await api.sendPendingSaves();
      expect(romm.parties[nom]!.contenu, [2]);
      expect(RommGamesApi.savesWaiting, isFalse);
      expect(romm.parties.containsKey(autre), isFalse);
      expect(await api.getSave(cle), [2]);
      expect(RommGamesApi.takeResumeNotice('42'), isNull);
    });

    test('clé refusée un moment, ou trop de demandes : elle repart aussi',
        () async {
      for (final code in [401, 403, 429, 503, 504]) {
        romm.codeMaTv = code;
        final api = ouvrir();
        await api.putSave(cle, [code % 256]);
        await api.sendPendingSaves();
        expect(RommGamesApi.savesWaiting, isTrue, reason: '$code');
        romm.codeMaTv = null;
        await api.sendPendingSaves();
        expect(romm.parties[nom]!.contenu, [code % 256], reason: '$code');
      }
    });

    test('RomM bute sur un jeu : les autres partent, lui réessaiera',
        () async {
      romm.codeMaTv = 502;
      final api = ouvrir();
      for (final jeu in ['lr-snes-7', 'lr-snes-77', 'lr-snes-777']) {
        await api.putSave(jeu, [9]);
      }
      romm
        ..codeMaTv = null
        ..jeuEnErreur = 77;
      await api.sendPendingSaves();
      expect(romm.parties, hasLength(2));
      expect(RommGamesApi.savesWaiting, isTrue);
      romm.jeuEnErreur = null;
      await api.sendPendingSaves();
      expect(romm.parties, hasLength(3));
      expect(RommGamesApi.savesWaiting, isFalse);
    });

    test('clé refusée : la vraie raison est dite, pas une panne qui passera',
        () async {
      romm.ranger(nom, [1], ilYA(const Duration(days: 2)));
      expect(await ouvrir().getSave(cle), [1]);
      for (final code in [401, 403]) {
        romm.codeMaTv = code;
        final api = ouvrir();
        expect(await api.getSave(cle), isNotNull);
        final reprise = RommGamesApi.takeResumeNotice('42');
        expect(reprise, contains('RomM refuse la clé de cet appareil'));
        expect(isRommOldCopyMessage(reprise), isTrue);
        await api.putSave(cle, [2]);
        final gardee = RommGamesApi.takeKeptNotice();
        expect(gardee, contains('quand RomM sera rebranché'));
        expect(gardee, isNot(contains('toute seule')));
        await expectLater(
          api.getSystems('romm'),
          throwsA(
            isA<RommException>()
                .having((e) => e.status, 'code', code)
                .having((e) => e.message, 'message', contains('rebranche-le')),
          ),
        );
        // Rebranché : la partie part comme promis.
        romm.codeMaTv = null;
        await ouvrir().sendPendingSaves();
        expect(romm.parties[nom]!.contenu, [2]);
        expect(await api.getSave(cle), [2]);
        RommGamesApi.takeResumeNotice('42');
      }
    });

    test('RomM dit non (trop gros) : pas de fausse promesse', () async {
      romm.codeMaTv = 413;
      await ouvrir().putSave(cle, [2]);
      expect(RommGamesApi.takeKeptNotice(), rommSaveRefusedMessage);
    });
  });

  group('ce que la personne doit savoir en reprenant', () {
    test('rejouée ailleurs depuis : c\'est dit, une seule fois', () async {
      romm.ranger(nom, [1], ilYA(const Duration(days: 2)));
      final tele = ouvrir();
      expect(await tele.getSave(cle), [1]);
      romm.codeMaTv = 502;
      await tele.putSave(cle, [2]);
      romm.codeMaTv = null;
      romm.ranger(nom, [3], DateTime.now().toUtc().add(const Duration(hours: 1)));
      expect(await ouvrir().getSave(cle), [3]);
      expect(romm.parties[autre]!.contenu, [2]);
      expect(RommGamesApi.takeResumeNotice('42'), rommAsideOursMessage);
      expect(RommGamesApi.takeResumeNotice('42'), isNull);
      expect(await ouvrir().getSave(cle), [3]);
      expect(RommGamesApi.takeResumeNotice('42'), isNull);
    });

    test('rangée à côté par le renvoi tardif : dit quand le jeu se rouvre',
        () async {
      romm.codeMaTv = 502;
      await ouvrir().putSave(cle, [2]);
      romm.codeMaTv = null;
      romm.ranger(nom, [3], DateTime.now().toUtc().add(const Duration(hours: 1)));
      await ouvrir().sendPendingSaves();
      // Rien sur la fiche d'un autre jeu.
      expect(RommGamesApi.takeResumeNotice('7'), isNull);
      expect(await ouvrir().getSave(cle), [3]);
      expect(RommGamesApi.takeResumeNotice('42'), rommAsideOursMessage);
    });

    test('RomM muet : la copie d\'ici reprend, et l\'autre partie est '
        'rangée à côté, tout est dit', () async {
      romm.ranger(nom, [1], ilYA(const Duration(days: 2)));
      expect(await ouvrir().getSave(cle), [1]);
      romm.ranger(nom, [3], ilYA(const Duration(hours: 1)));
      romm.codeMaTv = 502;
      final api = ouvrir();
      expect(await api.getSave(cle), [1]);
      expect(RommGamesApi.takeResumeNotice('42'), rommOldCopyMessage);
      romm.codeMaTv = null;
      await api.putSave(cle, [4]);
      expect(romm.parties[autre]!.contenu, [3]);
      expect(await api.getSave(cle), [4]);
      expect(RommGamesApi.takeResumeNotice('42'), rommAsideTheirsMessage);
    });

    test('RomM revenu avant qu\'on l\'ait dit : plus rien à dire', () async {
      romm.ranger(nom, [1], ilYA(const Duration(days: 2)));
      expect(await ouvrir().getSave(cle), [1]);
      romm.coupe = true;
      expect(await ouvrir().getSave(cle), [1]);
      romm.coupe = false;
      expect(await ouvrir().getSave(cle), [1]);
      expect(RommGamesApi.takeResumeNotice('42'), isNull);
    });
  });

  group('l\'appli fermée pendant l\'envoi', () {
    test('RomM l\'avait reçue : elle n\'est pas prise pour celle d\'un autre '
        'appareil', () async {
      romm.ranger(nom, [1], ilYA(const Duration(days: 2)));
      expect(await ouvrir().getSave(cle), [1]);
      romm.reponsePerdue = true;
      await ouvrir().putSave(cle, [2]);
      expect(romm.parties[nom]!.contenu, [2]);
      romm.reponsePerdue = false;
      expect(await ouvrir().getSave(cle), [2]);
      await ouvrir().sendPendingSaves();
      expect(romm.parties.containsKey(autre), isFalse);
      expect(RommGamesApi.takeResumeNotice('42'), isNull);
      // Et la suivante la remplace normalement.
      await ouvrir().putSave(cle, [3]);
      expect(romm.parties[nom]!.contenu, [3]);
      expect(romm.parties.containsKey(autre), isFalse);
    });

    test('RomM ne l\'avait pas reçue : elle repart à l\'ouverture', () async {
      romm.ranger(nom, [1], ilYA(const Duration(days: 2)));
      expect(await ouvrir().getSave(cle), [1]);
      RommGamesApi.sendPatience = const Duration(milliseconds: 20);
      addTearDown(
        () => RommGamesApi.sendPatience = const Duration(seconds: 20),
      );
      // L'envoi est en route quand l'appli rend la main.
      final arrivee = Completer<void>();
      romm.barriere = arrivee.future;
      await ouvrir().putSave(cle, [2]);
      expect(RommGamesApi.takeKeptNotice(), rommSaveKeptMessage);
      expect(romm.parties[nom]!.contenu, [1]);
      romm.coupe = true;
      expect(await ouvrir().getSave(cle), [2]);
      romm.coupe = false;
      romm.barriere = null;
      arrivee.complete();
      await ouvrir().sendPendingSaves();
      expect(romm.parties[nom]!.contenu, [2]);
      expect(romm.parties.containsKey(autre), isFalse);
    });

    test('RomM l\'a rangée après la partie suivante d\'ici : la suivante '
        'reprend', () async {
      romm.ranger(nom, [1], ilYA(const Duration(days: 2)));
      expect(await ouvrir().getSave(cle), [1]);
      romm.reponsePerdue = true;
      await ouvrir().putSave(cle, [2]);
      romm.reponsePerdue = false;
      romm.coupe = true;
      await ouvrir().putSave(cle, [3]);
      romm.coupe = false;
      romm.ranger(
        nom,
        [2],
        DateTime.now().toUtc().add(const Duration(minutes: 1)),
      );
      expect(await ouvrir().getSave(cle), [3]);
      await ouvrir().sendPendingSaves();
      expect(romm.parties[nom]!.contenu, [3]);
      expect(romm.parties.containsKey(autre), isFalse);
      expect(RommGamesApi.takeResumeNotice('42'), isNull);
    });
  });

  group('« Charger » traîne, on reprend et on sauvegarde', () {
    test('la partie lue dans RomM ne remplace pas celle qu\'on vient de '
        'sauvegarder', () async {
      romm.ranger(nom, [1], ilYA(const Duration(days: 2)));
      final api = ouvrir();
      expect(await api.getSave(cle), [1]);
      romm.ranger(nom, [2], ilYA(const Duration(hours: 1)));
      romm.appels.clear();
      final lecture = Completer<void>();
      romm.contenuEnRetard = lecture.future;
      final charge = api.getSave(cle);
      await attendre(() => romm.appels.any((a) => a.endsWith('/content')));

      final arrivee = Completer<void>();
      romm.barriere = arrivee.future;
      final sauvegarde = api.putSave(cle, [3]);
      await attendre(() => romm.appels.any((a) => a.startsWith('POST')));
      lecture.complete();
      await charge;
      arrivee.complete();
      await sauvegarde;

      expect(await ouvrir().getSave(cle), [3]);
      expect(romm.parties[nom]!.contenu, [3]);
      // Celle de l'autre appareil reste à côté.
      expect(romm.parties[autre]!.contenu, [2]);
    });

    test('la vieille partie d\'ici ne repart pas derrière la neuve', () async {
      romm.ranger(nom, [1], ilYA(const Duration(days: 2)));
      final api = ouvrir();
      expect(await api.getSave(cle), [1]);
      romm.coupe = true;
      await api.putSave(cle, [2]);
      romm.coupe = false;
      romm.appels.clear();
      final reponse = Completer<void>();
      romm.listeEnRetard = reponse.future;
      final charge = api.getSave(cle);
      await attendre(() => romm.appels.isNotEmpty);

      await api.putSave(cle, [3]);
      reponse.complete();
      await charge;
      // Passe après tout ce que « Charger » aurait encore envoyé.
      await api.putSave(cle, [4]);
      expect([for (final (_, partie) in romm.envois) partie], [
        [3],
        [4],
      ]);
      expect(romm.envois.map((e) => e.$1), everyElement(nom));
    });

    test('tout à la fois, trente fois : la dernière partie est partout',
        () async {
      final api = ouvrir();
      for (var i = 1; i <= 30; i++) {
        await Future.wait([
          api.getSave(cle),
          api.putSave(cle, [i]),
          api.sendPendingSaves(),
          api.getSave(cle),
        ]);
        expect(romm.parties[nom]!.contenu, [i]);
        expect(await api.getSave(cle), [i]);
      }
      expect(romm.parties.keys, [nom]);
    });
  });

  group('dans un navigateur, sans copie sur l\'appareil', () {
    setUp(() {
      RommGamesApi.sendPatience = const Duration(milliseconds: 20);
    });
    tearDown(() {
      RommGamesApi.sendPatience = const Duration(seconds: 20);
    });

    test('un envoi long est attendu jusqu\'au bout', () async {
      romm.envoiLent = const Duration(milliseconds: 200);
      final api = ouvrir(web: true);
      expect(await api.getSave(cle), isNull);
      await api.putSave(cle, [5]);
      expect(romm.parties[nom]!.contenu, [5]);
      expect(await api.getSave(cle), [5]);
    });

    test('RomM muet : une erreur, la partie n\'est nulle part', () async {
      romm.codeMaTv = 502;
      await expectLater(
        ouvrir(web: true).putSave(cle, [5]),
        throwsA(isA<RommException>()),
      );
    });

    test('un envoi refait n\'est pas pris pour la partie d\'un autre',
        () async {
      final api = ouvrir(web: true);
      romm.reponsePerdue = true;
      await expectLater(api.putSave(cle, [5]), throwsA(isA<RommException>()));
      romm.reponsePerdue = false;
      await api.putSave(cle, [6]);
      expect(romm.parties[nom]!.contenu, [6]);
      expect(romm.parties.containsKey(autre), isFalse);
    });

    test('la liaison meurt en plein envoi : dit au bout d\'une minute', () {
      fakeAsync((async) {
        romm.barriere = Completer<void>().future;
        Object? erreur;
        unawaited(
          ouvrir(web: true).putSave('lr-snes-43', [5]).catchError((Object e) {
            erreur = e;
          }),
        );
        async.elapse(const Duration(seconds: 55));
        expect(erreur, isNull);
        async.elapse(const Duration(seconds: 10));
        expect(erreur, isA<RommException>());
      });
    });
  });

  test('appareil plein : la partie envoyée à RomM reprend, pas la vieille '
      'copie d\'ici', () async {
    final api = ouvrir();
    await api.putSave(cle, [1]);
    // Un dossier à la place du fichier provisoire : la copie ne s'écrit plus.
    final copie = File(
      localGameSaveFilePath(
        (await RommGamesApi.deviceSaves())!.saveDirPath,
        '$cle--jon1',
      ),
    );
    expect(await copie.readAsBytes(), [1]);
    final bouchon = Directory('${copie.path}.tmp');
    await bouchon.create();
    await api.putSave(cle, [2]);
    expect(romm.parties[nom]!.contenu, [2]);
    expect(await copie.readAsBytes(), [1]);
    await bouchon.delete();
    await ouvrir().sendPendingSaves();
    expect(await ouvrir().getSave(cle), [2]);
    expect(romm.parties[nom]!.contenu, [2]);
    expect(romm.parties.containsKey(autre), isFalse);
  });

  test('appareil plein pendant un envoi : la dernière partie reprend, quel que '
      'soit le moment où cet envoi finit', () async {
    for (final (i, attente) in [50, 0, 1, 4].indexed) {
      final jeu = 'lr-snes-${50 + i}';
      final api = ouvrir();
      final copie = File(
        localGameSaveFilePath(
          (await RommGamesApi.deviceSaves())!.saveDirPath,
          '$jeu--jon1',
        ),
      );
      final barriere = Completer<void>();
      romm.barriere = barriere.future;
      final premier = api.putSave(jeu, [1]);
      while (!copie.existsSync()) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      // Un dossier à la place du fichier provisoire : la copie ne s'écrit plus.
      final bouchon = Directory('${copie.path}.tmp');
      await bouchon.create();
      final second = api.putSave(jeu, [2]);
      if (attente > 0) {
        await Future<void>.delayed(Duration(milliseconds: attente));
      }
      barriere.complete();
      await Future.wait([premier, second]);
      await bouchon.delete();

      expect(await copie.readAsBytes(), [1], reason: '$attente ms');
      await ouvrir().sendPendingSaves();
      expect(await ouvrir().getSave(jeu), [2], reason: '$attente ms');
      expect(romm.parties['$jeu--jon1.state']!.contenu, [2]);
      expect(romm.parties.containsKey('$jeu--jon1--autre.state'), isFalse);
    }
  });

  group('appareil plein : une partie ou sa note ne s\'écrit plus', () {
    /// La partie ([kind] « state ») ou sa note (« romm ») sur l'appareil.
    Future<File> fichier(String kind) async => File(
      localGameSaveFilePath(
        (await RommGamesApi.deviceSaves())!.saveDirPath,
        '$cle--jon1',
        kind: kind,
      ),
    );

    // Un dossier à la place du fichier provisoire : il ne s'écrit plus.
    Future<Directory> boucher(String kind) async =>
        Directory('${(await fichier(kind)).path}.tmp').create();

    Future<RommSaveNote> noteEcrite() async =>
        RommSaveNote.decode(await (await fichier('romm')).readAsString());

    test('plein pendant l\'envoi : ni fausse alerte, ni partie « à envoyer » '
        'pour toujours', () async {
      final api = ouvrir();
      await api.putSave(cle, [1]);
      romm.appels.clear();
      final arrivee = Completer<void>();
      romm.barriere = arrivee.future;
      final envoi = api.putSave(cle, [2]);
      await attendre(() => romm.appels.any((a) => a.startsWith('POST')));
      final bouchon = await boucher('romm');
      arrivee.complete();
      await envoi;
      expect(romm.parties[nom]!.contenu, [2]);
      expect(RommGamesApi.lastSaveKeptHere, isFalse);
      expect(RommGamesApi.takeKeptNotice(), isNull);
      expect((await noteEcrite()).pending, isTrue);

      // Toujours plein : rien n'est renvoyé pour autant.
      romm.appels.clear();
      await ouvrir().sendPendingSaves();
      expect(romm.appels, isEmpty);
      expect(RommGamesApi.savesWaiting, isTrue);

      // De la place : la note se met à jour, sans rien renvoyer.
      await bouchon.delete();
      await ouvrir().sendPendingSaves();
      expect(romm.appels, isEmpty);
      expect(RommGamesApi.savesWaiting, isFalse);
      expect((await noteEcrite()).pending, isFalse);
      expect(await ouvrir().getSave(cle), [2]);
      expect(romm.parties.containsKey(autre), isFalse);
    });

    test('plein dès le départ : la partie partie dans RomM n\'est pas dite '
        'perdue, et c\'est elle qui reprend', () async {
      final api = ouvrir();
      await api.putSave(cle, [1]);
      final bouchons = [await boucher('romm'), await boucher('state')];
      await api.putSave(cle, [2]);
      expect(romm.parties[nom]!.contenu, [2]);
      expect(await ouvrir().getSave(cle), [2]);

      for (final bouchon in bouchons) {
        await bouchon.delete();
      }
      await ouvrir().sendPendingSaves();
      expect((await noteEcrite()).copyBehind, isTrue);
      expect(await ouvrir().getSave(cle), [2]);
      expect(await (await fichier('state')).readAsBytes(), [2]);
      expect(romm.parties[nom]!.contenu, [2]);
      expect(romm.parties.containsKey(autre), isFalse);
    });

    test('plein en rouvrant la partie d\'un autre appareil : celle d\'ici, mise '
        'à côté, y reste', () async {
      await ouvrir().putSave(cle, [1]);
      romm.coupe = true;
      await ouvrir().putSave(cle, [2]);
      romm.coupe = false;
      romm.ranger(
        nom,
        [3],
        DateTime.now().toUtc().add(const Duration(hours: 1)),
      );
      await boucher('state');
      final envoi = Completer<void>();
      romm.appels.clear();
      romm.barriere = envoi.future;
      final renvoi = ouvrir().sendPendingSaves();
      await attendre(() => romm.appels.any((a) => a.startsWith('POST')));
      romm.barriere = null;
      expect(await ouvrir().getSave(cle), [3]);
      envoi.complete();
      await renvoi;

      // La copie d'ici est toujours [2] : ce n'est pas elle qui reprend.
      expect(await ouvrir().getSave(cle), [3]);
      await ouvrir().putSave(cle, [4]);
      expect(romm.parties[nom]!.contenu, [4]);
      expect(romm.parties[autre]!.contenu, [2]);
    });

    test('plein, puis RomM muet en rouvrant : la dernière partie, qui n\'est '
        'que dans RomM, n\'est pas écrasée', () async {
      await ouvrir().putSave(cle, [1]);
      final bouchon = await boucher('state');
      await ouvrir().putSave(cle, [2]);
      await bouchon.delete();
      romm.coupe = true;
      expect(await ouvrir().getSave(cle), [1]);
      expect(RommGamesApi.takeResumeNotice('42'), rommOldCopyMessage);
      romm.coupe = false;
      await ouvrir().putSave(cle, [3]);
      expect(romm.parties[nom]!.contenu, [3]);
      expect(romm.parties[autre]!.contenu, [2]);
      expect(await ouvrir().getSave(cle), [3]);
      expect(RommGamesApi.takeResumeNotice('42'), rommAsideTheirsMessage);
    });
  });

  for (final (i, (ou, web: web, plein: plein)) in const [
    ('navigateur', web: true, plein: false),
    ('appareil plein', web: false, plein: true),
    ('appareil avec de la place', web: false, plein: false),
  ].indexed) {
    group('$ou :', () {
      final jeu = 'lr-snes-${60 + i}';
      final rangee = '$jeu--jon1.state';
      final aCote = '$jeu--jon1--autre.state';

      /// Dès maintenant, l'appareil n'a plus de place pour la partie.
      Future<void> remplir() async {
        if (!plein) return;
        final dossier = (await RommGamesApi.deviceSaves())!.saveDirPath;
        await Directory(
          '${localGameSaveFilePath(dossier, '$jeu--jon1')}.tmp',
        ).create(recursive: true);
      }

      if (web || plein) {
        test('RomM se tait au lancement, la fiche avait lu la partie : la '
            'première sauvegarde la met à côté', () async {
          await remplir();
          final api = ouvrir(web: web);
          romm.ranger(rangee, [1], ilYA(const Duration(hours: 1)));
          expect(await api.getSave(jeu), [1]);
          romm.coupe = true;
          await expectLater(api.getSave(jeu), throwsA(isA<RommException>()));
          await api.notTaken(jeu, unread: true);
          romm.coupe = false;
          await api.putSave(jeu, [2]);
          expect(romm.parties[rangee]!.contenu, [2]);
          expect(romm.parties[aCote]!.contenu, [1]);
          expect(await api.getSave(jeu), [2]);
          expect(
            RommGamesApi.takeResumeNotice('${60 + i}'),
            rommAsideTheirsMessage,
          );
        });
      }

      test('« Charger » lit la partie d\'un autre appareil, sans que le jeu la '
          'prenne : la sauvegarde suivante la met à côté', () async {
        final api = ouvrir(web: web);
        romm.ranger(rangee, [1], ilYA(const Duration(days: 2)));
        expect(await api.getSave(jeu), [1]);
        await remplir();
        romm.ranger(rangee, [2], ilYA(const Duration(hours: 1)));
        expect(await api.getSave(jeu), [2]);
        await api.notTaken(jeu);
        await api.putSave(jeu, [3]);
        expect(romm.parties[rangee]!.contenu, [3]);
        expect(romm.parties[aCote]!.contenu, [2]);
        expect(await api.getSave(jeu), [3]);
      });

      test('« Charger » relit celle d\'ici, sans que le jeu la prenne : rien à '
          'mettre à côté', () async {
        final api = ouvrir(web: web);
        await remplir();
        await api.putSave(jeu, [1]);
        expect(await api.getSave(jeu), [1]);
        await api.notTaken(jeu);
        await api.putSave(jeu, [2]);
        expect(await api.getSave(jeu), [2]);
        expect(romm.parties.keys, [rangee]);
      });

      test('jeu rouvert avant la fin de l\'envoi : la partie qui part reprend',
          () async {
        final api = ouvrir(web: web);
        romm.ranger(rangee, [1], ilYA(const Duration(hours: 1)));
        expect(await api.getSave(jeu), [1]);
        await remplir();
        final arrivee = Completer<void>();
        romm.barriere = arrivee.future;
        romm.appels.clear();
        final envoi = api.putSave(jeu, [2]);
        await attendre(() => romm.appels.any((a) => a.startsWith('POST')));
        expect(await api.getSave(jeu), [2]);
        arrivee.complete();
        await envoi;
        expect(await api.getSave(jeu), [2]);
        expect(romm.parties.keys, [rangee]);
      });

      test('« Charger » commencé avant la sauvegarde : c\'est elle qu\'il rend',
          () async {
        final api = ouvrir(web: web);
        romm.ranger(rangee, [1], ilYA(const Duration(days: 2)));
        expect(await api.getSave(jeu), [1]);
        await remplir();
        romm.ranger(rangee, [2], ilYA(const Duration(hours: 1)));
        final lecture = Completer<void>();
        romm.contenuEnRetard = lecture.future;
        romm.appels.clear();
        final charge = api.getSave(jeu);
        await attendre(() => romm.appels.any((a) => a.endsWith('/content')));
        final arrivee = Completer<void>();
        romm.barriere = arrivee.future;
        final envoi = api.putSave(jeu, [3]);
        await attendre(() => romm.appels.any((a) => a.startsWith('POST')));
        lecture.complete();
        expect(await charge, [3]);
        arrivee.complete();
        await envoi;
        expect(romm.parties[rangee]!.contenu, [3]);
        expect(romm.parties[aCote]!.contenu, [2]);
      });
    });
  }

  test('une liste coupée en route n\'est pas « aucune partie »', () async {
    romm.pageDErreur = '[{"id": 1, "file_name": "lr-sn';
    await expectLater(ouvrir().getSave(cle), throwsA(isA<RommException>()));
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

  test('la note garde les parties sans réponse, et une ancienne note se lit '
      'toujours', () {
    const note = RommSaveNote(key: cle, pendingSince: 'x', unanswered: ['a']);
    expect(RommSaveNote.decode(note.encode()).unanswered, ['a']);
    expect(note.copyWith(aside: RommSaveNote.asideOurs).unanswered, ['a']);
    final ancienne = RommSaveNote.decode(
      '{"cle":"$cle","qui":"","vu":"v","a_envoyer":"x"}',
    );
    expect(ancienne.pending, isTrue);
    expect(ancienne.unanswered, isEmpty);
    expect(RommSaveNote.decode('{"sans_reponse":3}').unanswered, isEmpty);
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
