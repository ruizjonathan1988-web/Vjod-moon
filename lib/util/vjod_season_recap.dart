/// « Prêt pour la nouvelle saison » : avant le retour d'une série suivie, un
/// résumé d'environ trois minutes des saisons déjà vues, fait avec les résumés
/// d'épisodes du serveur. Seuls les épisodes vus par le profil y entrent :
/// jamais rien sur la suite.
library;

import '../data/models/aggregated_item.dart';
import '../data/models/upcoming_episode_info.dart';
import 'episode_playability.dart';
import 'overview_text.dart';
import 'vjod_recap.dart' show recapAfter;

/// Durée visée, page d'ouverture et page de fin comprises.
const Duration seasonRecapLength = Duration(minutes: 3);

/// Le résumé n'est proposé que si le retour est pour bientôt.
const Duration seasonRecapAhead = Duration(days: 60);

/// La page d'ouverture, et la réserve pour la page de fin.
const Duration seasonRecapCover = Duration(seconds: 6);

const int _maxWords = 45;

/// Un moment du résumé : un épisode vu, raconté en une ou deux phrases.
class RecapMoment {
  const RecapMoment({required this.episode, required this.text});

  final AggregatedItem episode;
  final String text;

  int get season => episode.parentIndexNumber ?? 0;
  int get number => episode.indexNumber ?? 0;

  /// Le temps de le lire, ou de l'entendre lu par Pop.
  Duration get length => Duration(milliseconds: 2500 + _words(text) * 440);
}

class SeasonRecap {
  const SeasonRecap({required this.season, required this.moments, this.firstEpisode, this.airDate});

  /// La saison qui arrive.
  final int season;
  final List<RecapMoment> moments;

  /// Son premier épisode, quand il est déjà sur le serveur.
  final AggregatedItem? firstEpisode;

  /// Sa date de sortie, quand elle est connue et à venir.
  final DateTime? airDate;

  Duration get length => moments.fold(seasonRecapCover * 2, (sum, m) => sum + m.length);

  /// La durée annoncée sur le bouton.
  int get minutes => (length.inSeconds / 60).round().clamp(1, seasonRecapLength.inMinutes);

  /// Le résumé à proposer pour une série dont [episodes] sont les épisodes
  /// (toutes saisons), ou null : série jamais commencée, saison en cours,
  /// aucune nouvelle saison en vue, ou pas assez de résumés sur le serveur.
  static SeasonRecap? of(Iterable<AggregatedItem> episodes, {UpcomingEpisodeInfo? upcoming, required DateTime now}) {
    final here = [
      for (final e in episodes)
        if ((e.parentIndexNumber ?? 0) > 0 && e.indexNumber != null && isEligibleNextEpisodeCandidate(e, now: now)) e,
    ]..sort((a, b) {
        final s = a.parentIndexNumber!.compareTo(b.parentIndexNumber!);
        return s != 0 ? s : a.indexNumber!.compareTo(b.indexNumber!);
      });
    final at = here.lastIndexWhere((e) => e.isPlayed);
    if (at < 0) return null;
    final seenSeason = here[at].parentIndexNumber!;
    final next = at + 1 < here.length ? here[at + 1] : null;

    int season;
    AggregatedItem? first;
    DateTime? airDate;
    if (next != null) {
      // Encore des épisodes à voir dans la saison : on y est, rien à résumer.
      if (next.parentIndexNumber == seenSeason) return null;
      // La suite est là. Quand on enchaîne les saisons, on se souvient de tout.
      DateTime? last;
      for (final e in here) {
        final d = e.lastPlayedDate;
        if (e.isPlayed && d != null && (last == null || d.isAfter(last))) last = d;
      }
      if (last != null && now.difference(last) < recapAfter) return null;
      // Déjà lancée : le résumé arriverait trop tard.
      if ((next.playedPercentage ?? 0) > 0) return null;
      season = next.parentIndexNumber!;
      first = next;
    } else {
      if (upcoming == null || upcoming.seasonNumber <= seenSeason) return null;
      if (upcoming.airDate.difference(now) > seasonRecapAhead) return null;
      season = upcoming.seasonNumber;
      if (upcoming.episodeNumber == 1) airDate = upcoming.airDate;
    }

    final moments = _pick([
      for (final e in here)
        if (e.isPlayed)
          if (_shorten(cleanOverview(e.overview)) case final text when text.isNotEmpty)
            RecapMoment(episode: e, text: text),
    ]);
    if (moments.length < 2) return null;
    return SeasonRecap(season: season, moments: moments, firstEpisode: first, airDate: airDate);
  }

  /// Les moments qui tiennent dans la durée : d'abord les fins de saison (la
  /// dernière en tête), puis les débuts, puis le milieu, en donnant plus de
  /// place à la dernière saison vue.
  static List<RecapMoment> _pick(List<RecapMoment> all) {
    final bySeason = <int, List<RecapMoment>>{};
    for (final m in all) {
      (bySeason[m.season] ??= []).add(m);
    }
    if (bySeason.isEmpty) return const [];
    final seasons = bySeason.values.toList().reversed.toList();
    final latest = seasons.first;
    final order = <RecapMoment>{
      latest.last,
      seasons.last.first,
      for (final s in seasons.skip(1)) s.last,
      latest.first,
      for (final part in const [0.5, 0.75, 0.25]) latest[((latest.length - 1) * part).round()],
      for (final s in seasons.skip(1)) s.first,
      for (final s in seasons.skip(1)) s[s.length ~/ 2],
      ...latest.reversed,
    };
    var left = seasonRecapLength - seasonRecapCover * 2;
    final kept = <RecapMoment>[];
    for (final m in order) {
      if (m.length > left) continue;
      left -= m.length;
      kept.add(m);
    }
    return kept
      ..sort((a, b) => a.season != b.season ? a.season.compareTo(b.season) : a.number.compareTo(b.number));
  }
}

int _words(String text) => text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;

/// Les premières phrases entières de [text], sans dépasser [_maxWords] mots.
String _shorten(String text) {
  final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (_words(flat) <= _maxWords) return flat;
  var kept = '';
  for (final sentence in flat.split(RegExp(r'(?<=[.!?…])\s+(?=[A-ZÀ-ÖØ-Þ«"“])'))) {
    final longer = kept.isEmpty ? sentence : '$kept $sentence';
    if (_words(longer) > _maxWords) break;
    kept = longer;
  }
  if (kept.isNotEmpty) return kept;
  final cut = flat.split(' ').take(_maxWords).join(' ');
  return '${cut.replaceAll(RegExp(r'[\s,;:.–-]+$'), '')}…';
}
