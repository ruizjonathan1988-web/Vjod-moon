import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/requestz/requestz_client.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/data/services/requestz/requestz_models.dart';
import 'package:moonfin/preference/requestz_preferences.dart';
import 'package:moonfin/ui/screens/requestz/game_request_detail_screen.dart';
import 'package:moonfin/ui/screens/requestz/game_requests_screen.dart';
import 'package:moonfin/ui/widgets/media_card.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_request_button.dart';

/// Faux serveur G.G. Requestz : note chaque appel et répond ce qu'on lui dit.
class _FakeRequestz implements HttpClientAdapter {
  final calls = <RequestOptions>[];
  final bodies = <Object?>[];
  final Map<String, (int, Object?)> answers = {};

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls.add(options);
    bodies.add(options.data);
    final key = '${options.method} ${options.uri.path}';
    final (status, body) = answers[key] ?? (404, {'success': false});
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

const _base = 'https://jeux.exemple.fr';

(RequestzClient, _FakeRequestz) _client({String key = 'ggr_test'}) {
  final fake = _FakeRequestz();
  final dio = Dio()..httpClientAdapter = fake;
  final client = RequestzClient(
    () => RequestzConfig(baseUrl: _base, apiKey: key),
    dio: dio,
  );
  return (client, fake);
}

Map<String, Object?> _searchAnswer() => {
  'success': true,
  'hits': [
    {
      'document': {
        'igdb_id': '1026',
        'title': 'The Legend of Zelda: A Link to the Past',
        'cover_url': '/api/images/proxy?url=x',
        'release_date': '1991-11-21T00:00:00.000Z',
        'platforms': ['Super Nintendo Entertainment System'],
      },
    },
    {
      'document': {
        'id': 7346,
        'title': 'Zelda II',
        'cover_url': '//images.igdb.com/a.jpg',
        'release_date': 537926400000,
        'platforms': [
          {'name': 'NES'},
        ],
      },
    },
  ],
};

void main() {
  group('Adresse et jaquettes', () {
    test('adresse nettoyée', () {
      expect(normalizeRequestzUrl(' jeux.exemple.fr// '), _base);
      expect(normalizeRequestzUrl('http://a:3000/'), 'http://a:3000');
      expect(normalizeRequestzUrl('  '), '');
    });

    test('jaquettes rendues complètes', () {
      expect(absoluteRequestzUrl('/api/x', _base), '$_base/api/x');
      expect(absoluteRequestzUrl('//img/a.jpg', _base), 'https://img/a.jpg');
      expect(absoluteRequestzUrl('https://i/a.jpg', _base), 'https://i/a.jpg');
      expect(absoluteRequestzUrl('', _base), isNull);
    });

    test('états en français', () {
      expect(RequestzStatus.parse('fulfilled').label, 'Disponible');
      expect(RequestzStatus.parse('APPROVED'), RequestzStatus.approved);
      expect(RequestzStatus.parse('bizarre'), RequestzStatus.unknown);
      expect(RequestzStatus.pending.canCancel, isTrue);
      expect(RequestzStatus.fulfilled.canCancel, isFalse);
    });
  });

  group('Client', () {
    test('recherche : clé en Bearer, jeux lus dans les deux formats', () async {
      final (client, fake) = _client();
      fake.answers['GET /api/search'] = (200, _searchAnswer());

      final games = await client.search('zelda');

      expect(fake.calls.single.headers['Authorization'], 'Bearer ggr_test');
      expect(fake.calls.single.uri.queryParameters['q'], 'zelda');
      expect(games, hasLength(2));
      expect(games[0].igdbId, '1026');
      expect(games[0].year, 1991);
      expect(games[0].coverUrl, '$_base/api/images/proxy?url=x');
      expect(games[1].igdbId, '7346');
      expect(games[1].year, 1987);
      expect(games[1].platforms, ['NES']);
    });

    test('recherche trop courte : aucun appel', () async {
      final (client, fake) = _client();
      expect(await client.search(' z '), isEmpty);
      expect(fake.calls, isEmpty);
    });

    test('demander un jeu envoie un « game » avec son id IGDB', () async {
      final (client, fake) = _client();
      fake.answers['POST /api/request'] = (
        201,
        {
          'success': true,
          'request': {'id': 12, 'title': 'Zelda II', 'status': 'pending'},
        },
      );

      final created = await client.request(
        const RequestzGame(igdbId: '7346', title: 'Zelda II'),
      );

      final body = fake.bodies.single as Map;
      expect(body['request_type'], 'game');
      expect(body['igdb_id'], '7346');
      expect(body['title'], 'Zelda II');
      expect(created.id, 12);
      expect(created.status, RequestzStatus.pending);
    });

    test('jeu déjà demandé : message clair', () async {
      final (client, fake) = _client();
      fake.answers['POST /api/request'] = (
        409,
        {'success': false, 'error': 'already requested'},
      );

      await expectLater(
        client.request(const RequestzGame(igdbId: '1', title: 'X')),
        throwsA(
          isA<RequestzException>()
              .having((e) => e.alreadyRequested, 'déjà demandé', isTrue)
              .having((e) => e.message, 'message', 'Ce jeu est déjà demandé.'),
        ),
      );
    });

    test('clé refusée ou sans droits : messages en français', () async {
      final (client, fake) = _client();
      fake.answers['GET /api/request'] = (401, {'success': false});
      await expectLater(
        client.myRequests(),
        throwsA(
          isA<RequestzException>().having(
            (e) => e.message,
            'message',
            'Clé d’API refusée par G.G. Requestz.',
          ),
        ),
      );
      fake.answers['GET /api/request'] = (403, {'success': false});
      await expectLater(
        client.myRequests(),
        throwsA(
          isA<RequestzException>().having(
            (e) => e.message,
            'message',
            contains('requests:read'),
          ),
        ),
      );
    });

    test('mes demandes et retrait', () async {
      final (client, fake) = _client();
      fake.answers['GET /api/request'] = (
        200,
        {
          'success': true,
          'requests': [
            {'id': 3, 'title': 'Zelda II', 'status': 'approved'},
            {'id': 2, 'title': 'Metroid', 'status': 'fulfilled'},
          ],
        },
      );
      fake.answers['POST /api/request/rescind'] = (200, {'success': true});

      final list = await client.myRequests();
      expect(list.map((r) => r.status), [
        RequestzStatus.approved,
        RequestzStatus.fulfilled,
      ]);

      await client.cancel(3);
      expect((fake.bodies.last as Map)['request_id'], 3);
    });

    test('pas réglé : aucune requête, erreur propre', () async {
      final fake = _FakeRequestz();
      final client = RequestzClient(
        () => const RequestzConfig(baseUrl: '', apiKey: ''),
        dio: Dio()..httpClientAdapter = fake,
      );
      expect(client.isConfigured, isFalse);
      await expectLater(client.myRequests(), throwsA(isA<RequestzException>()));
      expect(fake.calls, isEmpty);
    });
  });

  group('Écran', () {
    testWidgets('rangées, recherche, fiche puis « Demander »', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final (client, fake) = _client();
      final answer = _searchAnswer();
      for (final hit in answer['hits'] as List) {
        ((hit as Map)['document'] as Map).remove('cover_url');
      }
      final games = [
        for (final hit in answer['hits'] as List) (hit as Map)['document'],
      ];
      fake.answers['GET /api/request'] = (
        200,
        {'success': true, 'requests': []},
      );
      fake.answers['GET /api/games/popular'] = (
        200,
        {'success': true, 'games': games},
      );
      fake.answers['GET /api/games/recent'] = (
        200,
        {'success': true, 'games': []},
      );
      fake.answers['GET /api/search'] = (200, answer);
      fake.answers['GET /api/games/7346'] = (
        200,
        {
          'id': 7346,
          'title': 'Zelda II',
          'summary': 'Link repart à l’aventure.',
          'genres': ['Aventure'],
          'platforms': ['NES'],
        },
      );
      fake.answers['POST /api/request'] = (
        201,
        {
          'success': true,
          'request': {'id': 1, 'title': 'Zelda II', 'status': 'pending'},
        },
      );

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('fr'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: GameRequestsScreen(client: client),
        ),
      );
      await tester.pumpAndSettle();

      // Rangée « Populaires » en affiches, comme Découvrir.
      expect(find.text('Populaires'), findsOneWidget);
      expect(find.byType(MediaCard), findsNWidgets(2));

      // Recherche : grille d'affiches.
      await tester.enterText(find.byType(TextField), 'zelda');
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();
      expect(
        fake.calls.where((c) => c.uri.path == '/api/search'),
        hasLength(1),
      );
      expect(find.byType(MediaCard), findsNWidgets(2));

      // Fiche du jeu, puis le bouton « Demander » de VJOD.
      await tester.tap(find.byType(MediaCard).last);
      await tester.pumpAndSettle();
      expect(find.byType(GameRequestDetailScreen), findsOneWidget);
      expect(find.text('Link repart à l’aventure.'), findsOneWidget);

      await tester.tap(find.byType(VjodRequestButton));
      await tester.pumpAndSettle();

      expect(fake.calls.where((c) => c.method == 'POST'), hasLength(1));
      expect(find.textContaining('est demandé'), findsOneWidget);
      // La demande ouverte remplace « Demander » par « Retirer la demande ».
      expect(find.text('Retirer la demande'), findsOneWidget);
    });

    testWidgets('pas encore réglé : invite à relier G.G. Requestz', (
      tester,
    ) async {
      final client = RequestzClient(
        () => const RequestzConfig(baseUrl: '', apiKey: ''),
        dio: Dio()..httpClientAdapter = _FakeRequestz(),
      );
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('fr'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: GameRequestsScreen(client: client),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Relier G.G. Requestz'), findsOneWidget);
    });
  });

  group('Images et pastilles', () {
    test('taille IGDB changée, même derrière le relais', () {
      expect(
        igdbSize('https://images.igdb.com/igdb/image/upload/t_cover_big/a.jpg', 't_1080p'),
        'https://images.igdb.com/igdb/image/upload/t_1080p/a.jpg',
      );
      final proxied =
          '$_base/api/images/proxy?url=${Uri.encodeComponent('https://images.igdb.com/igdb/image/upload/t_thumb/b.jpg')}';
      final resized = Uri.parse(igdbSize(proxied, 't_1080p'));
      expect(resized.queryParameters['url'], contains('t_1080p/b.jpg'));
      expect(igdbSize('$_base/autre.png', 't_1080p'), '$_base/autre.png');
    });

    test('même pastille que Seerr', () {
      expect(RequestzStatus.pending.seerrMediaStatus, 2);
      expect(RequestzStatus.approved.seerrMediaStatus, 3);
      expect(RequestzStatus.fulfilled.seerrMediaStatus, 5);
      expect(RequestzStatus.rejected.seerrMediaStatus, isNull);
    });
  });
}
