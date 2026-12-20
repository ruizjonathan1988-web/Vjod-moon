// « Ton année VJOD » : le récap de l'année, d'après Playback Reporting.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moonfin/data/services/vjod/vjod_year.dart';

List<Object?> row(String who, String type, String name, int seconds, String at) => [who, type, name, '$seconds', at];

final rows = <List<Object?>>[
  row('Jon', 'Movie', 'Interstellar', 10140, '2026-01-02 21:10:00.1234567'),
  row('Jon', 'Episode', 'Malcolm - s01e01 - Pilote', 1320, '2026-03-14 23:00:00'),
  row('Jon', 'Episode', 'Malcolm - s01e02 - Suite', 1320, '2026-03-14 23:30:00'),
  row('Jon', 'Episode', 'Malcolm - s01e03 - Encore', 1320, '2026-03-14 23:55:00'),
  row('Jon', 'Episode', 'Malcolm - s01e04 - Toujours', 1320, '2026-03-15 00:20:00'),
  // Relancé deux minutes : compte dans les heures, pas dans le marathon.
  row('Jon', 'Episode', 'Koh-Lanta - S25E10', 120, '2026-03-14 22:00:00'),
  row('Pauline', 'Movie', 'Dune', 9000, '2026-07-04 15:00:00'),
  row('Pauline', 'Episode', 'Malcolm - s01e01 - Pilote', 1320, '2026-07-05 16:00:00'),
  row('Pauline', 'Movie', 'Barbie', 6840, '2026-07-06 14:00:00'),
  // Lignes abîmées : ignorées.
  ['Jon', 'Movie', 'Sans date', '600'],
  row('Jon', 'Movie', 'Rien', 0, '2026-02-01 10:00:00'),
  row('Jon', 'Movie', 'Date folle', 600, 'pas une date'),
];

void main() {
  test('les lectures se lisent, les lignes abîmées sont ignorées', () {
    final plays = VjodYear.playsOf(rows);
    expect(plays.length, 9);
    expect(plays.first.at, DateTime(2026, 1, 2, 21, 10));
    expect(VjodYear.peopleOf(plays), ['Pauline', 'Jon']);
  });

  test('l’année de Jon : heures, titres, marathon, mois, profil, rang', () {
    final y = VjodYear.of(VjodYear.playsOf(rows), year: 2026, who: 'Jon');
    expect(y.totalHours, closeTo((10140 + 4 * 1320 + 120) / 3600, 0.001));
    expect(y.films, 1);
    expect(y.episodes, 5);
    expect(y.activeDays, 3);
    expect(y.topSeries.first.$1, 'Malcolm');
    expect(y.topFilms.single.$1, 'Interstellar');
    expect(y.first, 'Interstellar');
    // Les 3 épisodes du 14 mars (le 4e tombe le 15 après minuit).
    expect(y.binge!.$1, 'Malcolm');
    expect(y.binge!.$2, 3);
    expect(y.binge!.$3, DateTime(2026, 3, 14));
    expect(y.bestMonth, 0); // janvier, grâce à Interstellar
    expect(y.biggestDay!.$1, DateTime(2026, 1, 2));
    expect(y.persona, YearPersona.evening); // Interstellar à 21 h pèse plus que la nuit Malcolm
    expect(VjodYear.of(VjodYear.playsOf(rows), year: 2026, who: 'Pauline').persona, YearPersona.afternoon);
    expect(y.rank, 2);
    expect(y.people.map((p) => p.$1), ['Pauline', 'Jon']);
  });

  test('toute la maison et une personne sans rien', () {
    final plays = VjodYear.playsOf(rows);
    final home = VjodYear.of(plays, year: 2026);
    expect(home.who, isNull);
    expect(home.rank, 0);
    expect(home.films, 3);
    expect(home.episodes, 5); // le pilote vu par deux ne compte qu'une fois
    expect(home.bestMonth, 6); // juillet
    expect(VjodYear.monthNames[home.bestMonth], 'juillet');
    final nobody = VjodYear.of(plays, year: 2026, who: 'Inconnu');
    expect(nobody.isEmpty, isTrue);
    expect(nobody.people, isNotEmpty);
  });

  test('pour l’instant, seul ava88 la voit', () {
    expect(VjodYear.allowedFor('ava88'), isTrue);
    expect(VjodYear.allowedFor(' Ava88 '), isTrue);
    expect(VjodYear.allowedFor('Pauline'), isFalse);
    expect(VjodYear.allowedFor(null), isFalse);
  });

  test('profils, dates et comparaisons', () {
    expect(YearPersona.ofHour(7), YearPersona.earlyBird);
    expect(YearPersona.ofHour(14), YearPersona.afternoon);
    expect(YearPersona.ofHour(21), YearPersona.evening);
    expect(YearPersona.ofHour(2), YearPersona.nightOwl);
    expect(VjodYear.day(DateTime(2026, 3, 1)), '1er mars');
    expect(VjodYear.day(DateTime(2026, 12, 24)), '24 décembre');
    expect(VjodYear.yearFor(DateTime(2026, 12, 19)), 2026);
    expect(VjodYear.yearFor(DateTime(2027, 1, 5)), 2026);
    expect(VjodYear.yearFor(DateTime(2027, 2, 1)), 2027);
    expect(VjodYear.compare(312), 'soit 13 jours entiers devant l’écran');
    expect(VjodYear.compare(60), 'soit 2,5 jours entiers devant l’écran');
    expect(VjodYear.compare(10), 'de quoi enchaîner 5 films de 2 heures');
    expect(VjodYear.query(2026), contains("DateCreated >= '2026-01-01' AND DateCreated < '2027-01-01'"));
  });

  test('demande à Jellyfin, et les refus', () async {
    final client = MockClient((req) async {
      if (req.url.path == '/Items') return http.Response(jsonEncode({'Items': []}), 200);
      expect(req.url.path, '/user_usage_stats/submit_custom_query');
      expect(req.headers['X-Emby-Token'], 'T');
      expect(req.headers['Authorization'], 'MediaBrowser Token="T"');
      final b = jsonDecode(req.body) as Map;
      expect(b['ReplaceUserId'], isTrue);
      expect(b['CustomQueryString'], contains('2026-01-01'));
      return http.Response(jsonEncode({'colums': [], 'results': rows.take(3).toList()}), 200);
    });
    final (plays, e) = await VjodYear.load(baseUrl: 'https://jf', token: 'T', year: 2026, client: client);
    expect(e, isEmpty);
    expect(plays!.length, 3);
    final none = MockClient((_) async => http.Response('', 404));
    expect((await VjodYear.load(baseUrl: 'https://jf', token: 'T', year: 2026, client: none)).$2,
        contains('Playback Reporting'));
    final refused = MockClient((_) async => http.Response('', 403));
    expect((await VjodYear.load(baseUrl: 'https://jf', token: 'T', year: 2026, client: refused)).$2,
        contains('administrateurs'));
  });

  test('les ids des séries et films suivent les lectures', () {
    final plays = VjodYear.playsOf([
      ['Jon', 'Episode', 'Malcolm - s01e01 - Pilote', '1320', '2026-03-14 23:00:00', 'ep1'],
      ['Jon', 'Movie', 'Dune', '9000', '2026-03-15 21:00:00', 'mv1'],
    ]);
    final y = VjodYear.of(plays, year: 2026, who: 'Jon');
    expect(y.itemIds, {'Malcolm': 'ep1', 'Dune': 'mv1'});
    expect(VjodYear.parseUtc('2026-03-14T22:00:00.1234567Z'), DateTime.utc(2026, 3, 14, 22, 0, 0, 123, 456).toLocal());
    expect(VjodYear.parseUtc(null), isNull);
  });

  test('pour tout le monde : l’historique du profil connecté', () async {
    var calls = 0;
    final client = MockClient((req) async {
      calls++;
      expect(req.url.path, '/Users/U1/Items');
      expect(req.url.queryParameters['Filters'], 'IsPlayed');
      expect(req.url.queryParameters['SortBy'], 'DatePlayed');
      expect(req.headers['X-Emby-Token'], 'T');
      expect(req.headers['Authorization'], 'MediaBrowser Token="T"');
      return http.Response(
        jsonEncode({
          'Items': [
            {
              'Id': 'e2', 'Type': 'Episode', 'Name': 'Suite', 'SeriesName': 'Malcolm', 'ParentIndexNumber': 1,
              'IndexNumber': 2, 'RunTimeTicks': 13200000000,
              'UserData': {'LastPlayedDate': '2026-12-01T21:30:00.0000000Z', 'Played': true},
            },
            {
              'Id': 'm1', 'Type': 'Movie', 'Name': 'Dune', 'RunTimeTicks': 93600000000,
              'UserData': {'LastPlayedDate': '2026-06-01T19:00:00Z'},
            },
            // Vu l'an dernier : on s'arrête là.
            {
              'Id': 'm0', 'Type': 'Movie', 'Name': 'Vieux', 'RunTimeTicks': 72000000000,
              'UserData': {'LastPlayedDate': '2025-12-31T10:00:00Z'},
            },
          ],
        }),
        200,
      );
    });
    final (plays, e) =
        await VjodYear.loadMine(baseUrl: 'https://jf', token: 'T', userId: 'U1', who: 'Léa', year: 2026, client: client);
    expect(e, isEmpty);
    expect(calls, 1);
    expect(plays!.length, 2);
    expect(plays.first.who, 'Léa');
    expect(plays.first.itemId, 'e2');
    expect(plays.first.name, 'Malcolm - s1e2 - Suite');
    expect(plays.first.hours, closeTo(1320 / 3600, 0.001)); // 13,2 milliards de tics = 22 min
    final y = VjodYear.of(plays, year: 2026, who: 'Léa');
    expect(y.topSeries.single.$1, 'Malcolm');
    expect(y.topFilms.single.$1, 'Dune');
    expect(y.itemIds['Malcolm'], 'e2');
    final refused = MockClient((_) async => http.Response('', 401));
    expect(
      (await VjodYear.loadMine(baseUrl: 'https://jf', token: 'T', userId: 'U1', who: 'Léa', year: 2026, client: refused)).$1,
      isNull,
    );
  });

  test('images : la série de l’épisode ; musique : le premier générique trouvé', () async {
    final client = MockClient((req) async {
      if (req.url.path == '/Users/U1/Items') {
        expect(req.url.queryParameters['Ids'], 'e2,m1');
        return http.Response(
          jsonEncode({
            'Items': [
              {'Id': 'e2', 'SeriesId': 's9'},
              {'Id': 'm1'},
            ],
          }),
          200,
        );
      }
      if (req.url.path == '/Items/e2/ThemeSongs') {
        expect(req.url.queryParameters['InheritFromParent'], 'true');
        return http.Response(jsonEncode({'Items': []}), 200);
      }
      if (req.url.path == '/Items/m1/ThemeSongs') {
        return http.Response(jsonEncode({'Items': [{'Id': 'song7'}]}), 200);
      }
      return http.Response('', 404);
    });
    final art = await VjodYear.artIds(baseUrl: 'https://jf', token: 'T', userId: 'U1', ids: ['e2', 'm1', ''], client: client);
    expect(art, {'e2': 's9', 'm1': 'm1'});
    final song = await VjodYear.themeSong(
      baseUrl: 'https://jf',
      token: 'T',
      userId: 'U1',
      ids: [('Malcolm', 'e2'), ('Dune', 'm1')],
      client: client,
    );
    expect(song, ('Dune', 'song7'));
    final none = await VjodYear.themeSong(baseUrl: 'https://jf', token: 'T', userId: 'U1', ids: [('Malcolm', 'e2')], client: client);
    expect(none, isNull);
  });

  test('un Jellyfin récent qui refuse le X-Emby-Token seul répond quand même', () async {
    // Comme le serveur de Jon : 401 sans l'en-tête Authorization, même en admin.
    final strict = MockClient((req) async {
      if (req.headers['Authorization'] != 'MediaBrowser Token="T"') return http.Response('', 401);
      if (req.url.path.endsWith('submit_custom_query')) return http.Response(jsonEncode({'results': []}), 200);
      return http.Response(jsonEncode({'Items': []}), 200);
    });
    final (plays, e) = await VjodYear.load(baseUrl: 'http://j', token: 'T', year: 2026, client: strict);
    expect(e, '');
    expect(plays, isNotNull);
    final (mine, e2) =
        await VjodYear.loadMine(baseUrl: 'http://j', token: 'T', userId: 'u', who: 'ava88', year: 2026, client: strict);
    expect(e2, '');
    expect(mine, isEmpty);
  });

  test('un film relancé ou laissé ouvert ne compte pas plus que sa durée', () {
    // Le cas de Jon : « Il faut sauver le soldat Ryan » à 13 h 57 dans le mois.
    final d = DateTime(2026, 12, 18, 20);
    final ryan = [
      for (var i = 0; i < 6; i++) YearPlay('ava88', 'Movie', 'Ryan', 2.3, d.add(Duration(minutes: i * 10)), itemId: 'r'),
      YearPlay('ava88', 'Movie', 'Ryan', 1 / 120, d.add(const Duration(days: 1)), itemId: 'r'),
      YearPlay('ava88', 'Movie', 'Ryan', 1.0, d.add(const Duration(days: 2)), itemId: 'r'),
      YearPlay('juan', 'Movie', 'Ryan', 2.0, d, itemId: 'r'),
      YearPlay('ava88', 'Movie', 'Sans durée', 5.0, d, itemId: 'x'),
    ];
    final t = VjodYear.tidy(ryan, {'r': 2.83});
    double sum(String who, String name) =>
        t.where((p) => p.who == who && p.name == name).fold(0.0, (a, p) => a + p.hours);
    expect(sum('ava88', 'Ryan'), closeTo(2.83 + 1.0, 0.001));
    expect(sum('juan', 'Ryan'), closeTo(2.0, 0.001));
    expect(sum('ava88', 'Sans durée'), 5.0);
  });
}
