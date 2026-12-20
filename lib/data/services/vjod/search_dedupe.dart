// VJOD search: each title once, under its best way to watch it.
//
// The search gathers three sources: the server (Jellyfin), the IPTV provider
// (Ma TV) and Seerr (everything that can be asked for). The same film used to
// show up in all three rows. Now:
// - on the server: in the server's rows only;
// - at the IPTV provider: in « À regarder tout de suite (IPTV) », and also in
//   « À demander » (VJOD 5.14): asked for, it comes to the server, without
//   ads and kept, which the IPTV copy isn't;
// - otherwise: in « À demander ».
// People in Seerr's results (actors, directors) are kept as they are.

import '../seerr/seerr_api_models.dart';
import 'xtream_catalog.dart';

/// Whether Seerr says the title is already on the server.
bool _onServer(SeerrDiscoverItem item) {
  final status = item.mediaInfo?.status;
  return status == SeerrMediaStatus.available || status == SeerrMediaStatus.partiallyAvailable;
}

bool _isPerson(SeerrDiscoverItem item) => item.mediaType == 'person';

/// The IPTV and Seerr results, each title kept in the best place only.
/// [libraryTmdbIds]: the TMDB ids of the films and series the server search
/// found.
({List<XtreamTitle> provider, List<SeerrDiscoverItem> seerr}) dedupeCatalogResults({
  required Set<String> libraryTmdbIds,
  required List<XtreamTitle> provider,
  required List<SeerrDiscoverItem> seerr,
}) {
  final onServer = {
    ...libraryTmdbIds.where((id) => id.isNotEmpty),
    for (final item in seerr)
      if (!_isPerson(item) && _onServer(item)) '${item.id}',
  };
  final keptProvider = [
    for (final t in provider)
      if (t.tmdbId.isEmpty || !onServer.contains(t.tmdbId)) t,
  ];
  final keptSeerr = [
    for (final item in seerr)
      if (_isPerson(item) || (!_onServer(item) && !onServer.contains('${item.id}'))) item,
  ];
  return (provider: keptProvider, seerr: keptSeerr);
}

/// « Beast Games (2024) » et « Beast Games » : le même titre, pour regrouper
/// les copies d'une recherche qui n'ont pas toutes un numéro TMDB.
String _nameKey(XtreamTitle t) =>
    t.searchKey.replaceFirst(RegExp(r'\s*[\(\[]?\b(19|20)\d{2}\b[\)\]]?\s*$'), '').trim();

/// Une seule affiche par titre dans la recherche (VJOD 5.73) : la copie dans
/// la langue du profil ([preferred]), sinon la première. Les autres langues
/// restent sur la fiche (« Choisir le fichier ») et dans le lecteur
/// (« Version »). La copie gardée prend le numéro TMDB d'une autre copie du
/// même titre quand elle n'en a pas, pour ouvrir la fiche.
List<XtreamTitle> onePerTitle(List<XtreamTitle> provider, List<String> preferred) {
  // Le numéro TMDB connu pour chaque nom, par sorte (film ou série).
  final tmdbOfName = <String, String>{};
  for (final t in provider) {
    if (t.tmdbId.isNotEmpty) tmdbOfName.putIfAbsent('${t.kind.name}:${_nameKey(t)}', () => t.tmdbId);
  }
  final groups = <String, List<XtreamTitle>>{};
  for (final t in provider) {
    final name = '${t.kind.name}:${_nameKey(t)}';
    final tmdb = t.tmdbId.isNotEmpty ? t.tmdbId : (tmdbOfName[name] ?? '');
    final key = tmdb.isNotEmpty ? '${t.kind.name}#$tmdb' : name;
    (groups[key] ??= []).add(t);
  }
  return [
    for (final group in groups.values) _withTmdb(orderByLanguages(group, preferred).first, group, tmdbOfName),
  ];
}

XtreamTitle _withTmdb(XtreamTitle t, List<XtreamTitle> group, Map<String, String> tmdbOfName) {
  if (t.tmdbId.isNotEmpty) return t;
  final tmdb = group.map((c) => c.tmdbId).firstWhere((id) => id.isNotEmpty,
      orElse: () => tmdbOfName['${t.kind.name}:${_nameKey(t)}'] ?? '');
  if (tmdb.isEmpty) return t;
  return XtreamTitle(
    kind: t.kind,
    id: t.id,
    name: t.name,
    tag: t.tag,
    poster: t.poster,
    extension: t.extension,
    searchKey: t.searchKey,
    tmdbId: tmdb,
    year: t.year,
    qualities: t.qualities,
  );
}
