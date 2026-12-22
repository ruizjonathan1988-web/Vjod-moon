// VJOD 5.78 : rattraper un match commencé.
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/sport/match_catch_up.dart';

void main() {
  final kick = DateTime(2026, 12, 21, 21, 0);
  DateTime at(int min, [int sec = 0]) => kick.add(Duration(minutes: min, seconds: sec));
  // Pause vue de la 48e à la 62e minute.
  final half = [MatchBreak(at(48), at(62))];

  test('la mi-temps se saute, avec une marge de chaque côté', () {
    expect(catchUpJump(at(47), half), isNull);
    expect(catchUpJump(at(49), half), isNull, reason: 'l’image a du retard sur le stade');
    expect(catchUpJump(at(49, 30), half), at(61, 40));
    expect(catchUpJump(at(55), half), at(61, 40));
    expect(catchUpJump(at(61, 40), half), isNull, reason: 'déjà sautée');
    expect(catchUpJump(at(63), half), isNull);
  });

  test('replay du fournisseur : marges plus larges', () {
    expect(catchUpJump(at(50), half, exact: false), isNull);
    expect(catchUpJump(at(51), half, exact: false), at(60));
  });

  test('une pause courte ou inconnue ne se saute pas', () {
    expect(catchUpJump(at(50), [MatchBreak(at(48), at(51))]), isNull);
    expect(catchUpJump(at(50), const []), isNull);
  });

  test('le retard fond en accéléré et grandit quand l’image attend', () {
    const d = Duration(minutes: 10), s = Duration(seconds: 1);
    expect(catchUpDelay(d, elapsed: s * 10, played: s * 15), const Duration(minutes: 9, seconds: 55));
    expect(catchUpDelay(d, elapsed: s * 4, played: Duration.zero), const Duration(minutes: 10, seconds: 4));
    expect(catchUpDelay(d, elapsed: s, played: s * 4000), d, reason: 'l’horloge du flux a sauté');
    expect(catchUpDelay(s, elapsed: s, played: s * 5), Duration.zero);
  });

  test('proposé seulement pour un match commencé', () {
    expect(canCatchUp(live: true, start: kick, now: at(2)), isFalse);
    expect(canCatchUp(live: true, start: kick, now: at(20)), isTrue);
    expect(canCatchUp(live: false, start: kick, now: at(20)), isFalse);
  });

  test('lecture de Ma TV et mots à l’écran', () {
    final s = kick.millisecondsSinceEpoch ~/ 1000;
    final b = MatchBreak.listFrom([
      {'s': s, 'e': s + 900, 'on': true},
      {'s': s, 'e': s - 1},
      'abîmé',
    ]);
    expect(b.single.end, at(15));
    expect(MatchBreak.listFrom(null), isEmpty);
    expect(catchUpRateLabel(1.5), '×1,5');
    expect(catchUpRateLabel(2), '×2');
    expect(catchUpBehind(const Duration(seconds: 40)), 'moins d’une minute de retard');
    expect(catchUpBehind(const Duration(minutes: 12, seconds: 5)), '12 min de retard');
  });
}
