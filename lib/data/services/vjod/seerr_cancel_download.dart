// VJOD 5.16: cancelling a Seerr request now stops the download too.
//
// Seerr only deletes the request: Radarr / Sonarr keep the title and the
// torrent goes on. Once Seerr has deleted it, Ma TV (IPTV Checker 3.91 and
// after) takes the download out of Radarr / Sonarr's queue and out of the
// torrent client, and drops the title, never touching anything that already
// has a file. Without Ma TV, or with an older one, nothing more happens.
import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../../util/vjod_log.dart';
import '../seerr/seerr_api_models.dart';
import 'ma_tv.dart';
import 'tv_sources.dart';

/// What became of the download once its request was cancelled.
enum SeerrDownloadStop {
  /// Ma TV stopped it.
  stopped,

  /// There was nothing to stop, or no Ma TV able to do it in the house.
  nothing,

  /// Ma TV should have stopped it and couldn't: it may go on.
  failed,
}

class SeerrCancelDownload {
  SeerrCancelDownload._();

  static http.Client? httpClient;

  /// The last failure, for the tests and the logs.
  static Object? lastError;
  static TvSourcesServer? Function() serverOf = () => MaTvClient().server;

  /// What to tell Ma TV for these requests: the type, the ids, the seasons.
  static Map<String, Object?> payload({
    required bool isMovie,
    required int tmdbId,
    int? tvdbId,
    Iterable<int> seasons = const [],
  }) => {
    'type': isMovie ? 'movie' : 'tv',
    'tmdb': tmdbId,
    if (tvdbId != null && tvdbId > 0) 'tvdb': tvdbId,
    if (!isMovie) 'seasons': (seasons.where((s) => s > 0).toSet().toList()..sort()),
  };

  /// What to stop once [cancelled] are gone: see [plan].
  static Map<String, Object?>? forCancel({
    required List<SeerrRequest> all,
    required Set<int> cancelled,
    required bool isMovie,
    required int tmdbId,
    int? tvdbId,
  }) => plan(
    all: all,
    cancelled: cancelled,
    isMovie: isMovie,
    tmdbId: tmdbId,
    tvdbId: tvdbId,
  ).stop;

  /// What to stop once [cancelled] are gone. `stop` is null when nothing
  /// should be: someone else still asks for the film, or for every cancelled
  /// season, in the same version.
  ///
  /// The French and the Russian versions (HD and 4K for Seerr) each have their
  /// own Radarr / Sonarr, but Ma TV can't be told which one: it stops the
  /// title in both. So what the other version is still fetching is left alone,
  /// and `leftRunning` says that the cancelled download may go on with it.
  /// `started` is false when no cancelled request had been approved yet, so
  /// that no download can be going on.
  /// [hdHere] and [uhdHere]: that version is already in the library, and Ma TV
  /// never touches what has a file. For a film only: a series stays
  /// « available » while a new season is on its way.
  static ({Map<String, Object?>? stop, bool leftRunning, bool started}) plan({
    required List<SeerrRequest> all,
    required Set<int> cancelled,
    required bool isMovie,
    required int tmdbId,
    int? tvdbId,
    bool hdHere = false,
    bool uhdHere = false,
  }) {
    const nothing = (stop: null, leftRunning: false, started: false);
    if (tmdbId <= 0 && (tvdbId ?? 0) <= 0) return nothing;
    final gone = [for (final r in all) if (cancelled.contains(r.id)) r];
    if (gone.isEmpty) return nothing;
    final fourK = gone.first.is4k;
    final kept = [
      for (final r in all)
        if (!cancelled.contains(r.id) &&
            r.is4k == fourK &&
            (r.status == SeerrRequest.statusPending || r.status == SeerrRequest.statusApproved))
          r,
    ];
    // Only once approved does Radarr / Sonarr have it: one still waiting has
    // nothing there to protect.
    final other = [
      for (final r in all)
        if (!(isMovie && (fourK ? hdHere : uhdHere)) &&
            !cancelled.contains(r.id) &&
            r.is4k != fourK &&
            r.status == SeerrRequest.statusApproved)
          r,
    ];
    // Same the other way round: a cancelled request that was still waiting
    // never started a download.
    final started = gone.any((r) => r.status != SeerrRequest.statusPending);
    if (isMovie) {
      if (kept.isNotEmpty) return nothing;
      if (other.isNotEmpty) return (stop: null, leftRunning: started, started: started);
      return (
        stop: payload(isMovie: true, tmdbId: tmdbId, tvdbId: tvdbId),
        leftRunning: false,
        started: started,
      );
    }
    Set<int> seasonsOf(Iterable<SeerrRequest> rs) => {
      for (final r in rs)
        for (final s in r.seasons ?? const <SeerrSeasonRequest>[]) s.seasonNumber,
    };
    final keptSeasons = seasonsOf(kept);
    // Without the specials, which Ma TV doesn't know: alone, they would leave
    // an empty list, and that means the whole series.
    final seasons = seasonsOf(gone).difference(keptSeasons)..removeWhere((s) => s <= 0);
    // A request without its seasons listed is the whole series: kept, it
    // keeps everything; cancelled, Ma TV stops every season without a file.
    if (kept.any((r) => (r.seasons ?? const []).isEmpty)) return nothing;
    if (seasons.isEmpty && gone.any((r) => (r.seasons ?? const []).isNotEmpty)) return nothing;
    // The whole series on either side: the seasons can't be told apart.
    if (other.isNotEmpty && (seasons.isEmpty || other.any((r) => (r.seasons ?? const []).isEmpty))) {
      return (stop: null, leftRunning: started, started: started);
    }
    final free = seasons.difference(seasonsOf(other));
    final leftRunning = started && free.length < seasons.length;
    if (seasons.isNotEmpty && free.isEmpty) {
      return (stop: null, leftRunning: leftRunning, started: started);
    }
    return (
      stop: payload(isMovie: false, tmdbId: tmdbId, tvdbId: tvdbId, seasons: free),
      leftRunning: leftRunning,
      started: started,
    );
  }

  /// A season in one torrent has a queue line per episode: removing the first
  /// takes them all away, and Sonarr answers 404 for the others.
  static bool _alreadyGone(String note) =>
      note.contains('non retiré') && note.contains('HTTP Error 404');

  static Future<SeerrDownloadStop> stop(Map<String, Object?> body) async {
    lastError = null;
    final server = serverOf();
    if (server == null) return SeerrDownloadStop.nothing;
    try {
      final uri = server.endpoint('/tv/api/seerr/cancel');
      final client = httpClient;
      final encoded = jsonEncode(body);
      const headers = {'Content-Type': 'application/json'};
      final r = await (client != null
              ? client.post(uri, headers: headers, body: encoded)
              : http.post(uri, headers: headers, body: encoded))
          .timeout(const Duration(seconds: 30));
      if (r.statusCode != 200) {
        lastError = 'HTTP ${r.statusCode}';
        // Ma TV before 3.91 doesn't know how: as without it.
        if (r.statusCode == 404) return SeerrDownloadStop.nothing;
        vjodLogError('Annulation : arrêt du téléchargement', lastError!);
        return SeerrDownloadStop.failed;
      }
      final j = jsonDecode(utf8.decode(r.bodyBytes, allowMalformed: true));
      // Ma TV answers 200 even when a Radarr / Sonarr was silent or kept the
      // download: it says so in its notes.
      final notes = [
        if (j is Map && j['notes'] is List)
          for (final n in j['notes'] as List)
            if (!_alreadyGone('$n')) n,
      ];
      if (notes.isNotEmpty) {
        lastError = notes.join(' · ');
        vjodLogError('Annulation : arrêt du téléchargement', lastError!);
        return SeerrDownloadStop.failed;
      }
      final stopped = j is Map &&
          (((j['downloads'] as num?) ?? 0) > 0 || ((j['removed'] as List?)?.isNotEmpty ?? false));
      return stopped ? SeerrDownloadStop.stopped : SeerrDownloadStop.nothing;
    } catch (e) {
      lastError = e;
      vjodLogError('Annulation : arrêt du téléchargement', e);
      return SeerrDownloadStop.failed;
    }
  }
}
