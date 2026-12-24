// VJOD 5.77 : « Zéro spoiler ». Le score d'un match que la maison enregistre
// reste caché partout (Sport, Accueil, matchs du jour, lecteur) tant que ce
// profil n'a pas vu l'enregistrement. « Voir le score » le montre quand même.
// Les décisions sont de simples fonctions, testées sans appareil.
import 'package:get_it/get_it.dart';

import '../../../preference/user_preferences.dart';
import '../vjod/ma_tv_recordings.dart';
import '../vjod/ma_tv_sports.dart';

/// Ce qu'on garde en mémoire : un score demandé, un enregistrement vu.
String scoreShownKey(SportEvent e) => 'match:${e.id}';
String recordingSeenKey(String recordingId) => 'rec:$recordingId';

String _fold(String s) => s
    .toLowerCase()
    .replaceAll(RegExp('[éèêë]'), 'e')
    .replaceAll(RegExp('[àâä]'), 'a')
    .replaceAll(RegExp('[îï]'), 'i')
    .replaceAll(RegExp('[ôö]'), 'o')
    .replaceAll(RegExp('[ûüù]'), 'u')
    .replaceAll('ç', 'c')
    .replaceAll(RegExp('[^a-z0-9]+'), ' ')
    .trim();

/// L'enregistrement [r] contient-il le match [e] ? Son titre nomme les deux
/// camps (enregistré depuis Sport), ou il couvre la chaîne du match pendant
/// une bonne partie de la première heure.
bool recordingHoldsMatch(MaTvRecording r, SportEvent e) {
  if (r.failed) return false;
  final from = r.start.isAfter(e.start) ? r.start : e.start;
  final firstHour = e.start.add(const Duration(hours: 1));
  final to = r.end.isBefore(firstHour) ? r.end : firstHour;
  final common = to.difference(from);
  if (e.channels.any((c) => c.id == r.channelId) && common >= const Duration(minutes: 20)) return true;
  final home = _fold(e.home), away = _fold(e.away);
  if (home.isEmpty || away.isEmpty) return false;
  final text = ' ${_fold('${r.title} ${r.subtitle}')} ';
  return text.contains(' $home ') &&
      text.contains(' $away ') &&
      r.end.isAfter(e.start) &&
      r.start.isBefore(e.start.add(const Duration(hours: 4)));
}

/// Vu : la lecture est arrivée aux neuf dixièmes de ce qui devait être
/// enregistré (après, il ne reste que la marge et les pubs).
bool recordingSeenAt(MaTvRecording r, Duration position) {
  final planned = r.end.difference(r.start);
  return planned > Duration.zero && position.inSeconds >= planned.inSeconds * 0.9;
}

/// Ce qu'il faut pour décider, lu une fois par affichage.
class ScoreGuard {
  final bool on;
  final Set<String> shown;
  final List<MaTvRecording> recordings;

  /// Faux tant que Ma TV n'a pas dit ce qui est enregistré : par prudence, un
  /// match commencé garde alors son score caché.
  final bool known;

  const ScoreGuard({this.on = true, this.shown = const {}, this.recordings = const [], this.known = true});

  /// Le réglage du profil et la dernière liste d'enregistrements connue.
  factory ScoreGuard.read({MaTvRecordings? recordings}) {
    final p = _prefs;
    final list = recordings ?? MaTvRecorder.last;
    return ScoreGuard(
      on: p?.get(UserPreferences.vjodSportsHideScores) ?? true,
      shown: splitList(p?.get(UserPreferences.vjodSportsScoresShown) ?? '', '|').toSet(),
      recordings: list?.items ?? const [],
      known: list != null,
    );
  }

  static UserPreferences? get _prefs {
    final getIt = GetIt.instance;
    return getIt.isRegistered<UserPreferences>() ? getIt<UserPreferences>() : null;
  }

  /// Le score de [e] doit-il rester caché ?
  bool hides(SportEvent e) {
    if (!on || e.state == 'pre' || shown.contains(scoreShownKey(e))) return false;
    if (!known) return true;
    final mine = [for (final r in recordings) if (recordingHoldsMatch(r, e)) r];
    return mine.isNotEmpty && !mine.any((r) => shown.contains(recordingSeenKey(r.id)));
  }

  /// [e] tel qu'on peut le montrer : sans rien qui dise où en est le match.
  SportEvent safe(SportEvent e) => hides(e) ? e.withoutScore() : e;

  static Future<void> setOn(bool v) async => _prefs?.set(UserPreferences.vjodSportsHideScores, v);

  static Future<void> showScore(SportEvent e) => _remember(scoreShownKey(e));

  static Future<void> markSeen(String recordingId) => _remember(recordingSeenKey(recordingId));

  static Future<void> _remember(String key) async {
    final p = _prefs;
    if (p == null) return;
    final items = splitList(p.get(UserPreferences.vjodSportsScoresShown), '|');
    if (items.contains(key)) return;
    items.add(key);
    // Les plus vieux s'en vont : les enregistrements ne durent que 7 jours.
    await p.set(
      UserPreferences.vjodSportsScoresShown,
      joinList(items.length > 80 ? items.sublist(items.length - 80) : items, '|'),
    );
  }
}

final _scoreInTitle = RegExp(r'(?<![\d/.:-])(\d{1,3})\s?[-–:]\s?(\d{1,3})(?![\d/.:-]|\s?(?:e|ème|h)\b)');

final _numbered = RegExp(
  r'(ligue|league|formule|formula|top|pro|groupe|group|journée|jour|day|match|manche|étape|stage|round|ufc|saison|season)\s*$',
  caseSensitive: false,
);

/// Un titre « À revoir » sans son score : « PSG 2-1 OM » devient « PSG – OM ».
/// Une saison (« 25-26 ») et une heure (« 20:45 ») restent.
String titleWithoutScore(String title) => title.replaceAllMapped(_scoreInTitle, (m) {
  final a = int.parse(m[1]!), b = int.parse(m[2]!);
  final text = m[0]!;
  if (text.contains(':') && m[2]!.length == 2) return text;
  if (a >= 20 && b == a + 1) return text;
  // « Ligue 1 - 12 décembre », « Formule 1 - 24 Heures » : pas un score.
  if (text.contains(' ') && _numbered.hasMatch(title.substring(0, m.start))) return text;
  return '–';
}).replaceAll(RegExp(r'\s*\(–\)'), '');
