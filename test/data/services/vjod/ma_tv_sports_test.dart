// VJOD 4.6: Sports (Ma TV 3.55). The plain decisions only.
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/vjod/ma_tv_sports.dart';

const _start = 1800000000;

Map<String, dynamic> _json({String state = 'live', Object? score = const ['2', '1'], int? minute = 67}) => {
  'id': '1',
  'sport': 'football',
  'sportName': 'Football',
  'comp': 'Ligue 1',
  'country': 'France',
  'home': 'Paris SG',
  'away': 'Marseille',
  'start': _start,
  'state': state,
  'score': score,
  'minute': minute,
  'odds': {'1': 1.35, 'N': 4.6, '2': 9},
  'last': {'text': 'But de Marseille', 'min': 64, 'at': _start + 3840},
  'chans': [
    {'id': 'canal', 'num': 4, 'name': 'Canal+'},
  ],
};

void main() {
  group('lecture de Ma TV', () {
    test('un match en cours', () {
      final e = SportEvent.fromJson(_json());
      expect(e.live, isTrue);
      expect(e.scoreText, '2 \u2013 1');
      expect(e.clockText, '67\u2019');
      expect(e.odds, {'1': 1.35, 'N': 4.6, '2': 9.0});
      expect(e.last!.label, 'But de Marseille (64\u2019)');
      expect(e.channels.single.name, 'Canal+');
    });

    test('avant le coup d\'envoi : l\'heure, pas de score', () {
      final e = SportEvent.fromJson(_json(state: 'pre', score: null, minute: null));
      expect(e.scoreText, isEmpty);
      expect(e.clockText, matches(RegExp(r'^\d\d:\d\d$')));
    });

    test('tennis : les jeux de chaque set', () {
      final e = SportEvent.fromJson({
        ..._json(),
        'sets': [
          [6, 3],
          [4, 5],
        ],
      });
      expect(e.scoreText, '6-4 3-5');
    });

    test('réponse vide ou abîmée : rien, sans erreur', () {
      final s = MaTvSports.fromJson({'events': 'abîmé', 'sports': null});
      expect(s.events, isEmpty);
      expect(s.source, isNull);
    });
  });

  group('choix du profil', () {
    test('équipe suivie, avec ou sans accents ni majuscules', () {
      final e = SportEvent.fromJson(_json());
      expect(followsTeam(e, 'marseille'), isTrue);
      expect(followsTeam(e, 'Paris SG'), isTrue);
      expect(followsTeam(e, 'Lyon'), isFalse);
      expect(followsTeam(e, ''), isFalse);
    });

    test('suivre une équipe ne suit pas les épreuves sans adversaire', () {
      final race = SportEvent.fromJson({..._json(), 'home': 'Grand Prix de Monaco', 'away': ''});
      expect(followsTeam(race, 'Marseille'), isFalse);
      expect(followsTeam(race, 'Grand Prix de Monaco'), isTrue);
    });

    test('jamais de cotes en mode enfants', () {
      expect(showSportOdds(wanted: true, kids: false), isTrue);
      expect(showSportOdds(wanted: true, kids: true), isFalse);
      expect(showSportOdds(wanted: false, kids: false), isFalse);
    });

    test('ajouter puis retirer un sport ou une équipe', () {
      var raw = toggleInList('', 'tennis', ',');
      expect(raw, 'tennis');
      raw = toggleInList(raw, 'football', ',');
      expect(splitList(raw, ','), ['tennis', 'football']);
      expect(toggleInList(raw, 'TENNIS', ','), 'football');
    });
  });

  group('coup d\'envoi', () {
    final live = SportEvent.fromJson(_json());

    test('prévenu une fois, quand le match passe en direct', () {
      expect(kickOffs({'1': 'pre'}, [live], reminders: {'1'}, teams: const []), [live]);
      expect(kickOffs({'1': 'live'}, [live], reminders: {'1'}, teams: const []), isEmpty);
      expect(kickOffs({}, [live], reminders: {'1'}, teams: const []), isEmpty, reason: 'première lecture : rien');
    });

    test('une équipe suivie suffit, sinon rien', () {
      expect(kickOffs({'1': 'pre'}, [live], reminders: const {}, teams: ['Marseille']), [live]);
      expect(kickOffs({'1': 'pre'}, [live], reminders: const {}, teams: ['Lyon']), isEmpty);
    });
  });

  group('VJOD 5.37 : suivre une équipe, une compétition ou un joueur', () {
    final match = SportEvent.fromJson(_json());

    test('une compétition suivie prend tous ses matchs', () {
      expect(followsTeam(match, sportFollowKey(SportFollowKind.league, 'Ligue 1')), isTrue);
      expect(followsTeam(match, sportFollowKey(SportFollowKind.league, 'Top 14')), isFalse);
    });

    test('suivre l’équipe « France » ne prend pas toute une compétition française', () {
      expect(followsTeam(match, 'France'), isFalse);
    });

    test('un joueur se reconnaît dans un des deux camps', () {
      final fight = SportEvent.fromJson({..._json(), 'home': 'Ciryl Gane', 'away': 'Tom Aspinall', 'comp': 'UFC'});
      expect(followsTeam(fight, sportFollowKey(SportFollowKind.player, 'Ciryl Gane')), isTrue);
      expect(followsTeam(match, sportFollowKey(SportFollowKind.player, 'Ciryl Gane')), isFalse);
    });

    test('libellés et noms envoyés à Ma TV', () {
      final follows = ['Paris SG', 'ligue:Ligue 1', 'joueur:Ciryl Gane'];
      expect(follows.map(sportFollowLabel), ['Paris SG', 'Ligue 1', 'Ciryl Gane']);
      expect(follows.map(sportFollowKind), [SportFollowKind.team, SportFollowKind.league, SportFollowKind.player]);
      expect(sportServerTeams(follows, {'12', '34'}).first, 'rappel:12,34');
      expect(sportServerTeams(follows), ['Paris SG', 'Ciryl Gane', 'ligue:Ligue 1']);
    });
  });

  group('VJOD 5.54 : coup d’envoi programmé sur le téléphone', () {
    final soon = SportEvent.fromJson(_json(state: 'pre', score: null, minute: null));

    test('un match à venir d’une équipe ou d’une ligue suivie se programme', () {
      final before = soon.start.subtract(const Duration(hours: 2));
      expect(kickOffsToSchedule([soon], before, reminders: const {}, teams: ['Marseille']), [soon]);
      expect(kickOffsToSchedule([soon], before, reminders: const {},
          teams: [sportFollowKey(SportFollowKind.league, 'Ligue 1')]), [soon]);
      expect(kickOffsToSchedule([soon], before, reminders: {'1'}, teams: const []), [soon]);
      expect(kickOffsToSchedule([soon], before, reminders: const {}, teams: ['Lyon']), isEmpty);
    });

    test('ni un match passé, ni un match en cours, ni un match trop lointain', () {
      final after = soon.start.add(const Duration(minutes: 1));
      expect(kickOffsToSchedule([soon], after, reminders: {'1'}, teams: const []), isEmpty);
      final live = SportEvent.fromJson(_json());
      expect(kickOffsToSchedule([live], live.start.subtract(const Duration(hours: 1)),
          reminders: {'1'}, teams: const []), isEmpty);
      final far = soon.start.subtract(const Duration(days: 3));
      expect(kickOffsToSchedule([soon], far, reminders: {'1'}, teams: const []), isEmpty);
    });
  });
}
