// Les épisodes d'une série Ma TV, mis sous la forme des épisodes du serveur
// pour que la fiche les montre de la même façon (saisons en pastilles,
// vignettes, « vu », où on en est) au lieu d'une page à part.
import '../../models/aggregated_item.dart';
import 'iptv_progress.dart';
import 'xtream_catalog.dart';

/// Le serveur des épisodes Ma TV dans la fiche : un appui les lance dans le
/// lecteur Ma TV au lieu de chercher une fiche d'épisode.
const iptvEpisodeServer = 'iptv';

/// Le titre d'un épisode sans ce que le fournisseur y colle : le nom de la
/// série et « S01E01 » (`Série - S01E01 - Will Smith, U2` → `Will Smith, U2`).
/// « Épisode n » quand il ne reste rien.
String cleanEpisodeTitle(String raw, {String series = '', int number = 0}) {
  // « EN| Law & Order - S25E01 - Titre » : l'étiquette de langue du
  // fournisseur, puis tout ce qui précède « S25E01 » (le nom de la série,
  // souvent dans une autre langue que celui de la fiche).
  var t = splitProviderName(raw).name.trim();
  final code = RegExp(r'(^|[\s\-–:|·])S\d{1,3}\s*E\d{1,4}(?=$|[\s\-–:|·])', caseSensitive: false).firstMatch(t);
  if (code != null) t = t.substring(code.end);
  final s = series.trim();
  // Le nom de la série seulement s'il est suivi d'un séparateur : « Dune
  // Messiah » reste entier dans la série « Dune ».
  if (s.isNotEmpty &&
      t.toLowerCase().startsWith(s.toLowerCase()) &&
      RegExp(r'^\s*[\-–:|·]').hasMatch(t.substring(s.length))) {
    t = t.substring(s.length);
  }
  t = t.replaceFirst(RegExp(r'^[\s\-–:|·]*S\d{1,3}\s*E\d{1,4}[\s\-–:|·]*', caseSensitive: false), '');
  t = t.replaceFirst(RegExp(r'^[\s\-–:|·]+'), '').trim();
  if (t.isEmpty || RegExp(r'^(episode|épisode)\s*\d+$', caseSensitive: false).hasMatch(t)) {
    return number > 0 ? 'Épisode $number' : (raw.trim().isEmpty ? 'Épisode' : raw.trim());
  }
  return t;
}

/// Les épisodes de [info] comme ceux du serveur. Ceux d'avant l'épisode en
/// cours ([progress]) sont vus ; celui en cours porte où il s'est arrêté.
/// [backdrop] sert d'image à un épisode qui n'en a pas.
List<AggregatedItem> iptvEpisodeItems(
  XtreamSeriesInfo info, {
  required XtreamTitle series,
  IptvProgress? progress,
  String backdrop = '',
}) {
  final all = [for (final s in info.seasonNumbers) ...?info.seasons[s]];
  final at = progress == null
      ? -1
      : all.indexWhere((e) => progress.isEpisode(e.id, e.season, e.number));
  return [
    for (final (i, e) in all.indexed)
      AggregatedItem(
        id: 'iptv:${e.id}',
        serverId: iptvEpisodeServer,
        rawData: {
          'Id': 'iptv:${e.id}',
          'Name': cleanEpisodeTitle(e.title, series: series.name, number: e.number),
          'Type': 'Episode',
          'IndexNumber': e.number,
          'ParentIndexNumber': e.season,
          if (e.plot.isNotEmpty) 'Overview': e.plot,
          if (i == at && progress!.duration.inSeconds > 0)
            'RunTimeTicks': progress.duration.inMicroseconds * 10,
          'VjodImage': e.image.isNotEmpty ? e.image : backdrop,
          'UserData': {
            'Played': i < at || (i == at && progress!.done),
            if (i == at && !progress!.done && progress.position.inSeconds > 0) ...{
              'PlayedPercentage': progress.fraction * 100,
              'PlaybackPositionTicks': progress.position.inMicroseconds * 10,
            },
          },
          'VjodIptv': {
            'ep': e.id,
            'ext': e.extension,
            'season': e.season,
            'number': e.number,
            'title': e.title,
            'series': series.id,
            'name': series.name,
            'tmdb': series.tmdbId,
            'poster': series.poster,
          },
        },
      ),
  ];
}

/// L'épisode à lancer d'un appui sur « Regarder » : celui en cours, sinon le
/// premier pas encore vu, sinon le premier.
AggregatedItem? iptvNextEpisode(List<AggregatedItem> episodes) {
  if (episodes.isEmpty) return null;
  for (final e in episodes) {
    if ((e.playedPercentage ?? 0) > 0 && !e.isPlayed) return e;
  }
  for (final e in episodes) {
    if (!e.isPlayed) return e;
  }
  return episodes.first;
}
