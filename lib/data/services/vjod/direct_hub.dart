// VJOD 5.33 : « Direct » réunit la TV et le Replay en une seule page, au
// style de Films : ce qui passe en ce moment, ce qui vient juste après, ce
// qu'on peut rattraper, et les chaînes rangées par thème.
// Les décisions sont de simples fonctions, testées sans appareil.
import 'ma_tv.dart';
import 'ma_tv_replay.dart';

/// Les filtres en haut de Direct, dans l'ordre affiché.
enum DirectFilter {
  all('Tout'),
  now('En ce moment'),
  catchUp('Rattraper'),
  channels('Chaînes');

  const DirectFilter(this.label);
  final String label;
}

/// Les filtres en vue : « En ce moment » est dans « Plus », et ne s'ajoute à
/// la suite que s'il est choisi.
List<DirectFilter> directPills(DirectFilter chosen) => [
  DirectFilter.all,
  DirectFilter.catchUp,
  DirectFilter.channels,
  if (chosen == DirectFilter.now) DirectFilter.now,
];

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

/// VJOD 5.40 : où ranger un programme de la télé ou du replay. Le genre du
/// serveur ne suffit pas : un match de 2 h 30 sur RMC Sport sans catégorie
/// passait pour du cinéma, et un téléfilm de TF1 pour une série.
enum DirectKind { film, series, sport, other }

final _sportChannel = RegExp(
  r'rmc ?sport|bein|eurosport|equipe|canal\+? ?sport|infosport|foot\+|golf\+|automoto|sport ?en ?france|dazn|ligue ?1|olympia|nba ?tv|ufc|mma',
);
final _sportWords = RegExp(
  r'\b(mma|ufc|pfl|judo|boxe|football|foot|rugby|tennis|basket|handball|volley|cyclisme|biathlon|ski|formule ?1|f1|motogp|grand prix|ligue des champions|ligue 1|ligue 2|top 14|coupe du monde|championnat|match|athletisme|natation|patinage|golf|nba|nfl|catch)\b',
);

String _foldAll(String s) => _fold(s)
    .replaceAll(RegExp('[îï]'), 'i')
    .replaceAll(RegExp('[ôö]'), 'o')
    .replaceAll(RegExp('[ûüù]'), 'u')
    .replaceAll('ç', 'c');

final _newsChannel = RegExp(
  r'\blci\b|cnews|bfm|franceinfo|france ?info|\brmc\b(?! ?(sport|story|decouverte))|sud ?radio|europe ?1|grandes gueules|heure des pros|\blive\b|journal|info',
);

bool _isSportChannel(String chan) => _sportChannel.hasMatch(_foldAll(chan));

/// VJOD 5.43 : ce qui n'est pas de la fiction, d'après la catégorie de la
/// chaîne ou le genre que le serveur en a tiré (Documentaires, Société, Info,
/// Arts & spectacles, Divertissement).
final _notFiction = RegExp(
  r'magazine|\binfos?\b|actualit|journal|docu|decouverte|societe|divertissement|\bjeux?\b|variete|concert|musique|spectacle|culture|\barts?\b|talk|emission|voyage|cuisine|telerealite|debat',
);

/// Les magazines et émissions du replay qui ont des numéros d'épisode mais
/// n'ont pas de catégorie : C à vous, Échappées belles, les concerts…
final _magazineShow = RegExp(
  r"^c (a vous|ce soir|dans l'?air|l'hebdo|politique|mediatique|jamais trop tard)\b|echappees belles|^terres? de|des racines et des ailes|concert|festival|\blive\b|quotidien|telematin|journal|magazine|thalassa|faut pas rever|envoye special|complement d'enquete|cash investigation|13h15|sept a huit|zone interdite|^capital\b|66 minutes|enquete exclusive|la maison des maternelles|tout compte fait|la grande librairie|le grand echiquier|questions pour un champion|n'oubliez pas les paroles|tout le monde veut prendre sa place",
);

/// Les émissions de sport qui ne sont pas des matchs (chroniques, débats,
/// résumés de plateau) : elles n'ont rien à faire dans « À revoir ».
final _sportTalk = RegExp(
  r"chronique|ca se passe|journal|magazine|debrief|l'equipe du soir|club|late|talk|le mag|90 minutes enquete|tele ?foot|stade 2|interview|plateau|l'integrale foot|l'apres-match|avant-match|reportage|portrait",
);

/// Un vrai match (ou une course, un combat) du replay télé, pour « À revoir »
/// de Sport : pas les émissions de plateau, et seulement avec une image.
bool directReplayIsMatch(ReplayItem e) {
  if (directReplayKind(e) != DirectKind.sport) return false;
  if (e.image.isEmpty && e.poster.isEmpty) return false;
  final t = _foldAll('${e.show} ${e.title}');
  if (_sportTalk.hasMatch(t)) return false;
  return e.duration.inMinutes >= 75 || _sportWords.hasMatch(t) || RegExp(r'\bvs?\.?\b| - | / ').hasMatch(t);
}

/// Un épisode ou une vidéo du replay.
DirectKind directReplayKind(ReplayItem e) {
  final g = _foldAll(e.genre), c = _foldAll(e.cat);
  if (g.contains('sport') || c.contains('sport') || _isSportChannel(e.chan)) return DirectKind.sport;
  if (c.contains('telefilm') || c.contains('cinema') || c.contains('film')) return DirectKind.film;
  final fictionCat = c.contains('serie') || c.contains('fiction') || c.contains('feuilleton');
  if (!fictionCat) {
    // VJOD 5.43 : C à vous, Échappées belles ou un concert ont des numéros
    // d'épisode mais ne sont pas des séries.
    if (_notFiction.hasMatch(c) || _notFiction.hasMatch(g)) return DirectKind.other;
    if (_magazineShow.hasMatch(_foldAll(e.show)) || _magazineShow.hasMatch(_foldAll(e.title))) return DirectKind.other;
  }
  if (e.season > 0 || e.episode > 0) return DirectKind.series;
  final serie = g.contains('serie') || g.contains('fiction') || c.contains('serie') || c.contains('fiction');
  if (serie) {
    // France TV range ses téléfilms dans « séries & fictions » : une fiction
    // unique, sans saison ni épisode, d'au moins 70 min, est un téléfilm.
    final explicitSeries = RegExp(r'^series?$').hasMatch(c.trim());
    if (!explicitSeries && e.duration.inMinutes >= 70) return DirectKind.film;
    return DirectKind.series;
  }
  if (g.contains('cinema') || g.contains('film')) {
    // Le serveur met en « Cinéma » tout ce qui dure plus de 75 min : un
    // match sans catégorie y tombait.
    if (c.isEmpty && _sportWords.hasMatch(_foldAll('${e.show} ${e.title}'))) return DirectKind.sport;
    // VJOD 5.42 : sans catégorie de la chaîne, une longue émission
    // enregistrée par l'IPTV ou passée sur une chaîne d'info (Les grandes
    // gueules, LCI Live, L'heure des pros) n'est pas un film.
    if (c.isEmpty && (e.isIptv || _newsChannel.hasMatch(_foldAll('${e.chan} ${e.show}')))) return DirectKind.other;
    return DirectKind.film;
  }
  return DirectKind.other;
}

/// Un programme du guide de [channelName].
DirectKind directLiveKind(MaTvProgram p, String channelName) {
  final g = _foldAll(p.category);
  if (g.contains('sport') || _isSportChannel(channelName)) return DirectKind.sport;
  if (g.contains('telefilm') || g.contains('film') || g.contains('cinema') || g.contains('movie')) {
    return DirectKind.film;
  }
  if (g.contains('serie') || g.contains('feuilleton') || g.contains('sitcom')) return DirectKind.series;
  if (g.contains('fiction')) {
    // Une fiction unique d'au moins 80 min est un téléfilm.
    return p.episode.trim().isEmpty && p.end.difference(p.start).inMinutes >= 80 ? DirectKind.film : DirectKind.series;
  }
  return DirectKind.other;
}

/// VJOD 5.54 : la dernière chaîne regardée passe en tête d'« En ce moment »,
/// déjà sélectionnée : OK la relance tout de suite.
List<MaTvChannel> directLastFirst(List<MaTvChannel> row, String lastId) {
  if (lastId.isEmpty) return row;
  final i = row.indexWhere((c) => c.id == lastId);
  if (i <= 0) return row;
  return [row[i], ...row.sublist(0, i), ...row.sublist(i + 1)];
}
