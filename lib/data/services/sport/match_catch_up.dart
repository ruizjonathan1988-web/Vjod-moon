// VJOD 5.78 : rattraper un match commencé. Le lecteur repart du coup d'envoi
// (ou de là où on s'est arrêté), accélère, saute la mi-temps et revient au
// direct. Seule la mi-temps est sautée : Ma TV 3.134 la lit à l'horloge du
// match. Un arrêt de jeu ne l'est pas, rien ne dit de façon sûre quand le jeu
// reprend. Les décisions sont de simples fonctions, testées sans appareil.

/// Une pause vue par Ma TV : entre [start] et [end], il ne se jouait rien.
class MatchBreak {
  final DateTime start;
  final DateTime end;

  const MatchBreak(this.start, this.end);

  static MatchBreak? fromJson(Object? j) {
    if (j is! Map) return null;
    final s = j['s'], e = j['e'];
    if (s is! num || e is! num || e < s) return null;
    DateTime at(num v) => DateTime.fromMillisecondsSinceEpoch((v * 1000).round());
    return MatchBreak(at(s), at(e));
  }

  static List<MatchBreak> listFrom(Object? j) => [
    if (j is List)
      for (final e in j)
        if (fromJson(e) case final x?) x,
  ];
}

/// Les vitesses du rattrapage.
const catchUpRates = [1.5, 2.0];

/// Moins loin que ça du direct, c'est le direct.
const catchUpLiveAt = Duration(seconds: 15);

/// Un match en cours depuis assez longtemps pour qu'il y ait à rattraper.
bool canCatchUp({required bool live, required DateTime start, required DateTime now}) =>
    live && now.difference(start) >= const Duration(minutes: 3);

/// Où sauter quand l'image montre l'instant [shown], ou null.
///
/// L'image arrive après le stade (jusqu'à une minute et demie) : le saut
/// attend d'autant, pour ne jamais couper la fin de la mi-temps d'avant, et
/// s'arrête un peu avant la reprise. L'heure du replay d'un fournisseur est
/// moins juste que celle de la seedbox : marges plus larges ([exact] faux).
DateTime? catchUpJump(DateTime shown, List<MatchBreak> breaks, {bool exact = true}) {
  final lead = exact ? const Duration(seconds: 90) : const Duration(seconds: 180);
  final tail = exact ? const Duration(seconds: 20) : const Duration(seconds: 120);
  for (final b in breaks) {
    // Trop courte pour être une mi-temps : on n'y touche pas.
    if (b.end.difference(b.start) < const Duration(minutes: 5)) continue;
    final to = b.end.subtract(tail);
    if (!shown.isBefore(b.start.add(lead)) && to.difference(shown) >= const Duration(seconds: 30)) return to;
  }
  return null;
}

/// Le retard sur le direct après [elapsed], quand l'image a avancé de
/// [played] : il fond en accéléré, il grandit quand l'image attend.
Duration catchUpDelay(Duration delay, {required Duration elapsed, required Duration played}) {
  // Plus que la lecture la plus rapide ne peut avancer : l'horloge du flux a sauté.
  final most = elapsed * 2.5 + const Duration(seconds: 5);
  final ok = played < Duration.zero || played > most ? elapsed : played;
  final next = delay + elapsed - ok;
  return next < Duration.zero ? Duration.zero : next;
}

/// « ×1,5 », « ×2 ».
String catchUpRateLabel(double rate) =>
    '×${rate == rate.roundToDouble() ? rate.toStringAsFixed(0) : rate.toString().replaceAll('.', ',')}';

/// « 12 min de retard », « moins d'une minute de retard ».
String catchUpBehind(Duration d) => d.inMinutes < 1 ? 'moins d’une minute de retard' : '${d.inMinutes} min de retard';

/// À quelle distance du direct est l'image : en pause, elle s'en éloigne.
Duration seekBase(Duration delay, DateTime? pausedAt, DateTime now) =>
    pausedAt == null ? delay : delay + now.difference(pausedAt);
