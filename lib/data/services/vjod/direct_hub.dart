// VJOD 5.33 : « Direct » réunit la TV et le Replay en une seule page, au
// style de Films : ce qui passe en ce moment, ce qui vient juste après, ce
// qu'on peut rattraper, et les chaînes rangées par thème.
// Les décisions sont de simples fonctions, testées sans appareil.
import 'ma_tv.dart';

/// Les filtres en haut de Direct, dans l'ordre affiché.
enum DirectFilter { all, now, catchUp, channels }

/// Ce que montre chaque filtre.
bool directShowsNow(DirectFilter f) => f == DirectFilter.all || f == DirectFilter.now;
bool directShowsNext(DirectFilter f) => f == DirectFilter.all || f == DirectFilter.now;
bool directShowsCatchUp(DirectFilter f) => f == DirectFilter.all || f == DirectFilter.catchUp;
bool directShowsChannels(DirectFilter f) => f == DirectFilter.all || f == DirectFilter.channels;

/// The channels of « En ce moment »: those with a programme on at [now],
/// in the order given (favourites, then recent ones), each once.
List<MaTvChannel> directNowRow(List<MaTvChannel> channels, DateTime now, {int limit = 20}) {
  final seen = <String>{};
  final out = <MaTvChannel>[];
  for (final c in channels) {
    final p = c.now;
    if (p == null || p.title.trim().isEmpty) continue;
    if (now.isBefore(p.start) || !now.isBefore(p.end)) continue;
    if (!seen.add(c.id)) continue;
    out.add(c);
    if (out.length >= limit) break;
  }
  return out;
}

/// « Juste après »: the next programme of those channels, soonest first.
List<MaTvChannel> directNextRow(List<MaTvChannel> channels, DateTime now, {int limit = 20}) {
  final out = [
    for (final c in channels)
      if (c.next != null && c.next!.title.trim().isNotEmpty && c.next!.start.isAfter(now)) c,
  ]..sort((a, b) => a.next!.start.compareTo(b.next!.start));
  return out.length > limit ? out.sublist(0, limit) : out;
}

/// How far into [p] we are at [now], 0 to 1.
double directProgress(MaTvProgram p, DateTime now) {
  final total = p.end.difference(p.start).inSeconds;
  if (total <= 0) return 0;
  final done = now.difference(p.start).inSeconds;
  return (done / total).clamp(0.0, 1.0);
}

/// « reste 12 min », « reste 1 h 05 ».
String directRemaining(MaTvProgram p, DateTime now) {
  final left = p.end.difference(now);
  final m = left.inMinutes < 1 ? 1 : left.inMinutes;
  if (m < 60) return 'reste $m min';
  final h = m ~/ 60;
  final rest = (m % 60).toString().padLeft(2, '0');
  return 'reste $h h $rest';
}

/// The order of the theme chips: favourites, recent ones, then the server's
/// categories as they come, without the lists Direct already shows elsewhere
/// (search, recordings, sport matches, replay) nor the huge « all » list.
List<MaTvCategory> directThemes(List<MaTvCategory> server, {required bool hasFavorites, required bool hasRecent}) {
  const skip = {'search', 'rec', 'sports', 'replay', 'all'};
  return [
    if (hasFavorites) const MaTvCategory(id: 'fav', label: 'Favoris', kind: 'fav', count: 0),
    if (hasRecent) const MaTvCategory(id: 'recent', label: 'Récentes', kind: 'recent', count: 0),
    for (final c in server)
      if (!skip.contains(c.id) && !skip.contains(c.kind)) c,
  ];
}

String _fold(String s) => s
    .toLowerCase()
    .replaceAll(RegExp('[éèêë]'), 'e')
    .replaceAll(RegExp('[àâ]'), 'a');

/// Films et Séries rangés pareil (VJOD 5.33) : un film du direct ou du
/// replay se range dans Films, un épisode dans Séries. [genre] est la
/// catégorie du replay (« Cinéma », « Séries & fictions »…) ou du guide.
bool directIsSeries(String genre) {
  final g = _fold(genre);
  return g.contains('serie') || g.contains('fiction') || g.contains('feuilleton') || g.contains('sitcom');
}

bool directIsFilm(String genre) {
  final g = _fold(genre);
  if (directIsSeries(genre)) return false;
  return g.contains('cinema') || g.contains('film') || g.contains('movie') || g.contains('telefilm');
}
