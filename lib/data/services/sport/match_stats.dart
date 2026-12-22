// VJOD 5.80 : le détail d'un match en direct (Ma TV 3.135), pour le téléphone
// en 2e écran : corners et cartons, score par période, heure de chaque but.

class MatchStat {
  final String label;
  final int home;
  final int away;

  const MatchStat(this.label, this.home, this.away);
}

class MatchGoal {
  final DateTime at;
  final bool home;
  final String score;

  const MatchGoal({required this.at, required this.home, required this.score});
}

class MatchStats {
  final List<MatchStat> stats;
  final List<(int, int)> periods;
  final List<MatchGoal> goals;

  const MatchStats({this.stats = const [], this.periods = const [], this.goals = const []});

  bool get isEmpty => stats.isEmpty && periods.isEmpty && goals.isEmpty;

  factory MatchStats.fromJson(Map<String, dynamic> j) {
    int? n(Object? v) => v is num ? v.toInt() : null;
    final stats = <MatchStat>[];
    final periods = <(int, int)>[];
    final goals = <MatchGoal>[];
    if (j['stats'] case final List list) {
      for (final s in list) {
        if (s is! Map) continue;
        final h = n(s['h']), a = n(s['a']);
        final label = s['k']?.toString() ?? '';
        if (h != null && a != null && label.isNotEmpty) stats.add(MatchStat(label, h, a));
      }
    }
    if (j['periods'] case final List list) {
      for (final p in list) {
        if (p is! List || p.length != 2) continue;
        final h = n(p[0]), a = n(p[1]);
        if (h != null && a != null) periods.add((h, a));
      }
    }
    if (j['goals'] case final List list) {
      for (final g in list) {
        if (g is! Map) continue;
        final at = n(g['at']);
        final score = g['score'];
        if (at == null || at <= 0 || score is! List || score.length != 2) continue;
        goals.add(MatchGoal(
          at: DateTime.fromMillisecondsSinceEpoch(at * 1000),
          home: g['side'] == 'h',
          score: '${score[0]} – ${score[1]}',
        ));
      }
    }
    return MatchStats(stats: stats, periods: periods, goals: goals);
  }
}
