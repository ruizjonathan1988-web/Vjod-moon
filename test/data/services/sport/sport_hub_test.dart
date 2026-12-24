// VJOD 5.33 : l'onglet Sport rassemble le direct, l'à venir, l'à revoir.
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/sport/sport_hub.dart';
import 'package:moonfin/data/services/vjod/ma_tv.dart' show MaTvChannel, MaTvProgram;
import 'package:moonfin/data/services/sport/sportarr_client.dart' as arr;
import 'package:moonfin/data/services/vjod/ma_tv_recordings.dart';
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

  group('L’enregistrement d’un match', () {
    final kick = DateTime(2026, 12, 14, 21);
    const canal = [tv.SportChannel(id: 'canal', number: 4, name: 'Canal+')];
    final live = match('m', kick, state: 'live', chans: canal);

    MaTvRecording rec(String title, Duration from, Duration to, {String status = 'recording', String chan = 'canal'}) =>
        MaTvRecording(
          id: title,
          channelId: chan,
          channelName: chan,
          title: title,
          start: kick.add(from),
          end: kick.add(to),
          status: status,
        );
    MaTvRecording? of(MaTvRecording r) => sportRecordingOf(live, MaTvRecordings(items: [r]));

    test('lancé dix minutes après le coup d’envoi, il est reconnu', () {
      final r = rec('PSG – OM', const Duration(minutes: 10), const Duration(hours: 2));
      expect(of(r), r);
    });

    test('prévu depuis le guide, il est reconnu aussi', () {
      final r = rec('Football : Ligue 1', const Duration(minutes: -5), const Duration(hours: 2), status: 'scheduled');
      expect(of(r), r);
    });

    test('jamais un enregistrement fini, ni une autre émission de la chaîne', () {
      const from = Duration(minutes: 10), to = Duration(hours: 2);
      expect(of(rec('PSG – OM', from, to, status: 'done')), isNull);
      expect(of(rec('PSG – OM', from, to, status: 'partial')), isNull);
      expect(of(rec('Le film du soir', from, to)), isNull);
      expect(of(rec('PSG – OM', from, to, chan: 'tf1')), isNull);
    });

    test('le match d’avant sur la même chaîne n’est pas celui-ci', () {
      final before = tv.SportEvent(
        id: 'avant', sport: 'football', sportName: 'Football', competition: 'Ligue 1', country: 'France',
        home: 'Lyon', away: 'Nice', start: kick.subtract(const Duration(hours: 2)), state: 'end', channels: canal,
      );
      final r = rec('Lyon – Nice', const Duration(hours: -2), const Duration(hours: 1, minutes: 30));
      expect(sportRecordingOf(live, MaTvRecordings(items: [r]), day: [before, live]), isNull);
      expect(sportRecordingOf(before, MaTvRecordings(items: [r]), day: [before, live]), r);
    });

    test('la marge de l’émission d’avant ne compte pas pour ce match', () {
      expect(of(rec('Téléfoot', const Duration(hours: -1), const Duration(minutes: 10))), isNull);
    });

    test('un autre PSG – OM, des semaines plus tard, n’est pas celui-ci', () {
      expect(of(rec('PSG – OM', const Duration(days: 30), const Duration(days: 30, hours: 2), status: 'scheduled')), isNull);
    });

    test('un match qui dure garde une heure devant lui ; sinon la durée du sport', () {
      final planned = kick.add(sportRecordLength('football'));
      expect(sportRecordEnd(live, kick.add(const Duration(minutes: 10))), planned);
      final late = kick.add(const Duration(hours: 3));
      expect(sportRecordEnd(live, late), late.add(const Duration(hours: 1)));
      expect(sportRecordEnd(match('m', kick, chans: canal), kick.subtract(const Duration(hours: 5))), planned);
    });
  });

  test('Recherche : une panne de Sportarr ne se lit pas « Rien trouvé »', () {
    expect(sportSearchNote(query: 'ufc', error: 'Sportarr est injoignable.', found: false), 'Sportarr est injoignable.');
    expect(sportSearchNote(query: 'ufc', error: null, found: false), 'Rien trouvé pour « ufc ».');
    expect(sportSearchNote(query: 'ufc', error: null, found: true), isNull);
    expect(sportSearchNote(query: null, error: null, found: false), startsWith('Tape le nom'));
  });

  test('la grille de Sport garde les lignes d’avant', () {
    expect(sportCardLines(const [], 1000, 15), isEmpty);
    expect(sportCardLines(List.filled(7, 300), 1152, 15), [3, 3, 1]);
    // Juste la place : la carte reste sur la ligne.
    expect(sportCardLines(List.filled(4, 300), 930, 15), [3, 1]);
    // La petite carte « Tous les matchs du jour » complète la ligne.
    expect(sportCardLines([300, 300, 300, 180], 1152, 15), [4]);
    // Trop étroit : une carte par ligne quand même.
    expect(sportCardLines(List.filled(2, 300), 200, 15), [1, 1]);
  });
}
