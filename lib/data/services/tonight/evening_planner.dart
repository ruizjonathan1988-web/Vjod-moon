import 'tonight_engine.dart';

/// Two titles watched one after the other, to fill the evening.
class TonightPlan {
  final TonightPick first;
  final TonightPick second;

  const TonightPlan(this.first, this.second);

  List<TonightPick> get steps => [first, second];

  /// Minutes the whole evening takes, from where the first title stands.
  int get minutes =>
      first.candidate.minutesLeft! + second.candidate.minutesLeft!;

  /// The title that says the most about the choice: the film, when an
  /// episode opens the evening.
  TonightPick get main => second;

  /// Whether the evening goes from the server's player to the IPTV's.
  bool get endsOnIptv => second.candidate.iptv != null;

  /// When each title starts and ends if the first is started at [now].
  List<({DateTime start, DateTime end})> scheduleFrom(DateTime now) {
    final middle = now.add(Duration(minutes: first.candidate.minutesLeft!));
    return [
      (start: now, end: middle),
      (
        start: middle,
        end: middle.add(Duration(minutes: second.candidate.minutesLeft!)),
      ),
    ];
  }
}

/// Puts two titles together so that they fill the time the evening leaves,
/// without going over it: an episode then a film first of all, otherwise two
/// episodes or two films.
abstract final class EveningPlanner {
  /// Under this share of the time, a chain leaves too much of it empty.
  static const minFill = 0.7;

  /// How many of the best films and episodes are tried together.
  static const _tried = 80;

  static const _fillWeight = 3.0;
  static const _episodeThenFilm = 1.0;

  /// The queue starts its second title from the beginning, so one already
  /// under way can only open the evening. And only the server says for sure
  /// that a title was watched to its end, so an IPTV film can only close it.
  static bool _canFollow(TonightPick first, TonightPick second) =>
      second.candidate.watchedMinutes == 0 && first.candidate.iptv == null;

  /// Up to [limit] chains out of [ranked], best first, that take at most
  /// [budgetMinutes]. A film is only in one of them and an episode in two at
  /// most, so asking for another evening brings another evening.
  static List<TonightPlan> plan(
    List<TonightPick> ranked, {
    required int budgetMinutes,
    int limit = 5,
  }) {
    final films = <TonightPick>[];
    final episodes = <TonightPick>[];
    for (final pick in ranked) {
      final c = pick.candidate;
      if (c.minutesLeft == null || !c.startsNow) continue;
      if (c.isMovie) {
        if (films.length < _tried) films.add(pick);
      } else if (c.inProgress && episodes.length < _tried) {
        // Only a series under way says which episode comes next.
        episodes.add(pick);
      }
    }

    final options = <({TonightPlan plan, double value})>[];
    void consider(TonightPick first, TonightPick second, double bonus) {
      if (!_canFollow(first, second)) return;
      final plan = TonightPlan(first, second);
      final fill = plan.minutes / budgetMinutes;
      if (fill > 1 || fill < minFill) return;
      options.add((
        plan: plan,
        value: (first.score + second.score) / 2 + _fillWeight * fill + bonus,
      ));
    }

    void pairUp(List<TonightPick> list) {
      for (var i = 0; i < list.length; i++) {
        for (var j = i + 1; j < list.length; j++) {
          final a = list[i];
          final b = list[j];
          // The shorter one opens, unless it can't: the other order then.
          final (short, long) =
              a.candidate.minutesLeft! <= b.candidate.minutesLeft!
              ? (a, b)
              : (b, a);
          _canFollow(short, long)
              ? consider(short, long, 0)
              : consider(long, short, 0);
        }
      }
    }

    for (final episode in episodes) {
      for (final film in films) {
        consider(episode, film, _episodeThenFilm);
      }
    }
    pairUp(episodes);
    pairUp(films);
    options.sort((a, b) => b.value.compareTo(a.value));

    final uses = <String, int>{};
    final plans = <TonightPlan>[];
    for (final option in options) {
      if (plans.length >= limit) break;
      final fresh = option.plan.steps.every(
        (s) => (uses[s.candidate.key] ?? 0) < (s.candidate.isMovie ? 1 : 2),
      );
      if (!fresh) continue;
      for (final step in option.plan.steps) {
        uses.update(step.candidate.key, (n) => n + 1, ifAbsent: () => 1);
      }
      plans.add(option.plan);
    }
    return plans;
  }
}
