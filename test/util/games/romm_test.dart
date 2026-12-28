import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/games/romm.dart';
import 'package:moonfin/util/games/romm_service.dart';

/// Répond aux appels de Dio sans réseau, et garde chaque requête.
class _FakeRomm implements HttpClientAdapter {
  _FakeRomm(this.handler);

  final ResponseBody Function(RequestOptions options) handler;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object body, [int status = 200]) => ResponseBody.fromString(
  jsonEncode(body),
  status,
  headers: {
    Headers.contentTypeHeader: ['application/json'],
  },
);

Dio _dio(_FakeRomm fake) => Dio()..httpClientAdapter = fake;

Map<String, dynamic> _rom(
  int id, {
  String name = '',
  String fsName = 'jeu.sfc',
  bool multi = false,
  String fsSlug = 'snes',
}) => {
  'id': id,
  'platform_id': 3,
  'platform_fs_slug': fsSlug,
  'platform_slug': fsSlug,
  'name': name,
  'fs_name': fsName,
  'fs_name_no_ext': fsName.split('.').first,
  'fs_size_bytes': 1024,
  'has_multiple_files': multi,
  'path_cover_small': '/assets/romm/resources/roms/3/$id/cover/small.png',
  'summary': 'Résumé',
  'regions': ['Europe'],
  'metadatum': {
    'genres': ['Plateforme'],
    'developers': ['Nintendo'],
    'publishers': ['Nintendo'],
    'first_release_date': 659318400000,
  },
};

void main() {
  group('RomM 1 — adresse', () {
    test('une adresse sans schéma prend HTTPS et garde le chemin /romm', () {
      expect(
        rommBaseUri('moi.serveur.usbx.me/romm/').toString(),
        'https://moi.serveur.usbx.me/romm',
      );
      expect(
        rommApiUri('https://h/romm', '/platforms').toString(),
        'https://h/romm/api/platforms',
      );
    });

    test('une adresse collée avec /api revient à la racine', () {
      expect(rommBaseUri('http://h:8080/api').toString(), 'http://h:8080');
    });

    test('rien d\'exploitable donne null', () {
      expect(rommBaseUri(''), isNull);
      expect(rommBaseUri('a b'), isNull);
      expect(rommBaseUri('ftp://h'), isNull);
      expect(const RommConfig().isSet, isFalse);
      expect(const RommConfig(address: 'h.fr').isSet, isTrue);
    });

    test('la configuration se relit, un texte abîmé donne du vide', () {
      const config = RommConfig(address: 'https://h/romm', userName: 'jon');
      final back = RommConfig.decode(config.encode());
      expect(back.address, 'https://h/romm');
      expect(back.userName, 'jon');
      expect(RommConfig.decode('{pas du json').isSet, isFalse);
    });
  });

  group('RomM 2 — consoles', () {
    test('les dossiers RomM donnent les consoles de VJOD', () {
      expect(rommSystemFor(fsSlug: 'sfam'), 'snes');
      expect(rommSystemFor(fsSlug: 'snes'), 'snes');
      expect(rommSystemFor(fsSlug: 'psx'), 'psx');
      expect(rommSystemFor(fsSlug: 'genesis'), 'segaMD');
      expect(rommSystemFor(fsSlug: 'x', slug: 'genesis-slash-megadrive'), 'segaMD');
      expect(rommSystemFor(fsSlug: 'n64'), 'n64');
      expect(rommSystemFor(fsSlug: 'ps2'), isNull);
      expect(rommSystemFor(fsSlug: 'segacd'), isNull);
    });

    test('seules les consoles jouables et non vides sont montrées', () {
      final systems = rommGameSystems(
        parseRommPlatforms(
          jsonEncode([
            {'id': 1, 'name': 'Super Nintendo', 'fs_slug': 'snes', 'rom_count': 4},
            {'id': 2, 'name': 'PlayStation 2', 'fs_slug': 'ps2', 'rom_count': 9},
            {'id': 3, 'name': 'Game Boy', 'fs_slug': 'gb', 'rom_count': 0},
            {
              'id': 4,
              'name': 'Mega Drive',
              'custom_name': 'Ma Mega Drive',
              'fs_slug': 'megadrive',
              'rom_count': 2,
            },
          ]),
        ),
      );
      expect(systems.map((s) => s.id), ['4', '1']);
      expect(systems.first.name, 'Ma Mega Drive');
      expect(systems.first.core, 'segaMD');
      expect(systems.last.gameCount, 4);
    });
  });

  group('RomM 3 — jeux', () {
    test('un jeu donne un résumé et une fiche', () {
      final rom = RommRom.fromJson(_rom(42, name: 'Super Mario World'));
      final summary = rom.toSummary();
      expect(summary.id, '42');
      expect(summary.system, '3');
      expect(summary.core, 'snes');
      expect(summary.fileName, 'jeu.sfc');
      final detail = rom.toDetail();
      expect(detail.title, 'Super Mario World');
      expect(detail.genre, 'Plateforme');
      expect(detail.developer, 'Nintendo');
      expect(detail.year, 1990);
      expect(detail.bios, isEmpty);
    });

    test('la console se montre par son nom, pas par son numéro', () {
      final rom = RommRom.fromJson({
        ..._rom(42),
        'platform_display_name': 'Super Nintendo',
      });
      expect(rom.toSummary().system, '3');
      expect(rom.toSummary().systemLabel, 'Super Nintendo');
      expect(rom.toDetail().systemLabel, 'Super Nintendo');
      expect(shownGameSystem('3'), isEmpty);
      expect(shownGameSystem('snes'), 'snes');
    });

    test('sans nom trouvé, le titre est le nom du fichier', () {
      expect(RommRom.fromJson(_rom(1, fsName: 'Zelda.sfc')).title, 'Zelda');
    });

    test('un jeu en plusieurs fichiers arrive en .zip', () {
      final rom = RommRom.fromJson(_rom(5, fsName: 'Final Fantasy VII', multi: true));
      expect(rom.fileName, 'Final Fantasy VII.zip');
    });

    test('un jeu seul dans son dossier garde le vrai nom de son fichier', () async {
      final nested = {
        ..._rom(7, fsName: 'Crash Bandicoot (Europe)', fsSlug: 'psx'),
        'has_nested_single_file': true,
      };
      final fake = _FakeRomm(
        (o) => o.uri.path.endsWith('/roms/7')
            ? _json({
                ...nested,
                'files': [
                  {'file_name': 'Crash Bandicoot (Europe).chd'},
                ],
              })
            : _json({
                'items': [nested],
                'total': 1,
              }),
      );
      final api = RommGamesApi('https://h', 'rmm_jeton', dio: _dio(fake));
      // Déjà vu dans la liste, qui ne donne que le nom du dossier.
      await api.getFirstGames('3', limit: 48);
      final detail = await api.getGame('romm', '7');
      expect(detail?.fileName, 'Crash Bandicoot (Europe).chd');

      // Avec d'autres fichiers à côté, RomM envoie une archive.
      expect(
        RommRom.fromJson({
          ...nested,
          'files': [
            {'file_name': 'Crash Bandicoot (Europe).chd'},
            {'file_name': 'notice.pdf'},
          ],
        }).fileName,
        'Crash Bandicoot (Europe).zip',
      );
    });

    test('une page de jeux et une ancienne liste se lisent', () {
      final page = parseRommRomPage(
        jsonEncode({'items': [_rom(1), _rom(2)], 'total': 7}),
      );
      expect(page.items.length, 2);
      expect(page.total, 7);
      expect(parseRommRomPage(jsonEncode([_rom(1)])).total, 1);
      expect(parseRommRomPage('rien').items, isEmpty);
    });

    test('la jaquette est une adresse de RomM', () {
      expect(
        rommCoverUrl('https://h/romm', '/assets/romm/resources/a.png'),
        'https://h/romm/assets/romm/resources/a.png',
      );
      expect(rommCoverUrl('https://h', ''), '');
    });
  });

  group('RomM 4 — parties', () {
    test('la clé du lecteur donne le jeu RomM', () {
      expect(rommRomIdFromSaveKey('lr-snes-42'), 42);
      expect(rommRomIdFromSaveKey('ejs-psx-7'), 7);
      expect(rommRomIdFromSaveKey('42'), 42);
      expect(rommRomIdFromSaveKey('core-settings'), isNull);
    });

    test('un même jeu garde le même fichier d\'état, le plus récent gagne', () {
      expect(rommStateFileName('lr-snes-42'), 'lr-snes-42.state');
      final states = parseRommStates(
        jsonEncode([
          {'id': 1, 'file_name': 'lr-snes-42.state', 'updated_at': '2026-12-01T10:00:00'},
          {'id': 2, 'file_name': 'lr-snes-42.state', 'updated_at': '2026-12-02T10:00:00'},
          {'id': 3, 'file_name': 'autre.state', 'updated_at': '2026-12-03T10:00:00'},
        ]),
      );
      expect(rommStateFor(states, 'lr-snes-42')?.id, 2);
      expect(rommStateFor(states, 'lr-nes-1'), isNull);
    });
  });

  group('RomM 5 — connexion', () {
    test('le jeton est créé avec le compte, et seulement lu ensuite', () async {
      final fake = _FakeRomm(
        (_) => _json({'id': 1, 'name': 'VJOD', 'raw_token': 'rmm_${'a' * 64}'}, 201),
      );
      final token = await RommGamesApi.createToken(
        address: 'https://h/romm',
        user: 'jon',
        password: 'secret',
        dio: _dio(fake),
      );
      expect(token, 'rmm_${'a' * 64}');
      final request = fake.requests.single;
      expect(request.uri.toString(), 'https://h/romm/api/client-tokens');
      expect(
        request.headers['Authorization'],
        'Basic ${base64Encode(utf8.encode('jon:secret'))}',
      );
      final body = jsonDecode(request.data as String) as Map;
      expect(body['scopes'], rommTokenScopes);
      expect(rommTokenScopes, isNot(contains('roms.write')));
    });

    test('un mauvais mot de passe donne un message clair', () async {
      final fake = _FakeRomm((_) => _json({'detail': 'no'}, 401));
      expect(
        () => RommGamesApi.createToken(
          address: 'https://h',
          user: 'jon',
          password: 'faux',
          dio: _dio(fake),
        ),
        throwsA(
          isA<RommException>().having((e) => e.status, 'status', 401),
        ),
      );
    });
  });

  group('RomM 6 — lecture de la bibliothèque', () {
    test('les jeux se lisent page après page, avec le jeton', () async {
      final fake = _FakeRomm((options) {
        final offset = int.parse(options.uri.queryParameters['offset']!);
        if (offset == 0) {
          return _json({
            'items': [for (var i = 1; i <= 500; i++) _rom(i)],
            'total': 502,
          });
        }
        return _json({
          'items': [_rom(501), _rom(502, fsSlug: 'ps2')],
          'total': 502,
        });
      });
      final api = RommGamesApi('https://h/romm', 'rmm_jeton', dio: _dio(fake));
      final games = await api.getGames(rommLibraryId, system: '3');
      // Le jeu de PS2 n'est pas jouable : il n'est pas listé.
      expect(games.length, 501);
      expect(fake.requests.length, 2);
      expect(fake.requests.first.uri.queryParameters['platform_ids'], '3');
      expect(fake.requests.first.headers['Authorization'], 'Bearer rmm_jeton');
      // Les jaquettes sont connues après la liste.
      expect(
        api.thumbUrl(libraryId: rommLibraryId, gameId: '7'),
        'https://h/romm/assets/romm/resources/roms/3/7/cover/small.png',
      );
      expect(api.thumbUrl(libraryId: rommLibraryId, gameId: '9999'), '');
    });

    test('une rangée ne demande que ses jaquettes, sans les calculs du site de RomM', () async {
      final fake = _FakeRomm(
        (_) => _json({
          'items': [_rom(1), _rom(2, fsSlug: 'ps2')],
          'total': 900,
        }),
      );
      final api = RommGamesApi('https://h', 'rmm_jeton', dio: _dio(fake));
      final games = await api.getFirstGames('3', limit: 48);
      expect(games.map((g) => g.id), ['1']);
      final asked = fake.requests.single.uri.queryParameters;
      expect(asked['platform_ids'], '3');
      expect(asked['limit'], '48');
      expect(asked['with_char_index'], 'false');
      expect(asked['with_rom_id_index'], 'false');
      expect(asked['with_filter_values'], 'false');
    });

    test('chercher quels jeux on a déjà ne lit pas toute la console', () async {
      final fake = _FakeRomm(
        (_) => _json({
          'items': [_rom(9, name: 'Kirby\'s Dream Land')],
          'total': 1,
        }),
      );
      final api = RommGamesApi('https://h', 'rmm_jeton', dio: _dio(fake));
      final games = await api.findGames('3', [
        'Kirby\'s Dream Land',
        'The Legend of Zelda: Link\'s Awakening',
        'Tetris',
      ]);
      expect(games.single.title, 'Kirby\'s Dream Land');
      expect(
        fake.requests.single.uri.queryParameters['search_term'],
        's Dream Land|The Legend of Zelda|Tetris',
      );
      expect(await api.findGames('3', const []), isEmpty);
      expect(fake.requests, hasLength(1));
    });

    test('une page d\'erreur n\'est pas une console vide', () async {
      final fake = _FakeRomm(
        (_) => ResponseBody.fromString('<html>502</html>', 200),
      );
      final api = RommGamesApi('https://h', 'rmm_jeton', dio: _dio(fake));
      await expectLater(
        api.getGames(rommLibraryId, system: '3'),
        throwsA(isA<RommException>()),
      );
      await expectLater(
        api.getSystems(rommLibraryId),
        throwsA(isA<RommException>()),
      );
    });

    test('le téléchargement prend le fichier du jeu', () async {
      final fake = _FakeRomm((options) {
        if (options.uri.path.endsWith('/roms/42')) {
          return _json(_rom(42, fsName: 'Mario World.sfc'));
        }
        return ResponseBody.fromBytes([1, 2, 3], 200);
      });
      final api = RommGamesApi('https://h', 'rmm_jeton', dio: _dio(fake));
      final dir = await Directory.systemTemp.createTemp('romm_test');
      try {
        final dest = '${dir.path}/jeu.sfc';
        await api.downloadRom(rommLibraryId, '42', dest);
        expect(await File(dest).readAsBytes(), [1, 2, 3]);
        expect(
          fake.requests.last.uri.toString(),
          'https://h/api/roms/42/content/Mario%20World.sfc',
        );
      } finally {
        await dir.delete(recursive: true);
      }
    });
  });

  group('RomM 7 — version trop ancienne', () {
    test('la version se lit dans le heartbeat de RomM', () {
      expect(
        parseRommHeartbeatVersion(jsonEncode({'SYSTEM': {'VERSION': '3.10.0'}})),
        '3.10.0',
      );
      expect(parseRommHeartbeatVersion(jsonEncode({'SYSTEM': {}})), '');
      expect(parseRommHeartbeatVersion('<html>'), isNull);
      expect(parseRommHeartbeatVersion(jsonEncode({'autre': 1})), isNull);
    });

    test('sans route de jetons mais RomM qui répond : « trop ancien »', () async {
      final fake = _FakeRomm((options) {
        if (options.uri.path.endsWith('/heartbeat')) {
          return _json({'SYSTEM': {'VERSION': '3.10.0'}});
        }
        return _json({'detail': 'Not Found'}, 404);
      });
      await expectLater(
        RommGamesApi.createToken(
          address: 'https://h/romm',
          user: 'jon',
          password: 'x',
          dio: _dio(fake),
        ),
        throwsA(
          isA<RommException>().having(
            (e) => e.message,
            'message',
            allOf(contains('trop ancien'), contains('3.10.0')),
          ),
        ),
      );
    });

    test('rien à cette adresse : le message parle de l\'adresse', () async {
      final fake = _FakeRomm((_) => _json({'detail': 'Not Found'}, 404));
      await expectLater(
        RommGamesApi.createToken(
          address: 'https://h',
          user: 'jon',
          password: 'x',
          dio: _dio(fake),
        ),
        throwsA(
          isA<RommException>().having(
            (e) => e.message,
            'message',
            contains('adresse'),
          ),
        ),
      );
    });
  });

  group('RomM 8 — compte partagé entre amis', () {
    test('l\'adresse proposée vient du serveur de la maison', () {
      expect(
        rommBuiltInAddress(romm: '', jellyfin: 'https://moi.usbx.me/jellyfin'),
        'https://moi.usbx.me/romm',
      );
      expect(
        rommBuiltInAddress(
          romm: 'https://autre.fr/romm',
          jellyfin: 'https://moi.usbx.me/jellyfin',
        ),
        'https://autre.fr/romm',
      );
      expect(rommBuiltInAddress(romm: '', jellyfin: ''), '');
    });

    test('les parties portent le nom de l\'utilisateur Jellyfin', () {
      expect(rommOwnerTag('4f1c-9A_b'), '4f1c9ab');
      expect(rommStateFileName('lr-snes-42', owner: 'abc'), 'lr-snes-42--abc.state');
      final states = parseRommStates(
        jsonEncode([
          {'id': 1, 'file_name': 'lr-snes-42--abc.state', 'updated_at': '2026-12-01'},
          {'id': 2, 'file_name': 'lr-snes-42--xyz.state', 'updated_at': '2026-12-02'},
        ]),
      );
      expect(rommStateFor(states, 'lr-snes-42', owner: 'abc')?.id, 1);
      expect(rommStateFor(states, 'lr-snes-42', owner: 'xyz')?.id, 2);
      // Personne d'autre ne récupère la partie d'un ami.
      expect(rommStateFor(states, 'lr-snes-42', owner: 'new'), isNull);
      expect(rommStateFor(states, 'lr-snes-42'), isNull);
    });

    test('25 appareils sur le même compte : message clair', () async {
      final fake = _FakeRomm(
        (_) => _json({'detail': 'Maximum of 25 tokens per user reached'}, 400),
      );
      await expectLater(
        RommGamesApi.createToken(
          address: 'https://h/romm',
          user: 'amis',
          password: 'x',
          dio: _dio(fake),
        ),
        throwsA(
          isA<RommException>().having(
            (e) => e.message,
            'message',
            rommTooManyTokensMessage,
          ),
        ),
      );
    });
  });

  group('VJOD 5.62 : RomM dans le lecteur du navigateur', () {
    const relay = 'https://maison.exemple/iptv-checker/tv/api/svc/cle/romm';

    test('RomM par Ma TV : le fichier du jeu a une adresse simple', () {
      expect(rommViaMaTvAddress(relay), isTrue);
      expect(
        rommWebRomUrl(relay, 12, 'Super Jeu (France).zip'),
        'https://maison.exemple/iptv-checker/tv/api/svc/cle/romm/api/roms/12/content/Super%20Jeu%20(France).zip',
      );
    });

    test('RomM branché à la main : pas de lien sans en-tête', () {
      expect(rommViaMaTvAddress('https://hote.exemple/romm'), isFalse);
      expect(rommWebRomUrl('https://hote.exemple/romm', 12, 'jeu.sfc'), isNull);
    });

    test('Le lecteur du serveur reçoit le jeu RomM, sans partie ni BIOS du serveur', () {
      final url = rommWebPlayerUrl(
        'https://jelly.exemple/Moonfin/EmulatorJS/player.html'
        '?core=snes&rom=https%3A%2F%2Fjelly.exemple%2From%3Fapi_key%3Dx'
        '&bios=https%3A%2F%2Fjelly.exemple%2Fbios&name=Super+Jeu'
        '&save=https%3A%2F%2Fjelly.exemple%2Fsave',
        'https://maison.exemple/tv/api/svc/cle/romm/api/roms/12/content/jeu.sfc',
      );
      final uri = Uri.parse(url);
      expect(uri.path, '/Moonfin/EmulatorJS/player.html');
      expect(uri.queryParameters['core'], 'snes');
      expect(uri.queryParameters['name'], 'Super Jeu');
      expect(
        uri.queryParameters['rom'],
        'https://maison.exemple/tv/api/svc/cle/romm/api/roms/12/content/jeu.sfc',
      );
      expect(uri.queryParameters.containsKey('save'), isFalse);
      expect(uri.queryParameters.containsKey('bios'), isFalse);
    });

    test('Un échec de RomM par Ma TV ne dure qu\'une minute', () {
      final at = DateTime(2026, 12, 18, 14);
      expect(rommProbeStillValid(false, at, at.add(const Duration(seconds: 30))), isTrue);
      expect(rommProbeStillValid(false, at, at.add(const Duration(minutes: 2))), isFalse);
      expect(rommProbeStillValid(true, at, at.add(const Duration(hours: 5))), isTrue);
    });
  });
}
