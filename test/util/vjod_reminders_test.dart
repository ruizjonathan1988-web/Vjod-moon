import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/vjod_reminders.dart';

void main() {
  group('VJOD 5.54 : rappel du 10 du mois', () {
    test('le prochain rappel tombe le 10 à 18 h', () {
      expect(nextContributionReminder(DateTime(2026, 12, 3, 9)), DateTime(2026, 12, 10, 18));
      expect(nextContributionReminder(DateTime(2026, 12, 10, 17, 59)), DateTime(2026, 12, 10, 18));
      expect(nextContributionReminder(DateTime(2026, 12, 10, 18)), DateTime(2027, 1, 10, 18));
      expect(nextContributionReminder(DateTime(2026, 12, 20)), DateTime(2027, 1, 10, 18));
    });

    test('le bandeau TV ne passe qu’une fois, entre le 10 au soir et le 15', () {
      expect(contributionBannerDue(DateTime(2026, 12, 9, 20), null), isFalse);
      expect(contributionBannerDue(DateTime(2026, 12, 10, 12), null), isFalse);
      expect(contributionBannerDue(DateTime(2026, 12, 10, 18), null), isTrue);
      expect(contributionBannerDue(DateTime(2026, 12, 14, 8), '2026-11'), isTrue);
      expect(contributionBannerDue(DateTime(2026, 12, 14, 8), '2026-12'), isFalse);
      expect(contributionBannerDue(DateTime(2026, 12, 16, 20), null), isFalse);
      expect(monthKey(DateTime(2027, 1, 10)), '2027-01');
    });

    test('5.55 : la carte revient jusqu’à « C’est fait », du 10 au soir à la fin du mois', () {
      expect(contributionCardDue(DateTime(2026, 12, 9, 20), null), isFalse);
      expect(contributionCardDue(DateTime(2026, 12, 10, 12), null), isFalse);
      expect(contributionCardDue(DateTime(2026, 12, 10, 18), null), isTrue);
      expect(contributionCardDue(DateTime(2026, 12, 28, 9), '2026-11'), isTrue);
      expect(contributionCardDue(DateTime(2026, 12, 28, 9), '2026-12'), isFalse);
      expect(contributionCardDue(DateTime(2027, 1, 10, 18), '2026-12'), isTrue);
    });

    test('l’image de Pop est bien livrée (TV et alerte du téléphone)', () {
      expect(File('assets/images/vjod_rappel_serveur.webp').existsSync(), isTrue);
      expect(File('android/app/src/main/res/drawable-nodpi/vjod_rappel_serveur.jpg').existsSync(), isTrue);
      expect(File('android/app/src/main/res/raw/keep.xml').readAsStringSync(), contains('vjod_rappel_serveur'));
    });

    test('le message parle du 13', () {
      expect(contributionTitle, isNotEmpty);
      expect(contributionBody, contains('13'));
    });
  });

  group('VJOD 5.54 : nouvel épisode d’une série suivie', () {
    final since = DateTime.utc(2026, 12, 17, 12);
    Map<String, dynamic> ep(String id, String series, int s, int e, String created, {bool played = false}) => {
          'Id': id,
          'SeriesId': series,
          'SeriesName': series == 'a' ? 'Ici tout commence' : 'Autre',
          'ParentIndexNumber': s,
          'IndexNumber': e,
          'Name': 'Épisode $e',
          'DateCreated': created,
          'UserData': {'Played': played},
        };

    test('seulement les séries suivies, après la dernière fois, pas encore vues', () {
      final alerts = newEpisodeAlerts([
        ep('1', 'a', 2, 5, '2026-12-17T13:00:00.0000000Z'),
        ep('2', 'b', 1, 1, '2026-12-17T13:00:00.0000000Z'),
        ep('3', 'a', 2, 4, '2026-12-17T11:00:00.0000000Z'),
        ep('4', 'a', 2, 6, '2026-12-17T14:00:00.0000000Z', played: true),
      ], {'a'}, since, known: {'3'});
      expect(alerts, hasLength(1));
      expect(alerts.single.title, 'Nouvel épisode : Ici tout commence');
      expect(alerts.single.body, 'S02E05 · Épisode 5');
      expect(alerts.single.episodeId, '1');
    });

    test('un épisode apparu après sa date d’ajout (début du téléchargement) n’est pas perdu', () {
      final tard = ep('9', 'a', 2, 7, '2026-12-17T11:50:00Z');
      expect(newEpisodeAlerts([tard], {'a'}, since).single.episodeId, '9');
      // Au passage suivant, il est connu ; sa meilleure version aussi.
      final known = rememberEpisodes(const [], [tard]).toSet();
      expect(newEpisodeAlerts([tard], {'a'}, since, known: known), isEmpty);
      expect(newEpisodeAlerts([ep('10', 'a', 2, 7, '2026-12-17T20:00:00Z')], {'a'}, since, known: known), isEmpty);
    });

    test('au-delà de cinq séries, les autres sont nommées dans une seule alerte', () {
      final all = [
        for (var i = 0; i < 7; i++)
          NewEpisodeAlert(seriesId: '$i', seriesName: 'Série $i', episodeId: '$i', count: 1, label: ''),
      ];
      final split = splitEpisodeAlerts(all);
      expect(split.shown, hasLength(5));
      expect(split.others, 'Série 5, Série 6');
      expect(splitEpisodeAlerts(all.take(5).toList()).others, isNull);
    });

    test('la mémoire des épisodes reste courte et garde les plus récents', () {
      final known = rememberEpisodes([for (var i = 0; i < 400; i++) 'x$i'], [ep('9', 'a', 2, 7, '')]);
      expect(known, hasLength(400));
      expect(known, containsAll(['9', 'a:2x7', 'x399']));
    });

    test('plusieurs épisodes d’une série = une seule alerte, le plus ancien d’abord', () {
      final alerts = newEpisodeAlerts([
        ep('7', 'a', 3, 2, '2026-12-17T15:00:00Z'),
        ep('6', 'a', 3, 1, '2026-12-17T15:00:00Z'),
      ], {'a'}, since);
      expect(alerts.single.count, 2);
      expect(alerts.single.title, '2 nouveaux épisodes : Ici tout commence');
      expect(alerts.single.episodeId, '6');
    });
  });
}
