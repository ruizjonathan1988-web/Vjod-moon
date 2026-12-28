import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/game_requests/game_request_models.dart';
import 'package:moonfin/data/services/game_requests/seerrng_games_client.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/game_requests_preferences.dart';
import 'package:moonfin/ui/screens/game_requests/game_request_detail_screen.dart';
import 'package:moonfin/ui/screens/game_requests/game_requests_screen.dart';
import 'package:moonfin/ui/widgets/media_card.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_request_button.dart';

/// Faux serveur SeerrNG : note chaque appel et répond ce qu'on lui dit.
class _FakeSeerrng implements HttpClientAdapter {
  final calls = <RequestOptions>[];
  final bodies = <Object?>[];
  final Map<String, (int, Object?)> answers = {};

  /// Ce qui retient une réponse, par appel.
  final Map<String, Future<void>> waits = {};

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls.add(options);
    bodies.add(options.data);
    final key = '${options.method} ${options.uri.path}';
    await waits[key];
    final (status, body) = answers[key] ?? (404, {'message': 'Not found'});
    return ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

const _base = 'https://jeux.exemple.fr/seerrng';
const _api = '/seerrng/api/v1';
const _snes = GameSystem(slug: 'snes', name: 'Super Nintendo', group: 'retro');

(SeerrngGamesClient, _FakeSeerrng) _client() {
  final fake = _FakeSeerrng();
  final client = SeerrngGamesClient(
    () => const GameRequestsConfig(baseUrl: _base, apiKey: 'cle-test'),
    dio: Dio()..httpClientAdapter = fake,
  );
  return (client, fake);
}

Map<String, Object?> _systemsAnswer() => {
  'results': [
    {'slug': 'snes', 'name': 'Super Nintendo', 'group': 'retro'},
    {'slug': 'ps4', 'name': 'PlayStation 4', 'group': 'modern'},
    {'slug': 'wii', 'name': 'Wii', 'group': 'unavailable'},
  ],
};

Map<String, Object?> _zelda() => {
  'id': 'igdb-1026',
  'igdbId': 1026,
  'title': 'The Legend of Zelda: A Link to the Past',
  'summary': 'Link sauve Hyrule.',
  'coverUrl':
      'https://images.igdb.com/igdb/image/upload/t_cover_big/co3vzn.jpg',
  'releaseDate': '1991-11-21',
  'platformOptions': [
    {'id': 19, 'name': 'Super Nintendo Entertainment System'},
  ],
  'genres': ['Aventure'],
  'rating': 91.5,
  'screenshots': [
    'https://images.igdb.com/igdb/image/upload/t_screenshot_big/sc1.jpg',
  ],
};

Map<String, Object?> _metroid() => {
  'igdbId': 1103,
  'title': 'Super Metroid',
  'coverUrl': '//images.igdb.com/igdb/image/upload/t_thumb/co1.jpg',
  'releaseDate': 765158400,
  'platformOptions': [
    {'name': 'Super Nintendo Entertainment System'},
  ],
};

Map<String, Object?> _statusEntry(
  int id,
  int catalogId,
  String title,
  String status, {
  double? percent,
  bool cancel = false,
}) => {
  'request': {
    'id': id,
    'category': 'retro',
    'provider': 'romarr',
    'status': status,
    'title': title,
    'catalogId': catalogId,
    'coverUrl':
        'https://images.igdb.com/igdb/image/upload/t_cover_big/c$id.jpg',
    'platform': {'slug': 'snes', 'name': 'Super Nintendo'},
    'actions': {'retry': false, 'cancel': cancel},
    'percent': percent,
    'attempt': 1,
    'createdAt': '2026-12-12T10:00:00Z',
    'updatedAt': '2026-12-12T10:00:00Z',
  },
  'status': status,
  'message': null,
  'assets': [],
};

void main() {
  test('populaires : une réponse sans liste est une panne', () async {
    final (client, fake) = _client();
    fake.answers['GET $_api/request/software/catalog/popular'] = (200, {'error': 'x'});
    await expectLater(client.popular(_snes), throwsA(isA<GameRequestsException>()));
    await expectLater(client.popularEverywhere([_snes]), throwsA(isA<GameRequestsException>()));
  });

  test('une panne du serveur ne montre pas ses adresses', () async {
    final (client, fake) = _client();
    fake.answers['GET $_api/request/software/catalog/popular'] = (
      500,
      {'message': 'connect ECONNREFUSED 10.0.0.5:3000 via http://romarr:9000/x puis romarr:9000'},
    );
    try {
      await client.popular(_snes);
      fail('une panne était attendue');
    } on GameRequestsException catch (e) {
      expect(e.message, contains('SeerrNG a un souci (500)'));
      expect(e.message, isNot(contains('10.0.0.5')));
      expect(e.message, isNot(contains('romarr')));
    }
  });

  group('Modèles', () {
    test('adresse nettoyée, /api/v1 retiré', () {
      expect(normalizeServerUrl(' jeux.exemple.fr/seerrng/ '), _base);
      expect(normalizeServerUrl('$_base/api/v1/'), _base);
      expect(normalizeServerUrl('  '), '');
    });

    test('états en français et pastilles Seerr', () {
      expect(GameRequestStatus.parse('available').label, 'Disponible');
      expect(GameRequestStatus.parse('DOWNLOADING'),
          GameRequestStatus.downloading);
      expect(GameRequestStatus.parse('bizarre'), GameRequestStatus.unknown);
      expect(GameRequestStatus.pending.seerrMediaStatus, 2);
      expect(GameRequestStatus.searching.seerrMediaStatus, 3);
      expect(GameRequestStatus.importing.seerrMediaStatus, 3);
      expect(GameRequestStatus.available.seerrMediaStatus, 5);
      expect(GameRequestStatus.failed.seerrMediaStatus, isNull);
      expect(GameRequestStatus.declined.isOpen, isFalse);
    });

    test('jeu du catalogue : id IGDB, année, note, tailles d’image', () {
      final zelda = CatalogGame.fromJson(_zelda(), _base);
      expect(zelda.igdbId, 1026);
      expect(zelda.year, 1991);
      expect(zelda.rating, closeTo(9.15, 0.001));
      expect(zelda.platforms, ['Super Nintendo Entertainment System']);
      expect(zelda.backdropUrl, contains('t_1080p/sc1.jpg'));
      final metroid = CatalogGame.fromJson(_metroid(), _base);
      expect(metroid.year, 1994);
      expect(metroid.posterUrl, startsWith('https://images.igdb.com'));
      expect(metroid.posterUrl, contains('t_cover_big'));
    });

    test('demande : pourcentage, console, retrait ou arrêt', () {
      final pending = GameRequest.fromJson(
        _statusEntry(1, 1026, 'Zelda', 'pending'),
        _base,
      );
      expect(pending.canWithdraw, isTrue);
      expect(pending.platformSlug, 'snes');
      final going = GameRequest.fromJson(
        _statusEntry(2, 1103, 'Super Metroid', 'downloading',
            percent: 42.4, cancel: true),
        _base,
      );
      expect(going.statusText, 'Téléchargement 42 %');
      expect(going.canWithdraw, isFalse);
      expect(going.canCancel, isTrue);
      final metroid = CatalogGame.fromJson(_metroid(), _base);
      expect(going.matches(metroid, _snes), isTrue);
      expect(
        going.matches(
          metroid,
          const GameSystem(slug: 'gba', name: 'GBA', group: 'retro'),
        ),
        isFalse,
      );
    });
  });

  group('Client', () {
    test('consoles : clé en X-Api-Key, seules retro et modern', () async {
      final (client, fake) = _client();
      fake.answers['GET $_api/request/software/catalog/systems'] = (
        200,
        _systemsAnswer(),
      );
      final systems = await client.systems();
      expect(fake.calls.single.headers['X-Api-Key'], 'cle-test');
      expect(systems.map((s) => s.slug), ['snes', 'ps4']);
    });

    test('populaires et recherche : catégorie et console envoyées', () async {
      final (client, fake) = _client();
      fake.answers['GET $_api/request/software/catalog/popular'] = (
        200,
        {
          'results': [_zelda(), _metroid()],
        },
      );
      fake.answers['GET $_api/request/software/catalog/search'] = (
        200,
        {
          'results': [_metroid()],
          'nextCursor': null,
        },
      );
      final popular = await client.popular(_snes);
      expect(popular.map((g) => g.igdbId), [1026, 1103]);
      expect(fake.calls.last.uri.queryParameters['category'], 'retro');
      expect(fake.calls.last.uri.queryParameters['system'], 'snes');

      expect(await client.search(' m ', _snes), isEmpty);
      final found = await client.search('metroid', _snes);
      expect(found.single.title, 'Super Metroid');
      expect(fake.calls.last.uri.queryParameters['q'], 'metroid');
    });

    test('toutes les consoles : une requête par catégorie, sans console, '
        'jeux fusionnés avec leurs consoles', () async {
      final (client, fake) = _client();
      const ps4 = GameSystem(slug: 'ps4', name: 'PlayStation 4', group: 'modern');
      fake.answers['GET $_api/request/software/catalog/search'] = (
        200,
        {
          'results': [
            {
              ..._metroid(),
              'emulationSystems': [
                {'slug': 'snes', 'name': 'Super Nintendo', 'group': 'retro'},
                {'slug': 'inconnue', 'name': 'Autre', 'group': 'retro'},
              ],
            },
          ],
        },
      );
      final found = await client.searchEverywhere('metroid', [_snes, ps4]);
      expect(found.single.systemSlugs, ['snes']);
      final searches = fake.calls
          .where((c) => c.uri.path.endsWith('/catalog/search'))
          .toList();
      expect(
        searches.map((c) => c.uri.queryParameters['category']).toSet(),
        {'retro', 'modern'},
      );
      expect(
        searches.every((c) => !c.uri.queryParameters.containsKey('system')),
        isTrue,
      );

      // Une catégorie en panne n'efface pas l'autre.
      final (client2, fake2) = _client();
      fake2.answers['GET $_api/request/software/catalog/popular'] = (
        500,
        {'message': 'boom'},
      );
      await expectLater(
        client2.popularEverywhere([_snes, ps4]),
        throwsA(isA<GameRequestsException>()),
      );
    });

    test('demander : id IGDB, catégorie et console', () async {
      final (client, fake) = _client();
      fake.answers['POST $_api/request/software'] = (
        201,
        _statusEntry(7, 1103, 'Super Metroid', 'pending'),
      );
      final created = await client.request(
        CatalogGame.fromJson(_metroid(), _base),
        _snes,
      );
      final body = fake.bodies.single as Map;
      expect(body['category'], 'retro');
      expect(body['catalogId'], 1103);
      expect(body['platformSlug'], 'snes');
      expect(created.id, 7);
      expect(created.status, GameRequestStatus.pending);
    });

    test('retirer une demande en attente, arrêter une demande lancée',
        () async {
      final (client, fake) = _client();
      fake.answers['POST $_api/request/software/status/1/withdraw'] = (
        200,
        _statusEntry(1, 1026, 'Zelda', 'cancelled'),
      );
      fake.answers['POST $_api/request/software/status/2/cancel'] = (
        200,
        _statusEntry(2, 1103, 'Super Metroid', 'cancelled'),
      );
      await client.cancel(
        GameRequest.fromJson(_statusEntry(1, 1026, 'Zelda', 'pending'), _base),
      );
      await client.cancel(
        GameRequest.fromJson(
          _statusEntry(2, 1103, 'Super Metroid', 'downloading', cancel: true),
          _base,
        ),
      );
      expect(fake.calls.map((c) => c.uri.path), [
        '$_api/request/software/status/1/withdraw',
        '$_api/request/software/status/2/cancel',
      ]);
    });

    test('erreurs en français', () async {
      final (client, fake) = _client();
      fake.answers['GET $_api/request/software/status'] = (
        403,
        {'message': 'Forbidden'},
      );
      await expectLater(
        client.requests(),
        throwsA(
          isA<GameRequestsException>().having(
            (e) => e.message,
            'message',
            'Clé d’API refusée par SeerrNG.',
          ),
        ),
      );
      fake.answers['POST $_api/request/software'] = (
        400,
        {'error': 'The selected title is not listed for this system.'},
      );
      await expectLater(
        client.request(CatalogGame.fromJson(_zelda(), _base), _snes),
        throwsA(
          isA<GameRequestsException>().having(
            (e) => e.message,
            'message',
            'Ce jeu n’existe pas sur cette console.',
          ),
        ),
      );
    });

    test('une autre appli à cette adresse n\'est pas prise pour SeerrNG', () async {
      final (client, fake) = _client();
      fake.answers['GET $_api/request/software/catalog/systems'] = (
        200,
        '<!DOCTYPE html>',
      );
      await expectLater(client.systems(), throwsA(isA<GameRequestsException>()));
    });

    test('pas réglé : aucune requête, erreur propre', () async {
      final fake = _FakeSeerrng();
      final client = SeerrngGamesClient(
        () => const GameRequestsConfig(baseUrl: '', apiKey: ''),
        dio: Dio()..httpClientAdapter = fake,
      );
      expect(client.isConfigured, isFalse);
      await expectLater(client.systems(), throwsA(isA<GameRequestsException>()));
      expect(fake.calls, isEmpty);
    });
  });

  group('Écran', () {
    Widget app(SeerrngGamesClient client) => MaterialApp(
      locale: const Locale('fr'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: GameRequestsScreen(client: client),
    );

    testWidgets('consoles, populaires, recherche, fiche puis « Demander »', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final (client, fake) = _client();
      // Sans image : rien à charger depuis le réseau dans le test.
      Map<String, Object?> plain(Map<String, Object?> game) =>
          {...game}..remove('coverUrl')..remove('screenshots');
      fake.answers['GET $_api/request/software/catalog/systems'] = (
        200,
        _systemsAnswer(),
      );
      fake.answers['GET $_api/request/software/status'] = (
        200,
        {
          'results': [],
          'pageInfo': {'pages': 1, 'pageSize': 50, 'results': 0, 'page': 1},
        },
      );
      fake.answers['GET $_api/request/software/catalog/popular'] = (
        200,
        {
          'results': [plain(_zelda()), plain(_metroid())],
        },
      );
      fake.answers['GET $_api/request/software/catalog/search'] = (
        200,
        {
          'results': [
            {
              ...plain(_metroid()),
              'emulationSystems': [
                {'slug': 'snes', 'name': 'Super Nintendo', 'group': 'retro'},
              ],
            },
          ],
        },
      );
      fake.answers['GET $_api/request/software/catalog/games/1103'] = (
        200,
        {
          'game': {...plain(_metroid()), 'summary': 'Samus repart sur Zebes.'},
        },
      );
      fake.answers['POST $_api/request/software'] = (
        201,
        _statusEntry(9, 1103, 'Super Metroid', 'pending')
          ..['request'] = {
            ...(_statusEntry(9, 1103, 'Super Metroid', 'pending')['request']
                as Map),
            'coverUrl': null,
          },
      );

      await tester.pumpWidget(app(client));
      await tester.pumpAndSettle();

      // Toutes les consoles d'office, puis chaque console ouverte aux
      // demandes ; les populaires de partout, sans doublon.
      final all = find.widgetWithText(ChoiceChip, 'Toutes les consoles');
      expect(all, findsOneWidget);
      expect(tester.widget<ChoiceChip>(all).selected, isTrue);
      expect(find.widgetWithText(ChoiceChip, 'Super Nintendo'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, 'PlayStation 4'), findsOneWidget);
      expect(find.text('Populaires'), findsOneWidget);
      expect(find.byType(MediaCard), findsNWidgets(2));

      // Recherche sans choisir de console : chaque catégorie, sans console.
      await tester.enterText(find.byType(TextField), 'metroid');
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();
      expect(find.byType(MediaCard), findsOneWidget);
      expect(find.text('1994 · Super Nintendo'), findsOneWidget);
      final searches = fake.calls
          .where((c) => c.uri.path.endsWith('/catalog/search'))
          .toList();
      expect(searches, isNotEmpty);
      expect(
        searches.every((c) => !c.uri.queryParameters.containsKey('system')),
        isTrue,
      );

      // Fiche du jeu, puis le bouton « Demander » de VJOD.
      await tester.tap(find.byType(MediaCard));
      await tester.pumpAndSettle();
      expect(find.byType(GameRequestDetailScreen), findsOneWidget);
      expect(find.text('Samus repart sur Zebes.'), findsOneWidget);

      await tester.tap(find.byType(VjodRequestButton));
      await tester.pumpAndSettle();

      final post = fake.calls.where((c) => c.method == 'POST').single;
      expect((post.data as Map)['platformSlug'], 'snes');
      expect(find.textContaining('est demandé'), findsOneWidget);
      expect(find.text('Retirer la demande'), findsOneWidget);
    });

    testWidgets('jeu sur plusieurs consoles : on choisit laquelle', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final (client, fake) = _client();
      fake.answers['GET $_api/request/software/catalog/systems'] = (
        200,
        _systemsAnswer(),
      );
      fake.answers['GET $_api/request/software/status'] = (
        200,
        {'results': []},
      );
      fake.answers['GET $_api/request/software/catalog/popular'] = (
        200,
        {'results': []},
      );
      fake.answers['GET $_api/request/software/catalog/search'] = (
        200,
        {
          'results': [
            {
              'igdbId': 7346,
              'title': 'Tetris',
              'emulationSystems': [
                {'slug': 'snes', 'name': 'Super Nintendo', 'group': 'retro'},
                {'slug': 'ps4', 'name': 'PlayStation 4', 'group': 'modern'},
              ],
            },
          ],
        },
      );
      fake.answers['GET $_api/request/software/catalog/games/7346'] = (
        200,
        {
          'game': {'igdbId': 7346, 'title': 'Tetris'},
        },
      );

      await tester.pumpWidget(app(client));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'tetris');
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();
      expect(find.text('2 consoles'), findsOneWidget);

      await tester.tap(find.byType(MediaCard));
      await tester.pumpAndSettle();
      expect(find.text('Sur quelle console ?'), findsOneWidget);
      await tester.tap(find.text('PlayStation 4').last);
      await tester.pumpAndSettle();
      expect(find.byType(GameRequestDetailScreen), findsOneWidget);
      expect(
        tester
            .widget<GameRequestDetailScreen>(
              find.byType(GameRequestDetailScreen),
            )
            .system
            .slug,
        'ps4',
      );
    });

    // La recherche partait sans les consoles, ne trouvait rien et ne
    // repartait jamais.
    testWidgets('un jeu tapé avant que les consoles soient lues est cherché', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final (client, fake) = _client();
      final gate = Completer<void>();
      fake.waits['GET $_api/request/software/catalog/systems'] = gate.future;
      fake.answers['GET $_api/request/software/catalog/systems'] = (
        200,
        _systemsAnswer(),
      );
      fake.answers['GET $_api/request/software/status'] = (
        200,
        {'results': []},
      );
      fake.answers['GET $_api/request/software/catalog/popular'] = (
        200,
        {'results': []},
      );
      fake.answers['GET $_api/request/software/catalog/search'] = (
        200,
        {
          'results': [
            {'igdbId': 7346, 'title': 'Tetris'},
          ],
        },
      );
      await tester.pumpWidget(app(client));
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'tetris');
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pump();
      expect(find.text('Aucun jeu trouvé.'), findsNothing);

      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byType(MediaCard), findsOneWidget);
    });

    testWidgets('arrêter un jeu en route se confirme, et l\'état se remet à jour '
        'après une coupure', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final (client, fake) = _client();
      Map<String, Object?> entry(String status) =>
          _statusEntry(9, 1103, 'Super Metroid', status, cancel: true);
      const status = 'GET $_api/request/software/status';
      fake.answers[status] = (
        200,
        {
          'results': [entry('downloading')],
        },
      );
      fake.answers['POST $_api/request/software/status/9/cancel'] = (200, {});
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('fr'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: GameRequestDetailScreen(
            game: const CatalogGame(igdbId: 1103, title: 'Super Metroid'),
            system: _snes,
            client: client,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Arrêter le téléchargement'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Garder'));
      await tester.pumpAndSettle();
      expect(fake.calls.where((c) => c.method == 'POST'), isEmpty);

      // VJOD caché : plus rien n'est demandé jusqu'au retour.
      for (final state in const [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      final before = fake.calls.length;
      await tester.pump(const Duration(seconds: 40));
      expect(fake.calls, hasLength(before));
      for (final state in const [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }

      fake.answers[status] = (502, {});
      await tester.pump(const Duration(seconds: 16));
      await tester.pumpAndSettle();
      fake.answers[status] = (
        200,
        {
          'results': [entry('importing')],
        },
      );
      await tester.pump(const Duration(seconds: 16));
      await tester.pumpAndSettle();
      expect(find.textContaining('Rangement'), findsOneWidget);

      await tester.tap(find.text('Arrêter le téléchargement'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Arrêter'));
      await tester.pumpAndSettle();
      expect(fake.calls.where((c) => c.method == 'POST'), hasLength(1));
      expect(find.text('Demander'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('pas encore réglé : invite à relier SeerrNG', (tester) async {
      final client = SeerrngGamesClient(
        () => const GameRequestsConfig(baseUrl: '', apiKey: ''),
        dio: Dio()..httpClientAdapter = _FakeSeerrng(),
      );
      await tester.pumpWidget(app(client));
      await tester.pumpAndSettle();
      expect(find.text('Relier SeerrNG'), findsOneWidget);
    });
  });
}
