// VJOD 5.33 : l'onglet Sport rassemble tout le sport de la maison, comme
// Films rassemble tout le cinéma :
// - « En direct » : les matchs du jour de Ma TV, avec la chaîne qui les passe ;
// - « À venir » : les prochains événements des compétitions suivies (Sportarr) ;
// - « À revoir » : ce que Sportarr a récupéré, rangé par Jellyfin ;
// - « Mes compétitions ».
// Les décisions sont de simples fonctions, testées sans appareil.
import 'package:get_it/get_it.dart';

import '../../../preference/sport_preferences.dart';
import '../../../preference/user_preferences.dart';
import '../vjod/ma_tv.dart';
import '../vjod/ma_tv_recordings.dart';
import '../vjod/ma_tv_sports.dart' as tv;
import 'sportarr_client.dart' as arr;

/// Un seul endroit pour le sport : l'onglet Sport se montre dès qu'il a
/// quelque chose à dire (les matchs du jour de Ma TV, ou Sportarr relié),
/// jamais en mode enfant. Quand il est là, TV ne garde que les chaînes et
/// laisse les matchs à Sport.
bool sportTabShown({
  required bool kids,
  required bool sportarr,
  required bool maTv,
  required bool maTvSports,
}) =>
    !kids && (sportarr || (maTv && maTvSports));

/// [sportTabShown] avec les réglages de cet appareil.
bool sportTabVisible() {
  try {
    final getIt = GetIt.instance;
    final prefs = getIt.isRegistered<UserPreferences>() ? getIt<UserPreferences>() : null;
    return sportTabShown(
      kids: prefs?.get(UserPreferences.kidsModeEnabled) ?? false,
      sportarr: getIt.isRegistered<SportPreferences>() && getIt<SportPreferences>().isConfigured,
      maTv: MaTvClient().isConfigured,
      maTvSports: prefs?.get(UserPreferences.vjodSportsOn) ?? true,
    );
  } catch (_) {
    return false;
  }
}

/// Les filtres en haut de l'onglet, dans l'ordre affiché.
enum SportFilter { all, live, upcoming, replay, mine }

/// Les matchs de Ma TV à montrer dans « En direct » : ceux qui se jouent,
/// puis ceux qui restent aujourd'hui, du plus proche au plus lointain. Les
/// matchs finis n'y sont plus.
List<tv.SportEvent> sportLiveRow(Iterable<tv.SportEvent> events, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final tomorrow = today.add(const Duration(days: 1));
  final kept = [
    for (final e in events)
      if (!e.finished && (e.live || (!e.start.toLocal().isBefore(today) && e.start.toLocal().isBefore(tomorrow))))
        e,
  ];
  // VJOD 5.41 : à état égal, les grandes compétitions et les matchs
  // diffusés en France passent devant (avant : un match de basket
  // universitaire américain pouvait faire la Une).
  final weight = {for (final e in kept) e.id: sportImportance(e)};
  kept.sort((a, b) {
    if (a.live != b.live) return a.live ? -1 : 1;
    final w = (weight[b.id] ?? 0).compareTo(weight[a.id] ?? 0);
    if (w != 0) return w;
    return a.start.compareTo(b.start);
  });
  return kept;
}

final _bigCompetition = RegExp(
  r'ligue 1|ligue 2|ligue des champions|champions league|europa|conference league|premier league|la ?liga|laliga|serie a|bundesliga|coupe de france|top 14|pro d2|six nations|6 nations|champions cup|nba|euroleague|formul|\bf1\b|motogp|ufc|roland|\batp\b|\bwta\b|open d.australie|australian open|wimbledon|us open|coupe du monde|world cup|\beuro\b|olympi|tour de france|biathlon|starligue|nfl',
);
final _frenchChannel = RegExp(r'canal|bein|rmc|eurosport|equipe|france ?[2345]|tf1|m6|dazn|amazon|prime|ligue 1\+|w9|tmc|tfx');

String _foldSport(String s) => s
    .toLowerCase()
    .replaceAll(RegExp('[éèêë]'), 'e')
    .replaceAll(RegExp('[àâ]'), 'a')
    .replaceAll('’', "'");

/// Le poids d'un match pour le tri : 3 pour une grande compétition, 2 pour
/// une chaîne française qui le diffuse, 1 pour un match en France.
int sportImportance(tv.SportEvent e) {
  var w = 0;
  if (_bigCompetition.hasMatch(_foldSport('${e.competition} ${e.sportName}'))) w += 3;
  if (e.channels.any((c) => _frenchChannel.hasMatch(_foldSport(c.name)))) w += 2;
  if (_foldSport(e.country) == 'france') w += 1;
  return w;
}

/// Les événements Sportarr encore à venir, du plus proche au plus lointain.
List<arr.SportEvent> sportUpcomingRow(Iterable<arr.SportEvent> events, DateTime now) {
  final kept = [for (final e in events) if (!e.hasFile && e.date.isAfter(now)) e];
  kept.sort((a, b) => a.date.compareTo(b.date));
  return kept;
}

/// Une médiathèque Jellyfin de sport : son nom parle de sport.
bool isSportLibraryName(String name) {
  final n = name.toLowerCase();
  return n.contains('sport');
}

/// Quand, dit comme à la maison : « Ce soir 21:00 », « Demain 20:45 »,
/// « Sam. 20/12 · 21:00 ». [at] est converti à l'heure de l'appareil.
String sportWhen(DateTime at, DateTime now) {
  final t = at.toLocal();
  final hm = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  final day = DateTime(t.year, t.month, t.day);
  final today = DateTime(now.year, now.month, now.day);
  final diff = day.difference(today).inDays;
  if (diff == 0) return t.hour >= 18 ? 'Ce soir $hm' : 'Aujourd’hui $hm';
  if (diff == 1) return 'Demain $hm';
  const days = ['Lun.', 'Mar.', 'Mer.', 'Jeu.', 'Ven.', 'Sam.', 'Dim.'];
  return '${days[t.weekday - 1]} ${t.day.toString().padLeft(2, '0')}/${t.month.toString().padLeft(2, '0')} · $hm';
}

/// La ligne d'état sous un match de Ma TV : « En direct · 63’ · 2 – 1 »,
/// « Ce soir 21:00 · Canal+ ».
String sportLiveLine(tv.SportEvent e, DateTime now) {
  if (e.live) {
    return [
      'En direct',
      if (e.clockText.isNotEmpty && !e.hidden) e.clockText,
      if (e.scoreText.isNotEmpty) e.scoreText,
      if (e.hidden) 'score caché',
    ].join(' · ');
  }
  return [
    sportWhen(e.start, now),
    if (e.channels.isNotEmpty) e.channels.first.name,
  ].join(' · ');
}

/// Une équipe suivie joue dans [e] (sans tenir compte des majuscules).
bool sportFollows(tv.SportEvent e, List<String> teams) {
  final home = e.home.toLowerCase(), away = e.away.toLowerCase();
  for (final t in teams) {
    if (tv.sportFollowKind(t) != tv.SportFollowKind.team) {
      if (tv.followsTeam(e, t)) return true;
      continue;
    }
    final x = t.toLowerCase().trim();
    if (x.isEmpty) continue;
    if (home.contains(x) || away.contains(x)) return true;
  }
  return false;
}

/// La Une de l'onglet Sport (VJOD 5.33) : un match en cours de tes équipes,
/// sinon un match en cours, sinon le prochain du jour. Rien ne se lance tout
/// seul : la Une propose, l'appui décide (le garde-fou de la maquette).
tv.SportEvent? sportHeroPick(List<tv.SportEvent> today, List<String> teams) {
  final live = [for (final e in today) if (e.live) e];
  for (final e in live) {
    if (sportFollows(e, teams)) return e;
  }
  if (live.isNotEmpty) {
    // Le match en direct le plus important, le premier à poids égal.
    var best = live.first;
    for (final e in live) {
      if (sportImportance(e) > sportImportance(best)) best = e;
    }
    return best;
  }
  final soon = [for (final e in today) if (!e.live && !e.finished) e]
    ..sort((a, b) => a.start.compareTo(b.start));
  for (final e in soon) {
    if (sportFollows(e, teams)) return e;
  }
  return soon.isEmpty ? null : soon.first;
}

/// Les équipes à proposer de suivre : celles des matchs du jour qu'on ne
/// suit pas encore, chacune une fois, dans l'ordre des matchs.
List<String> sportTeamSuggestions(List<tv.SportEvent> today, List<String> teams, {int limit = 12}) {
  final followed = {for (final t in teams) t.toLowerCase().trim()};
  final seen = <String>{};
  final out = <String>[];
  for (final e in today) {
    for (final name in [e.home, e.away]) {
      final key = name.toLowerCase().trim();
      if (key.isEmpty || followed.contains(key) || !seen.add(key)) continue;
      out.add(name);
      if (out.length >= limit) return out;
    }
  }
  return out;
}

/// VJOD 5.37 : combien de temps enregistrer un match de [sport] (identifiant
/// Ma TV) après le coup d'envoi, prolongations et marge comprises.
Duration sportRecordLength(String sport) => switch (sport.toLowerCase()) {
  'football' => const Duration(hours: 2, minutes: 30),
  'rugby_union' || 'rugby_league' || 'rugby' => const Duration(hours: 2, minutes: 15),
  'basketball' || 'ice_hockey' || 'handball' || 'volleyball' => const Duration(hours: 3),
  'tennis' || 'american_football' || 'baseball' || 'cricket' => const Duration(hours: 4),
  'ufc_mma' || 'mma' || 'boxing' || 'cycling' || 'motorsport' || 'formula_1' => const Duration(hours: 5),
  _ => const Duration(hours: 3),
};

/// La fin à demander pour enregistrer [e]. Un match déjà en direct garde au
/// moins une heure devant lui : tennis en cinq manches, prolongations.
DateTime sportRecordEnd(tv.SportEvent e, DateTime now) {
  final planned = e.start.add(sportRecordLength(e.sport));
  final atLeast = now.add(const Duration(hours: 1));
  return e.live && atLeast.isAfter(planned) ? atLeast : planned;
}

/// Le titre donné à l'enregistrement d'un match depuis Sport.
String sportRecordTitle(tv.SportEvent e) => e.away.isEmpty ? e.home : '${e.home} – ${e.away}';

/// L'enregistrement prévu ou en cours de [e], ou null. D'abord celui demandé
/// depuis Sport, reconnu à son titre même lancé après le coup d'envoi ; sinon
/// celui qui couvre la première heure sur sa chaîne (fait depuis le guide) :
/// la marge de fin de l'émission d'avant ne compte pas.
/// Jamais un enregistrement fini, ni celui d'un autre match du jour ([day])
/// sur la même chaîne : « Annuler » efface ce que cette fonction rend.
MaTvRecording? sportRecordingOf(
  tv.SportEvent e,
  MaTvRecordings? recordings, {
  Iterable<tv.SportEvent> day = const [],
}) {
  if (recordings == null || e.channels.isEmpty) return null;
  final title = sportRecordTitle(e);
  final latest = sportRecordEnd(e, e.start).add(const Duration(hours: 4));
  for (final r in recordings.items) {
    if (!r.scheduled && !r.recording) continue;
    if (r.title != title || !e.channels.any((c) => c.id == r.channelId)) continue;
    if (r.end.isAfter(e.start) && r.start.isBefore(latest)) return r;
  }
  final others = {for (final o in day) if (o.id != e.id) sportRecordTitle(o)};
  return recordings.items
      .where((r) =>
          (r.scheduled || r.recording) &&
          r.covers(e.channels.first.id, e.start) &&
          r.covers(e.channels.first.id, e.start.add(const Duration(minutes: 59))) &&
          !others.contains(r.title))
      .firstOrNull;
}

/// Ce que dit la recherche d'une compétition sous le champ, ou null quand
/// les résultats parlent d'eux-mêmes. Une panne n'est pas « Rien trouvé ».
String? sportSearchNote({required String? query, required String? error, required bool found}) {
  if (query == null) return 'Tape le nom d’une compétition, puis valide.';
  if (error != null) return error;
  return found ? null : 'Rien trouvé pour « $query ».';
}

/// VJOD 5.43 : la chaîne à ouvrir pour un match. Ma TV donne les chaînes
/// annoncées, mais la première n'est pas toujours celle qui passe le match
/// (beIN Sports 1 au lieu de 3) : on prend celle dont le programme en cours
/// cite une équipe (ou, à défaut, la compétition), sinon la première.
int sportBestChannel(List<MaTvChannel> chans, String firstId, List<String> names) {
  String fold(String s) => s
      .toLowerCase()
      .replaceAll(RegExp('[éèêë]'), 'e')
      .replaceAll(RegExp('[àâä]'), 'a')
      .replaceAll(RegExp('[îï]'), 'i')
      .replaceAll(RegExp('[ôö]'), 'o')
      .replaceAll(RegExp('[ûüù]'), 'u')
      .replaceAll('ç', 'c');
  final words = [
    for (final (i, n) in names.indexed)
      for (final w in fold(n).split(RegExp(r'[^a-z0-9]+')))
        if (w.length >= 4) (w, i < 2 ? 2 : 1),
  ];
  int scoreOf(MaTvChannel c) {
    final t = fold('${c.now?.title ?? ''} ${c.now?.subtitle ?? ''}');
    var score = 0;
    for (final (w, weight) in words) {
      if (t.contains(w)) score += weight;
    }
    return score;
  }

  var best = chans.indexWhere((c) => c.id == firstId);
  if (best < 0) best = 0;
  var bestScore = chans.isEmpty ? 0 : scoreOf(chans[best]);
  for (final (i, c) in chans.indexed) {
    final score = scoreOf(c);
    if (score > bestScore) {
      bestScore = score;
      best = i;
    }
  }
  return best;
}

/// Les lignes de la grille « Sport » : combien de cartes sur chacune, chaque
/// ligne prenant tout ce qui tient dans [wide], comme un `Wrap`.
List<int> sportCardLines(List<double> widths, double wide, double gap) {
  final lines = <int>[];
  var used = 0.0;
  for (final w in widths) {
    // La même tolérance que Flutter, pour des lignes identiques.
    if (lines.isEmpty || used + gap + w - wide > 1e-10) {
      lines.add(1);
      used = w;
    } else {
      lines.last++;
      used += gap + w;
    }
  }
  return lines;
}
