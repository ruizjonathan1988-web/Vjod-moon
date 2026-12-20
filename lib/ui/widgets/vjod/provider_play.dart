// "IPTV" on a poster: a title the library doesn't have but the provider
// does (through Ma TV, several providers at once). The tag shows on the
// poster. A press opens the same page as a server title (VJOD : fiche Ma TV),
// or plays it at once when that page cannot open.
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';

import '../../../data/repositories/seerr_repository.dart';
import '../../../data/services/connectivity_service.dart';
import '../../../data/services/vjod/simple_mode.dart';

import '../../../data/services/vjod/provider_catalog_access.dart';
import '../../../data/services/vjod/iptv_progress.dart';
import '../../../data/models/aggregated_item.dart';
import '../../../data/services/vjod/xtream_catalog.dart';
import '../../../data/services/vjod/ma_tv.dart' show MaTvDevice;
import '../../navigation/destinations.dart';
import '../../screens/vjod/provider_player_screen.dart' show providerPlayerTitle;
import 'vjod_source_color.dart';

/// The provider's copy of a TMDB title, in the profile's language first, if
/// the catalogue in memory has it. Null while it loads or without one.
XtreamTitle? providerCopyNow({required bool series, required String? tmdbId}) {
  final id = tmdbId?.trim() ?? '';
  if (id.isEmpty || id == '0') return null;
  final catalog = currentProviderCatalog();
  if (catalog == null) return null;
  final copies = catalog.copiesNow(series ? XtreamKind.series : XtreamKind.movie, id);
  if (copies.isEmpty) return null;
  return orderByLanguages(copies, currentProviderLanguages()).first;
}

/// La fiche d'un titre Ma TV : la même que celle des films et séries du
/// serveur (résumé, acteurs, bande-annonce, titres proches), avec
/// « Regarder » en tête. Null quand elle ne peut pas s'ouvrir : titre sans
/// identifiant TMDB, fiches indisponibles (pas de Seerr), ou mode simple,
/// qui lance le titre d'un appui.
String? providerFicheRoute({
  required bool series,
  required String? tmdbId,
  String title = '',
  required bool fichesReady,
  bool simple = false,
}) {
  final id = tmdbId?.trim() ?? '';
  if (simple || !fichesReady) return null;
  if (int.tryParse(id) case final n? when n > 0) {
    return Destinations.seerrMedia('$n', mediaType: series ? 'tv' : 'movie', title: title);
  }
  return null;
}

/// Ouvre la fiche d'un titre Ma TV ([providerFicheRoute]). False quand elle
/// ne peut pas s'ouvrir, pour que l'appelant lance le titre comme avant.
bool openProviderFiche(
  BuildContext context, {
  required bool series,
  required String? tmdbId,
  String title = '',
}) {
  final route = providerFicheRoute(
    series: series,
    tmdbId: tmdbId,
    title: title,
    fichesReady: providerFichesReachable(),
    // Mode simple : un film se lance d'un appui, une série a besoin de sa
    // fiche pour choisir l'épisode.
    simple: !series && vjodSimpleMode(),
  );
  if (route == null) return false;
  context.push(route);
  return true;
}

/// Les fiches peuvent s'ouvrir : Seerr est là et le serveur répond (serveur
/// injoignable, l'appli renvoie les fiches vers l'accueil ; un film Ma TV se
/// lance alors directement, Ma TV ne dépendant pas du serveur).
bool providerFichesReachable() {
  final getIt = GetIt.instance;
  if (getIt.isRegistered<ConnectivityService>() && !getIt<ConnectivityService>().canReachServer) {
    return false;
  }
  return getIt.isRegistered<SeerrRepository>() && getIt<SeerrRepository>().isAvailable;
}

/// Plays the provider's copy of a TMDB title. False when it has none, so the
/// caller does what it would have done.
bool playProviderCopy(BuildContext context, {required bool series, required String? tmdbId}) {
  final copy = providerCopyNow(series: series, tmdbId: tmdbId);
  final catalog = currentProviderCatalog();
  if (copy == null || catalog == null) return false;
  if (copy.kind == XtreamKind.series) {
    // Une série s'ouvre sur sa fiche, saisons et épisodes compris (même en
    // mode simple : il faut bien choisir l'épisode). La page à part ne sert
    // plus qu'en secours, sans fiche possible.
    final fiche = providerFicheRoute(
      series: true,
      tmdbId: copy.tmdbId,
      title: copy.name,
      fichesReady: providerFichesReachable(),
    );
    context.push(fiche ?? Destinations.providerSeries(id: copy.id, name: copy.name, poster: copy.poster, tmdb: copy.tmdbId));
  } else {
    final quality = defaultQuality(copy.qualities, MaTvDevice.maxHeight);
    context.push(
      Destinations.providerPlayer(
        url: catalog.movieUrl(copy, quality: quality),
        title: providerPlayerTitle(copy, quality: quality),
        watch: IptvWatch.movie(copy),
      ),
    );
  }
  return true;
}

/// The tag itself, drawn like the Seerr ones: green dot, "IPTV" and the
/// language when it isn't the profile's first.
class ProviderIptvTag extends StatelessWidget {
  final XtreamTitle copy;
  final double scale;

  const ProviderIptvTag({super.key, required this.copy, this.scale = 1});

  @override
  Widget build(BuildContext context) {
    final langs = currentProviderLanguages();
    final showTag = copy.tag.isNotEmpty && (langs.isEmpty || langs.first != copy.tag);
    final s = scale;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 6 * s, vertical: 2 * s),
      decoration: BoxDecoration(color: const Color(0xD90B0B0D), borderRadius: BorderRadius.circular(3)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.play_arrow_rounded, size: 12 * s, color: vjodIptvColor),
          SizedBox(width: 3 * s),
          Text(
            showTag ? 'IPTV · ${copy.tag}' : 'IPTV',
            style: TextStyle(color: Colors.white, fontSize: 11 * s, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}

/// Rebuilds [builder] once the provider's catalogue is in memory.
class ProviderCatalogListener extends StatelessWidget {
  final Widget Function(BuildContext context) builder;

  const ProviderCatalogListener({super.key, required this.builder});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: XtreamCatalog.loaded,
    builder: (context, _, _) => builder(context),
  );
}

/// Lance un épisode Ma TV montré dans la fiche (voir iptv_episodes.dart).
/// False quand ce n'en est pas un.
Future<bool> playIptvEpisode(BuildContext context, AggregatedItem episode) async {
  final m = episode.rawData['VjodIptv'];
  final catalog = currentProviderCatalog();
  if (m is! Map || catalog == null) return false;
  String v(String k) => '${m[k] ?? ''}';
  int n(String k) => (m[k] as num?)?.toInt() ?? 0;
  final ep = XtreamEpisode(
    id: v('ep'),
    season: n('season'),
    number: n('number'),
    title: v('title'),
    extension: v('ext').isEmpty ? 'mkv' : v('ext'),
  );
  await context.push(
    Destinations.providerPlayer(
      url: catalog.episodeUrl(ep),
      title: '${v('name')} · S${ep.season} É${ep.number}',
      watch: IptvWatch(
        kind: 'series',
        id: v('series'),
        name: v('name'),
        tmdb: v('tmdb'),
        poster: v('poster'),
        ep: ep.id,
        ext: ep.extension,
        season: ep.season,
        episode: ep.number,
        epName: ep.title,
      ),
    ),
  );
  return true;
}
