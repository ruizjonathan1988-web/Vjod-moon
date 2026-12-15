// VJOD 5.33 : la Une de Sport et les équipes à suivre.
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/sport/sport_hub.dart';
import 'package:moonfin/data/services/vjod/ma_tv_sports.dart' as tv;

tv.SportEvent ev(String id, String home, String away, int hour, {String state = 'pre'}) => tv.SportEvent(
      id: id,
      sport: 'football',
      sportName: 'Football',
      competition: 'Ligue 1',
      country: 'France',
      home: home,
      away: away,
      start: DateTime(2026, 12, 15, hour),
      state: state,
    );

void main() {
  final a = ev('a', 'Real', 'Barça', 21, state: 'live');
  final b = ev('b', 'PSG', 'OM', 21, state: 'live');
  final c = ev('c', 'Lens', 'Lille', 18);
  final d = ev('d', 'Nice', 'Monaco', 17);
  final fini = ev('f', 'Lyon', 'Nantes', 15, state: 'end');

  test('La Une : ton équipe en direct d’abord', () {
    expect(sportHeroPick([a, b, c], ['psg'])?.id, 'b');
  });
  test('La Une : sinon le premier match en direct', () {
    expect(sportHeroPick([a, b, c], ['Lens'])?.id, 'a');
  });
  test('La Une : sans direct, le prochain match (ton équipe avant)', () {
    expect(sportHeroPick([c, d, fini], const [])?.id, 'd');
    expect(sportHeroPick([c, d, fini], ['Lille'])?.id, 'c');
  });
  test('La Une : rien quand tout est fini', () {
    expect(sportHeroPick([fini], const []), isNull);
  });
  test('Équipes à suivre : celles du jour, sans celles déjà suivies', () {
    expect(sportTeamSuggestions([b, c], ['PSG']), ['OM', 'Lens', 'Lille']);
  });

  test('VJOD 5.37 : un match s’enregistre assez longtemps, jamais plus de 6 h', () {
    expect(sportRecordLength('football'), const Duration(hours: 2, minutes: 30));
    expect(sportRecordLength('tennis'), const Duration(hours: 4));
    expect(sportRecordLength('inconnu'), const Duration(hours: 3));
    for (final s in ['football', 'tennis', 'ufc_mma', 'cycling', 'rugby_union', 'basketball']) {
      expect(sportRecordLength(s) + const Duration(minutes: 5) <= const Duration(hours: 6), isTrue);
    }
  });
}
