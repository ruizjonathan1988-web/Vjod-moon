// RomM branché par Ma TV : muet au premier appel, il reste branché et ça se
// dit. Avant, tous ses jeux disparaissaient sans un mot.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/widgets/games/vjod_game_shelves.dart';
import 'package:moonfin/util/games/game_lists.dart';
import 'package:moonfin/util/games/romm.dart';
import 'package:moonfin/util/games/romm_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late HttpServer maTv;
  late int code;
  var demandes = 0;

  setUp(() async {
    SharedPreferences.setMockInitialValues(const {});
    GameLists.clear();
    RommStore.forgetMaTvProbe();
    // Les parties en attente ne sont pas l'affaire de ces tests.
    RommGamesApi.savesWaiting = false;
    code = 200;
    demandes = 0;
    maTv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    maTv.listen((req) async {
      demandes++;
      req.response.statusCode = code;
      req.response.write(
        code != 200
            ? '{"error":"…"}'
            : req.uri.path.endsWith('/platforms')
            ? jsonEncode([
                {
                  'id': 1,
                  'name': 'Super Nintendo',
                  'fs_slug': 'snes',
                  'rom_count': 0,
                },
              ])
            : '{"items": [], "total": 0}',
      );
      await req.response.close();
    });
    RommStore.relayOf = (service) => (
      url: 'http://127.0.0.1:${maTv.port}/tv/api/svc/cle/$service',
      key: 'cle',
    );
  });

  tearDown(() async {
    RommStore.relayOf = (_) => null;
    await RommStore.load();
    RommStore.forgetMaTvProbe();
    await maTv.close(force: true);
  });

  test('RomM muet derrière Ma TV (502) : branché, muet, et ça se dit', () async {
    code = 502;
    await RommStore.load();
    expect(RommStore.configured, isTrue);
    expect(RommStore.viaMaTv, isTrue);
    expect(RommStore.silent, isTrue);

    // L'écran Jeux et la loupe ont donc une source, qui manque à l'appel.
    final sources = <VjodGameSource>[
      (libraryId: rommLibraryId, api: RommStore.api!, systems: null),
    ];
    expect(
      (await VjodGameShelvesLoader.load(sources)).missing,
      isTrue,
    );
    expect(
      (await VjodGameShelvesLoader.searchItems(sources)).missing,
      isTrue,
    );

    // « Réessayer » suffit, sans attendre la minute de l'essai raté.
    code = 200;
    expect(
      (await VjodGameShelvesLoader.load(sources)).missing,
      isFalse,
    );
    expect(RommStore.silent, isFalse);
  });

  test('RomM refuse la clé de Ma TV (401) : ce n\'est pas « ne répond pas »',
      () async {
    await RommStore.load();
    expect(RommStore.refused, isFalse);

    code = 401;
    GameLists.clear();
    RommStore.forgetMaTvProbe();
    await RommStore.load();
    expect(RommStore.configured, isTrue);
    expect(RommStore.refused, isTrue);
    expect(RommStore.failure, 'RomM refuse la clé de Ma TV.');

    // Clé remise dans Ma TV : plus rien à dire.
    code = 200;
    RommStore.forgetMaTvProbe();
    await RommStore.load();
    expect(RommStore.refused, isFalse);
  });

  test('pourquoi les jeux de RomM manquent : une raison vraie par code', () {
    for (final muet in [null, 502, 503, 504]) {
      expect(rommFailureMessage(muet), 'RomM ne répond pas.');
    }
    expect(rommFailureMessage(500), 'RomM a répondu une erreur (500).');
    expect(rommFailureMessage(401), contains('la clé de cet appareil'));
  });

  test('Ma TV sans RomM (503) : RomM n\'existe pas ici', () async {
    code = 503;
    await RommStore.load();
    expect(RommStore.configured, isFalse);
    expect(RommStore.silent, isFalse);
  });

  test('Ma TV injoignable : RomM manque seulement s\'il a déjà été vu ici',
      () async {
    final port = maTv.port;
    await maTv.close(force: true);
    await RommStore.load();
    expect(RommStore.configured, isFalse);

    // Le même appareil, une fois RomM connu.
    SharedPreferences.setMockInitialValues(const {'vjod_romm_par_ma_tv': true});
    RommStore.forgetMaTvProbe();
    RommStore.relayOf = (_) => (url: 'http://127.0.0.1:$port/romm', key: 'c');
    await RommStore.load();
    expect(RommStore.configured, isTrue);
    expect(RommStore.silent, isTrue);
  });

  test('RomM vu une fois est retenu, puis oublié quand Ma TV ne l\'a plus',
      () async {
    await RommStore.load();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('vjod_romm_par_ma_tv'), isTrue);
    expect(RommStore.silent, isFalse);
    // L'essai réussi ne se refait pas.
    final avant = demandes;
    await RommStore.load();
    expect(demandes, avant);

    code = 503;
    GameLists.clear();
    RommStore.forgetMaTvProbe();
    await RommStore.load();
    expect(RommStore.configured, isFalse);
    expect(prefs.getBool('vjod_romm_par_ma_tv'), isNull);
  });
}
