// Les coups d'envoi programmés sur le téléphone : ce qu'il faut poser,
// retirer et garder en mémoire. De simples décisions, testées sans appareil.
import 'dart:convert';

import 'ma_tv_sports.dart';

/// Une alerte posée : l'heure et la chaîne annoncées, et de quoi savoir si le
/// match est toujours suivi même quand Ma TV ne le donne plus.
class KickOffMark {
  final DateTime start;
  final String channel;
  final String home;
  final String away;
  final String competition;

  const KickOffMark({
    required this.start,
    this.channel = '',
    this.home = '',
    this.away = '',
    this.competition = '',
  });

  factory KickOffMark.of(SportEvent e) => KickOffMark(
    start: e.start,
    channel: e.channels.isEmpty ? '' : e.channels.first.id,
    home: e.home,
    away: e.away,
    competition: e.competition,
  );

  /// La même alerte, à la même heure et sur la même chaîne.
  bool sameAlert(KickOffMark o) => start.isAtSameMomentAs(o.start) && channel == o.channel;

  bool followed(String id, SportsChoices c) =>
      c.reminders.contains(id) ||
      followsAny(
        SportEvent(
          id: id,
          sport: '',
          sportName: '',
          competition: competition,
          country: '',
          home: home,
          away: away,
          start: start,
          state: 'pre',
        ),
        c.teams,
      );

  Map<String, Object> toJson() => {
    't': start.millisecondsSinceEpoch,
    'c': channel,
    'h': home,
    'a': away,
    'l': competition,
  };

  static KickOffMark? fromJson(Object? j) {
    if (j is! Map || j['t'] is! int) return null;
    return KickOffMark(
      start: DateTime.fromMillisecondsSinceEpoch(j['t'] as int),
      channel: '${j['c'] ?? ''}',
      home: '${j['h'] ?? ''}',
      away: '${j['a'] ?? ''}',
      competition: '${j['l'] ?? ''}',
    );
  }
}

/// La mémoire du téléphone, vide si elle est absente ou abîmée.
Map<String, KickOffMark> readKickOffMarks(String? raw) {
  if (raw == null || raw.isEmpty) return {};
  try {
    final j = jsonDecode(raw);
    if (j is! Map) return {};
    return {
      for (final e in j.entries)
        if (KickOffMark.fromJson(e.value) case final KickOffMark m) '${e.key}': m,
    };
  } on FormatException {
    return {};
  }
}

String writeKickOffMarks(Map<String, KickOffMark> marks) =>
    jsonEncode({for (final e in marks.entries) e.key: e.value.toJson()});

/// Une alerte passée reste en mémoire ce temps-là au plus, pour qu'un match
/// qui tarde à passer « en direct » ne soit pas annoncé deux fois.
const _rungFor = Duration(hours: 12);

/// Ce qu'il faut faire des alertes [posted] au vu des matchs [events] :
/// [add] à poser (ou à reposer : même numéro, donc jamais de doublon),
/// [cancel] à retirer, [keep] à garder en mémoire.
///
/// Une alerte dont l'heure est passée n'est jamais retirée : elle vient de
/// sonner, l'annuler l'effacerait du volet. [repost] repose tout ce qui est
/// voulu, au cas où le téléphone aurait oublié (redémarrage, arrêt forcé).
({List<SportEvent> add, List<String> cancel, Map<String, KickOffMark> keep}) kickOffPlan(
  Map<String, KickOffMark> posted,
  List<SportEvent> events,
  DateTime now,
  SportsChoices c, {
  bool repost = false,
}) {
  final want = c.on
      ? kickOffsToSchedule(events, now, reminders: c.reminders, teams: c.teams)
      : const <SportEvent>[];
  final known = {for (final e in events) e.id: e};
  final keep = {for (final e in want) e.id: KickOffMark.of(e)};
  final add = [
    for (final e in want)
      if (repost || !(posted[e.id]?.sameAlert(keep[e.id]!) ?? false)) e,
  ];
  final cancel = <String>[];
  posted.forEach((id, mark) {
    if (keep.containsKey(id)) return;
    final e = known[id];
    if (mark.start.isAfter(now)) {
      // Ma TV ne donne plus ce match (liste limitée) : il reste tant qu'il est
      // suivi. Sinon il n'est plus suivi, a déjà commencé ou est reporté.
      if (e == null && c.on && mark.followed(id, c)) {
        keep[id] = mark;
      } else {
        cancel.add(id);
      }
    } else if (e?.finished != true && now.difference(mark.start) < _rungFor) {
      keep[id] = mark;
    }
  });
  return (add: add, cancel: cancel, keep: keep);
}
