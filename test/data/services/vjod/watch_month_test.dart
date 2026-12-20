// VJOD 4.27 : le mois à la maison, d'après Playback Reporting.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moonfin/data/services/vjod/watch_month.dart';

void main() {
  test('les épisodes se rangent sous leur série', () {
    expect(WatchMonth.seriesOf('Malcolm - s07e20 - Le grand jour'), 'Malcolm');
    expect(WatchMonth.seriesOf('Koh-Lanta - S25E10'), 'Koh-Lanta');
    expect(WatchMonth.hours(0.5), '30 min');
    expect(WatchMonth.hours(12.5), '12 h 30');
  });

  test('heures par personne, séries et films', () async {
    final client = MockClient((req) async {
      if (req.url.path == '/Items') {
        // Interstellar dure 2 h 49 ; les épisodes, pas de durée connue.
        expect(req.headers['Authorization'], 'MediaBrowser Token="T"');
        return http.Response(jsonEncode({'Items': [{'Id': 'i1', 'RunTimeTicks': 10140 * 10000000}]}), 200);
      }
      expect(req.url.path, '/user_usage_stats/submit_custom_query');
      expect(req.headers['X-Emby-Token'], 'T');
      expect(req.headers['Authorization'], 'MediaBrowser Token="T"');
      expect((jsonDecode(req.body) as Map)['ReplaceUserId'], isTrue);
      return http.Response(
        jsonEncode({
          'colums': ['UserId', 'ItemType', 'ItemName', 'PlayDuration', 'DateCreated', 'ItemId'],
          'results': [
            ['Jon', 'Episode', 'Malcolm - s07e20 - Le grand jour', '1320', '2026-12-01 20:00:00', 'e1'],
            ['Jon', 'Episode', 'Malcolm - s07e21 - Suite', '1320', '2026-12-01 20:30:00', 'e2'],
            ['Pauline', 'Movie', 'Interstellar', '10140', '2026-12-02 20:00:00', 'i1'],
            // Relancé le même soir : ne compte plus.
            ['Pauline', 'Movie', 'Interstellar', '9000', '2026-12-02 23:00:00', 'i1'],
            // Un essai de 30 secondes : ne compte pas.
            ['Pauline', 'Movie', 'Interstellar', '30', '2026-12-03 20:00:00', 'i1'],
            ['Pauline', 'Episode', 'Malcolm - s01e01 - Pilote', '1260', '2026-12-04 20:00:00', 'e3'],
          ],
        }),
        200,
      );
    });
    final (m, e) = await WatchMonth.load(baseUrl: 'https://jf', token: 'T', client: client);
    expect(e, isEmpty);
    expect(m!.people.first.$1, 'Pauline');
    expect(m.series.single.$1, 'Malcolm');
    expect(m.series.single.$2, closeTo(1.083, 0.01));
    expect(m.films.single.$1, 'Interstellar');
    expect(m.films.single.$2, closeTo(10140 / 3600, 0.01));
    expect(WatchMonth.hours(m.totalHours), '3 h 54');
  });

  test('sans le module ou sans droits', () async {
    final none = MockClient((_) async => http.Response('', 404));
    expect((await WatchMonth.load(baseUrl: 'https://jf', token: 'T', client: none)).$2, contains('Playback Reporting'));
    final refused = MockClient((_) async => http.Response('', 403));
    expect((await WatchMonth.load(baseUrl: 'https://jf', token: 'T', client: refused)).$2, contains('administrateurs'));
  });
}
