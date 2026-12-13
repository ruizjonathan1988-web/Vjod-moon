import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/sport/sportarr_client.dart';

/// Répond à la place du réseau : chemin → (code, corps JSON).
class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.routes);

  final Map<String, (int, Object?)> routes;
  final List<RequestOptions> seen = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    seen.add(options);
    final key = '${options.method} ${options.uri.path}';
    final (status, body) = routes[key] ?? (404, {'error': 'not found'});
    return ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

SportarrClient _client(_FakeAdapter adapter) {
  final dio = Dio()..httpClientAdapter = adapter;
  return SportarrClient(
    () => const SportConfig(
      baseUrl: 'https://ava.exemple.fr/sportarr',
      apiKey: 'cle',
    ),
    dio: dio,
  );
}

void main() {
  test('vérifie la connexion et envoie la clé', () async {
    final adapter = _FakeAdapter({
      'GET /sportarr/api/system/status': (
        200,
        {'appName': 'Sportarr', 'version': '4.1.13'},
      ),
    });
    expect(await _client(adapter).checkConnection(), '4.1.13');
    expect(adapter.seen.single.headers['X-Api-Key'], 'cle');
  });

  test('refuse un serveur qui n’est pas Sportarr', () async {
    final adapter = _FakeAdapter({
      'GET /sportarr/api/system/status': (200, {'appName': 'Sonarr'}),
    });
    expect(
      () => _client(adapter).checkConnection(),
      throwsA(isA<SportException>()),
    );
  });

  test('cherche et reconnaît les compétitions déjà suivies', () async {
    final adapter = _FakeAdapter({
      'GET /sportarr/api/leagues': (
        200,
        [
          {
            'id': 7,
            'externalId': '4334',
            'name': 'French Ligue 1',
            'sport': 'Soccer',
            'monitored': true,
            'posterUrl': '/api/images/league/7/poster',
            'eventCount': 10,
            'fileCount': 3,
          },
        ],
      ),
      'GET /sportarr/api/leagues/search/ligue': (
        200,
        [
          {
            'idLeague': '4334',
            'strLeague': 'French Ligue 1',
            'strSport': 'Soccer',
            'strCountry': 'France',
          },
          {
            'idLeague': '4401',
            'strLeague': 'French Ligue 2',
            'strSport': 'Soccer',
            'strCountry': 'France',
            'intFormedYear': '1933',
            'strBadge': 'https://img.exemple/l2.png',
          },
        ],
      ),
    });
    final client = _client(adapter);
    final library = await client.library();
    expect(library.single.inLibrary, isTrue);
    expect(
      library.single.imageUrl,
      'https://ava.exemple.fr/sportarr/api/images/league/7/poster?apikey=cle',
    );
    final results = await client.search('ligue', library: library);
    expect(results, hasLength(2));
    expect(results.first.inLibrary, isTrue);
    expect(results.last.inLibrary, isFalse);
    expect(results.last.subtitle, 'Football · France · 1933');
    expect(results.last.imageUrl, 'https://img.exemple/l2.png');
  });

  test('demande une compétition, suivie dès l’ajout', () async {
    final adapter = _FakeAdapter({
      'POST /sportarr/api/leagues': (201, {'id': 9}),
    });
    const league = SportLeague(
      externalId: '4401',
      name: 'French Ligue 2',
      sport: 'Soccer',
      country: 'France',
    );
    await _client(adapter).request(league);
    final body = adapter.seen.single.data as Map;
    expect(body['externalId'], '4401');
    expect(body['monitored'], isTrue);
  });

  test('ne redemande pas une compétition déjà suivie', () async {
    const league = SportLeague(
      externalId: '4334',
      name: 'French Ligue 1',
      sport: 'Soccer',
      libraryId: 7,
      monitored: true,
    );
    expect(
      () => _client(_FakeAdapter({})).request(league),
      throwsA(isA<SportException>()),
    );
  });

  test('lit les prochains événements en UTC et les trie', () async {
    final adapter = _FakeAdapter({
      'GET /sportarr/api/calendar': (
        200,
        [
          {
            'id': 2,
            'title': 'PSG vs OM',
            'eventDate': '2027-01-10T20:45:00',
            'hasFile': false,
          },
          {
            'id': 1,
            'title': 'UFC 320',
            'eventDate': '2027-01-05T03:00:00Z',
            'hasFile': true,
          },
        ],
      ),
    });
    final events = await _client(adapter).upcoming(
      from: DateTime.utc(2027, 1, 1),
    );
    expect(events.map((e) => e.id), [1, 2]);
    expect(events.last.date, DateTime.utc(2027, 1, 10, 20, 45));
    expect(events.first.statusText(DateTime.utc(2027, 1, 1)), 'Disponible');
    expect(events.last.statusText(DateTime.utc(2027, 1, 1)), 'Prévu');
  });

  test('traduit une clé refusée', () async {
    final adapter = _FakeAdapter({
      'GET /sportarr/api/leagues': (401, {'error': 'Unauthorized'}),
    });
    expect(
      () => _client(adapter).library(),
      throwsA(
        isA<SportException>().having(
          (e) => e.message,
          'message',
          'Clé d’API refusée par Sportarr.',
        ),
      ),
    );
  });
}
