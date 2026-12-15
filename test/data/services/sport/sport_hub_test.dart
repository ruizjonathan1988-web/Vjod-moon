// VJOD 5.33 : l'onglet Sport rassemble le direct, l'à venir, l'à revoir.
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/sport/sport_hub.dart';
import 'package:moonfin/data/services/vjod/ma_tv.dart' show MaTvChannel, MaTvProgram;
import 'package:moonfin/data/services/sport/sportarr_client.dart' as arr;
import 'package:moonfin/data/services/vjod/ma_tv_sports.dart' as tv;

tv.SportEvent match(String id, DateTime start, {String state = 'pre', List<tv.SportChannel> chans = const []}) =>
    tv.SportEvent(
      id: id,
      sport: 'football',
      sportName: 'Football',
      competition: 'Ligue 1',
      country: 'France',
      home: 'PSG',
      away: 'OM',
      start: start,
      state: state,
      channels: chans,
    );

void main() {
  final now = DateTime(2026, 12, 14, 20, 0);

  group('En direct et aujourd’hui', () {
    test('les matchs en cours d’abord, puis ceux du jour par heure', () {
      final row = sportLiveRow([
        match('tard', DateTime(2026, 12, 14, 22, 0)),
        match('direct', DateTime(2026, 12, 14, 19, 0), state: 'live'),
        match('tot', DateTime(2026, 12, 14, 21, 0)),
      ], now);
      expect([for (final e in row) e.id], ['direct', 'tot', 'tard']);
    });

    test('ni les matchs finis, ni ceux de demain', () {
      final row = sportLiveRow([
        match('fini', DateTime(2026, 12, 14, 15, 0), state: 'end'),
        match('demain', DateTime(2026, 12, 15, 20, 0)),
        match('ce soir', DateTime(2026, 12, 14, 21, 0)),
      ], now);
      expect([for (final e in row) e.id], ['ce soir']);
    });

    test('un match commencé hier et encore en cours reste', () {
      final row = sportLiveRow([match('nuit', DateTime(2026, 12, 13, 23, 30), state: 'live')], now);
      expect(row.single.id, 'nuit');
    });
  });

  group('À venir', () {
    test('seulement le futur pas encore récupéré, du plus proche au plus loin', () {
      final row = sportUpcomingRow([
        arr.SportEvent(id: 1, title: 'UFC 320', date: DateTime(2026, 12, 20, 3)),
        arr.SportEvent(id: 2, title: 'GP passé', date: DateTime(2026, 12, 1)),
        arr.SportEvent(id: 3, title: 'Déjà là', date: DateTime(2026, 12, 16), hasFile: true),
        arr.SportEvent(id: 4, title: 'PSG – OM', date: DateTime(2026, 12, 16, 21)),
      ], now);
      expect([for (final e in row) e.id], [4, 1]);
    });
  });

  group('Un seul endroit pour le sport', () {
    test('l’onglet Sport se montre avec Sportarr ou avec les matchs de Ma TV', () {
      expect(sportTabShown(kids: false, sportarr: true, maTv: false, maTvSports: false), isTrue);
      expect(sportTabShown(kids: false, sportarr: false, maTv: true, maTvSports: true), isTrue);
    });
    test('ni en mode enfant, ni quand il n’a rien à montrer', () {
      expect(sportTabShown(kids: true, sportarr: true, maTv: true, maTvSports: true), isFalse);
      expect(sportTabShown(kids: false, sportarr: false, maTv: true, maTvSports: false), isFalse);
      expect(sportTabShown(kids: false, sportarr: false, maTv: false, maTvSports: true), isFalse);
    });
  });

  test('la médiathèque Sport se reconnaît à son nom', () {
    expect(isSportLibraryName('Sport'), isTrue);
    expect(isSportLibraryName('Sports US'), isTrue);
    expect(isSportLibraryName('Films'), isFalse);
  });

  group('Quand, dit comme à la maison', () {
    test('ce soir, aujourd’hui, demain', () {
      expect(sportWhen(DateTime(2026, 12, 14, 21, 0), now), 'Ce soir 21:00');
      expect(sportWhen(DateTime(2026, 12, 14, 14, 30), now), 'Aujourd’hui 14:30');
      expect(sportWhen(DateTime(2026, 12, 15, 20, 45), now), 'Demain 20:45');
    });
    test('plus loin : le jour et la date', () {
      expect(sportWhen(DateTime(2026, 12, 19, 21, 0), now), 'Sam. 19/12 · 21:00');
    });
  });

  group('La ligne sous un match', () {
    test('en direct : la minute et le score', () {
      final e = tv.SportEvent(
        id: 'x',
        sport: 'football',
        sportName: 'Football',
        competition: 'Ligue 1',
        country: 'France',
        home: 'PSG',
        away: 'OM',
        start: DateTime(2026, 12, 14, 19),
        state: 'live',
        minute: 63,
        score: const ['2', '1'],
      );
      expect(sportLiveLine(e, now), 'En direct · 63’ · 2 – 1');
    });
    test('à venir : l’heure et la chaîne', () {
      final e = match('y', DateTime(2026, 12, 14, 21), chans: const [tv.SportChannel(id: 'c', number: 4, name: 'Canal+')]);
      expect(sportLiveLine(e, now), 'Ce soir 21:00 · Canal+');
    });
  });

  test('VJOD 5.43 : Regarder ouvre la chaîne qui passe le match', () {
    MaTvChannel ch(String id, String now) => MaTvChannel(
          id: id,
          number: 1,
          name: id,
          now: MaTvProgram(title: now, start: DateTime(2026, 12, 15, 21), end: DateTime(2026, 12, 15, 23)),
        );
    final chans = [ch('bein1', 'NBA : Lakers - Celtics'), ch('bein3', 'Ligue 1 : PSG - Marseille')];
    expect(sportBestChannel(chans, 'bein1', ['PSG', 'Marseille', 'Ligue 1']), 1);
    // Rien ne correspond : la chaîne annoncée.
    expect(sportBestChannel(chans, 'bein1', ['Lyon', 'Nantes', 'Coupe']), 0);
  });
}
