import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/models/upcoming_episode_info.dart';
import 'package:moonfin/util/vjod_season_recap.dart';

void main() {
  final now = DateTime.utc(2026, 12, 23);

  AggregatedItem ep(int s, int e,
          {bool seen = true, String? overview, String? played, bool virtual = false, double? percent}) =>
      AggregatedItem(id: 's${s}e$e', serverId: 'srv', rawData: {
        'Id': 's${s}e$e',
        'Type': 'Episode',
        'ParentIndexNumber': s,
        'IndexNumber': e,
        'Overview': overview ?? 'Résumé de la saison $s, épisode $e.',
        if (virtual) 'LocationType': 'Virtual',
        'UserData': {'Played': seen, 'LastPlayedDate': ?played, 'PlayedPercentage': ?percent},
      });
  List<AggregatedItem> season(int s, int count, {bool seen = true, String? played, String? overview}) =>
      [for (var e = 1; e <= count; e++) ep(s, e, seen: seen, played: played, overview: overview)];
  UpcomingEpisodeInfo soon(int s, int e, {int days = 20}) =>
      UpcomingEpisodeInfo(seasonNumber: s, episodeNumber: e, airDate: now.add(Duration(days: days)));
  final long = '${List.filled(20, 'mot').join(' ')}. ${List.filled(20, 'Mot').join(' ')}. ${List.filled(20, 'Mot').join(' ')}.';

  group('Prêt pour la nouvelle saison : quand le proposer', () {
    test('la saison suivante sort bientôt : sa date, pas encore d’épisode', () {
      final r = SeasonRecap.of(season(1, 4), upcoming: soon(2, 1), now: now)!;
      expect(r.season, 2);
      expect(r.airDate, now.add(const Duration(days: 20)));
      expect(r.firstEpisode, isNull);
    });

    test('la saison suivante est déjà sur le serveur : son premier épisode', () {
      final r = SeasonRecap.of([...season(2, 3, seen: false), ...season(1, 4, played: '2026-06-01T20:00:00Z')], now: now)!;
      expect(r.season, 2);
      expect(r.firstEpisode?.id, 's2e1');
    });

    test('rien quand on enchaîne les saisons', () {
      expect(SeasonRecap.of([...season(1, 4, played: '2026-12-20T20:00:00Z'), ...season(2, 3, seen: false)], now: now), isNull);
    });

    test('rien si la nouvelle saison est déjà lancée', () {
      expect(SeasonRecap.of([...season(1, 4), ep(2, 1, seen: false, percent: 30)], now: now), isNull);
    });

    test('rien en milieu de saison, ni pour l’épisode de la semaine prochaine', () {
      expect(SeasonRecap.of([...season(1, 4), ep(1, 5, seen: false)], upcoming: soon(2, 1), now: now), isNull);
      expect(SeasonRecap.of(season(1, 4), upcoming: soon(1, 5), now: now), isNull);
    });

    test('rien sans suite, trop tôt, ou pour une série jamais commencée', () {
      expect(SeasonRecap.of(season(1, 4), now: now), isNull);
      expect(SeasonRecap.of(season(1, 4), upcoming: soon(2, 1, days: 90), now: now), isNull);
      expect(SeasonRecap.of(season(1, 4, seen: false), upcoming: soon(2, 1), now: now), isNull);
    });

    test('un épisode annoncé mais absent du serveur ne compte pas comme arrivé', () {
      final r = SeasonRecap.of([...season(1, 4), ep(2, 1, seen: false, virtual: true)], upcoming: soon(2, 1), now: now)!;
      expect(r.firstEpisode, isNull);
    });

    test('rien si le serveur n’a pas les résumés', () {
      expect(SeasonRecap.of(season(1, 4, overview: ''), upcoming: soon(2, 1), now: now), isNull);
    });
  });

  group('Prêt pour la nouvelle saison : le contenu', () {
    test('jamais un épisode non vu ni un épisode spécial', () {
      final r = SeasonRecap.of(
        [ep(0, 1), ep(1, 1), ep(1, 2, seen: false), ep(1, 3), ...season(2, 3, seen: false)],
        now: now,
      )!;
      expect(r.moments.map((m) => m.episode.id), ['s1e1', 's1e3']);
    });

    test('trois minutes au plus, dans l’ordre, avec le début et chaque fin de saison', () {
      final r = SeasonRecap.of(
        [for (var s = 1; s <= 3; s++) ...season(s, 10, overview: long)],
        upcoming: soon(4, 1),
        now: now,
      )!;
      expect(r.length, lessThanOrEqualTo(seasonRecapLength));
      expect(r.minutes, 3);
      final ids = [for (final m in r.moments) m.episode.id];
      expect(ids, containsAll(['s1e1', 's1e10', 's2e10', 's3e1', 's3e10']));
      expect(ids.toSet().length, ids.length);
      final order = [for (final m in r.moments) m.season * 100 + m.number];
      expect(order, [...order]..sort());
    });

    test('une série de quinze saisons tient aussi dans la durée', () {
      final r = SeasonRecap.of(
        [for (var s = 1; s <= 15; s++) ...season(s, 22, overview: long)],
        upcoming: soon(16, 1),
        now: now,
      )!;
      expect(r.length, lessThanOrEqualTo(seasonRecapLength));
      expect(r.moments.last.episode.id, 's15e22');
    });

    test('un long résumé s’arrête à la fin d’une phrase, sans balises', () {
      final r = SeasonRecap.of(season(1, 2, overview: '<p>$long</p>'), upcoming: soon(2, 1), now: now)!;
      expect(r.moments.first.text, '${List.filled(20, 'mot').join(' ')}. ${List.filled(20, 'Mot').join(' ')}.');
    });

    test('une seule phrase interminable est coupée proprement', () {
      final r = SeasonRecap.of(season(1, 2, overview: List.filled(80, 'mot,').join(' ')), upcoming: soon(2, 1), now: now)!;
      expect(r.moments.first.text, endsWith('mot…'));
      expect(r.moments.first.text.split(' ').length, 45);
    });
  });
}
