// VJOD 5.82 : la bande originale du film ou de la série, pour le téléphone en
// 2e écran. Source : le catalogue public d'iTunes (gratuit, sans clé). Il ne
// dit pas quel titre passe dans la scène. Un album n'est montré que si son nom
// est exactement celui du film et son année la bonne : mieux vaut rien qu'une
// reprise au piano ou la musique d'un autre « Dune ».
import 'dart:convert';

import 'package:http/http.dart' as http;

class SoundtrackSong {
  final String name;
  final String artist;

  /// Un extrait de 30 secondes, ou vide.
  final String preview;

  const SoundtrackSong({required this.name, this.artist = '', this.preview = ''});
}

class Soundtrack {
  final String album;
  final String artist;
  final String image;
  final String link;
  final List<SoundtrackSong> tracks;

  const Soundtrack({required this.album, this.artist = '', this.image = '', this.link = '', this.tracks = const []});
}

String _norm(String s) {
  const from = 'àâäáãåçéèêëíìîïñóòôöõúùûüýÿ';
  const to = 'aaaaaaceeeeiiiinooooouuuuyy';
  final b = StringBuffer();
  for (final ch in s.toLowerCase().split('')) {
    final i = from.indexOf(ch);
    b.write(i < 0 ? ch : to[i]);
  }
  return b
      .toString()
      .replaceAll('œ', 'oe')
      .replaceAll('&', ' and ')
      .replaceAll(RegExp('[\u0300-\u036f\'’]'), '')
      .replaceAll(RegExp('[^a-z0-9]+'), ' ')
      .trim();
}

final _mark = RegExp(r'soundtrack|bande originale|music from|original score|motion picture|b o f|musique du film|original music');
final _cover = RegExp(r'inspired|tribute|cover|karaoke|piano|lofi|lo fi|epic|version|remix|medley|theme');
final _reissue = RegExp(r'anniversary|expanded|deluxe|remaster|complete');
final _seasonOf = RegExp(r'(?:season|saison) (\d+)');
final _tail = RegExp(
  r'\s*[:,–-]\s*(the\s+)?(original\s+)?(soundtrack|music from|bande originale|season|saison|vol).*$',
  caseSensitive: false,
);
final _volume = RegExp(r'\s*,?\s*(vol\.?|season|saison)\s*\d+.*$', caseSensitive: false);

/// « Dune (Original Motion Picture Soundtrack) » → « dune ».
String soundtrackTitle(String album) =>
    _norm(album.split(RegExp(r'[(\[]')).first.replaceFirst(_tail, '').replaceFirst(_volume, ''));

/// L'album de la réponse d'iTunes qui est la bande originale du titre, ou
/// null si aucun n'est sûr.
Map<String, dynamic>? pickSoundtrack(
  Iterable<dynamic> albums, {
  required List<String> titles,
  required int? year,
  bool series = false,
  int? season,
}) {
  final wanted = {for (final t in titles) if (_norm(t).isNotEmpty) _norm(t)};
  if (wanted.isEmpty || year == null) return null;
  Map<String, dynamic>? best;
  var bestScore = -100;
  for (final a in albums) {
    if (a is! Map) continue;
    final name = a['collectionName']?.toString() ?? '';
    final full = _norm(name);
    final count = a['trackCount'];
    if (count is! num || count < 5 || !_mark.hasMatch(full) || _cover.hasMatch(full)) continue;
    if (!wanted.contains(soundtrackTitle(name))) continue;
    final released = DateTime.tryParse(a['releaseDate']?.toString() ?? '')?.year;
    if (released == null) continue;
    int score;
    if (series) {
      if (released < year - 1) continue;
      final of = int.tryParse(_seasonOf.firstMatch(full)?.group(1) ?? '');
      score = of == null ? 0 : (of == season ? 4 : -2);
    } else if ((released - year).abs() <= 1) {
      score = 3;
    } else if (released > year && _reissue.hasMatch(full)) {
      score = 2;
    } else {
      continue;
    }
    if (score > bestScore) {
      bestScore = score;
      best = Map<String, dynamic>.from(a);
    }
  }
  return best;
}

/// L'album et ses titres, d'après la réponse `lookup` d'iTunes.
Soundtrack soundtrackFrom(Map<String, dynamic> album, Iterable<dynamic> rows) => Soundtrack(
  album: album['collectionName']?.toString() ?? '',
  artist: album['artistName']?.toString() ?? '',
  image: (album['artworkUrl100']?.toString() ?? '').replaceFirst('100x100', '300x300'),
  link: album['collectionViewUrl']?.toString() ?? '',
  tracks: [
    for (final r in rows)
      if (r is Map && r['wrapperType'] == 'track' && (r['trackName']?.toString() ?? '').isNotEmpty)
        SoundtrackSong(
          name: r['trackName'].toString(),
          artist: r['artistName']?.toString() ?? '',
          preview: r['previewUrl']?.toString() ?? '',
        ),
  ],
);

class Soundtracks {
  Soundtracks({http.Client? client}) : _client = client;

  final http.Client? _client;

  Future<List<dynamic>> _get(String path, Map<String, String> query) async {
    final uri = Uri.https('itunes.apple.com', path, {...query, 'country': 'FR'});
    final client = _client;
    final response = await (client == null ? http.get(uri) : client.get(uri)).timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) throw http.ClientException('iTunes ${response.statusCode}', uri);
    final json = jsonDecode(utf8.decode(response.bodyBytes));
    return json is Map && json['results'] is List ? json['results'] as List : const [];
  }

  /// La bande originale du titre, ou null si aucun album n'est sûr. Une
  /// panne lève une erreur : on réessaiera.
  Future<Soundtrack?> find({
    required List<String> titles,
    required int? year,
    bool series = false,
    int? season,
  }) async {
    final names = {for (final t in titles) if (t.trim().isNotEmpty) t.trim()}.toList();
    if (names.isEmpty || year == null) return null;
    final albums = <dynamic>[];
    for (final name in names) {
      albums.addAll(await _get('/search', {'term': '$name soundtrack', 'entity': 'album', 'limit': '25'}));
    }
    final album = pickSoundtrack(albums, titles: names, year: year, series: series, season: season);
    final id = album?['collectionId'];
    if (album == null || id == null) return null;
    final found = soundtrackFrom(album, await _get('/lookup', {'id': '$id', 'entity': 'song', 'limit': '100'}));
    return found.tracks.isEmpty ? null : found;
  }
}
