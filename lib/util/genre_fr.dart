/// VJOD 5.53: Jellyfin hands genres back in whatever language each scraper
/// used, so the same genre shows up twice (« Comedy » and « Comédie »,
/// « Science Fiction » and « Science-Fiction »). Every genre list shows the
/// French name, and genres that mean the same thing become one entry whose
/// id joins the server ids with « | » (see [genreIdList]).
library;

import 'vjod_genres.dart';


/// The French name of a genre (the same table as the detail pages).
String genreFr(String name) => vjodGenre(name);

/// The server ids behind a genre entry ([mergeGenresFr] joins them).
List<String> genreIdList(String id) =>
    id.split('|').where((s) => s.isNotEmpty).toList();

const _countKeys = [
  'ChildCount',
  'MovieCount',
  'SeriesCount',
  'EpisodeCount',
  'AlbumCount',
  'SongCount',
  'ArtistCount',
  'MusicVideoCount',
];

/// The raw genre list from Jellyfin with French names, duplicates merged
/// (counts added, ids joined, the first artwork kept), order kept.
List<Map<String, dynamic>> mergeGenresFr(Iterable<dynamic> raw) {
  final out = <String, Map<String, dynamic>>{};
  for (final g in raw) {
    if (g is! Map) continue;
    final data = g.cast<String, dynamic>();
    final name = genreFr((data['Name'] as String?) ?? '');
    final key = name.toLowerCase();
    final seen = out[key];
    if (seen == null) {
      out[key] = {...data, 'Name': name};
      continue;
    }
    final id = data['Id']?.toString() ?? '';
    if (id.isNotEmpty) seen['Id'] = '${seen['Id'] ?? ''}|$id';
    for (final k in _countKeys) {
      final a = seen[k], b = data[k];
      if (a is int || b is int) seen[k] = (a is int ? a : 0) + (b is int ? b : 0);
    }
    for (final k in ['ImageTags', 'BackdropImageTags', 'PrimaryImageTag']) {
      final cur = seen[k];
      final empty = cur == null || (cur is Map && cur.isEmpty) || (cur is List && cur.isEmpty);
      if (empty && data[k] != null) seen[k] = data[k];
    }
  }
  return out.values.toList();
}
