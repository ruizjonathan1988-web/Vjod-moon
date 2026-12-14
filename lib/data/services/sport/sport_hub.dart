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
  kept.sort((a, b) {
    if (a.live != b.live) return a.live ? -1 : 1;
    return a.start.compareTo(b.start);
  });
  return kept;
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
      if (e.clockText.isNotEmpty) e.clockText,
      if (e.scoreText.isNotEmpty) e.scoreText,
    ].join(' · ');
  }
  return [
    sportWhen(e.start, now),
    if (e.channels.isNotEmpty) e.channels.first.name,
  ].join(' · ');
}
