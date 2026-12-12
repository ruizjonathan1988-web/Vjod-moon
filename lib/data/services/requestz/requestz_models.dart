/// Ce que VJOD lit de G.G. Requestz : des jeux (IGDB) et des demandes.
library;

/// Où en est une demande, avec les mots qu'on montre à la maison.
enum RequestzStatus {
  pending('En attente'),
  approved('Acceptée, en route'),
  fulfilled('Disponible'),
  rejected('Refusée'),
  cancelled('Annulée'),
  unknown('État inconnu');

  const RequestzStatus(this.label);

  final String label;

  static RequestzStatus parse(Object? raw) {
    final value = raw?.toString().trim().toLowerCase();
    for (final status in values) {
      if (status.name == value) return status;
    }
    return unknown;
  }

  /// Une demande encore ouverte se retire ; G.G. Requestz refuse les autres.
  bool get canCancel => this == pending || this == approved;

  /// Le statut Seerr qui donne la même pastille sur l'affiche
  /// (SeerrMediaStatus : 2 demandé, 3 en route, 5 prêt), ou null.
  int? get seerrMediaStatus => switch (this) {
    pending => 2,
    approved => 3,
    fulfilled => 5,
    _ => null,
  };
}

/// Un jeu trouvé par la recherche de G.G. Requestz.
class RequestzGame {
  const RequestzGame({
    required this.igdbId,
    required this.title,
    this.summary = '',
    this.coverUrl,
    this.year,
    this.platforms = const [],
    this.genres = const [],
    this.screenshots = const [],
    this.rating,
  });

  /// [baseUrl] sert aux jaquettes relatives (« /api/images/proxy?… »).
  factory RequestzGame.fromJson(Map<dynamic, dynamic> json, String baseUrl) {
    final id = json['igdb_id'] ?? json['id'];
    return RequestzGame(
      igdbId: id?.toString() ?? '',
      title: (json['title'] ?? json['name'] ?? '').toString(),
      summary: (json['summary'] ?? '').toString(),
      coverUrl: absoluteRequestzUrl(json['cover_url'], baseUrl),
      year: _year(json['release_date']),
      platforms: _names(json['platforms']),
      genres: _names(json['genres']),
      screenshots: [
        for (final shot in (json['screenshots'] is List
            ? json['screenshots'] as List
            : const []))
          ?absoluteRequestzUrl(shot is Map ? shot['url'] : shot, baseUrl),
      ],
      rating: _rating(json['rating']),
    );
  }

  final String igdbId;
  final String title;
  final String summary;
  final String? coverUrl;
  final int? year;
  final List<String> platforms;
  final List<String> genres;
  final List<String> screenshots;

  /// Note sur 10 (IGDB la donne sur 100), ou null.
  final double? rating;

  /// Image de fond : une capture en grand, sinon la jaquette en grand.
  String? get backdropUrl {
    final source = screenshots.isNotEmpty ? screenshots.first : coverUrl;
    return source == null ? null : igdbSize(source, 't_1080p');
  }

  /// Jaquette nette pour une affiche.
  String? get posterUrl =>
      coverUrl == null ? null : igdbSize(coverUrl!, 't_cover_big');
}

/// Change la taille d'une image IGDB (t_thumb, t_cover_big, t_1080p…),
/// y compris quand elle passe par le relais d'images de G.G. Requestz.
String igdbSize(String url, String size) {
  final pattern = RegExp(r't_[a-z0-9_]+');
  if (url.contains('images.igdb.com')) {
    return url.replaceFirst(pattern, size);
  }
  final proxied = Uri.tryParse(url);
  final inner = proxied?.queryParameters['url'];
  if (proxied != null && inner != null && inner.contains('images.igdb.com')) {
    return proxied
        .replace(
          queryParameters: {
            ...proxied.queryParameters,
            'url': inner.replaceFirst(pattern, size),
          },
        )
        .toString();
  }
  return url;
}

double? _rating(Object? raw) {
  final value = raw is num ? raw.toDouble() : double.tryParse('$raw');
  if (value == null || value <= 0) return null;
  return value > 10 ? value / 10 : value;
}

/// Une demande faite par l'utilisateur.
class RequestzRequest {
  const RequestzRequest({
    required this.id,
    required this.title,
    required this.status,
    this.platforms = const [],
    this.createdAt,
  });

  factory RequestzRequest.fromJson(Map<dynamic, dynamic> json) =>
      RequestzRequest(
        id: int.tryParse(json['id']?.toString() ?? '') ?? 0,
        title: (json['title'] ?? '').toString(),
        status: RequestzStatus.parse(json['status']),
        platforms: _names(json['platforms']),
        createdAt: DateTime.tryParse(json['created_at']?.toString() ?? ''),
      );

  final int id;
  final String title;
  final RequestzStatus status;
  final List<String> platforms;
  final DateTime? createdAt;
}

/// Jaquette utilisable par l'appli : adresse complète, https forcé pour
/// les adresses « //images.igdb.com », relative complétée par [baseUrl].
String? absoluteRequestzUrl(Object? raw, String baseUrl) {
  final url = raw?.toString().trim() ?? '';
  if (url.isEmpty) return null;
  if (url.startsWith('http://') || url.startsWith('https://')) return url;
  if (url.startsWith('//')) return 'https:$url';
  if (baseUrl.isEmpty) return null;
  return url.startsWith('/') ? '$baseUrl$url' : '$baseUrl/$url';
}

/// L'année de sortie : G.G. Requestz la donne en texte ISO ou en millisecondes.
int? _year(Object? raw) {
  if (raw == null) return null;
  if (raw is num) {
    return DateTime.fromMillisecondsSinceEpoch(raw.toInt(), isUtc: true).year;
  }
  return DateTime.tryParse(raw.toString())?.year;
}

/// Les plateformes arrivent en noms, ou en objets avec un « name ».
List<String> _names(Object? raw) {
  if (raw is! List) return const [];
  return [
    for (final entry in raw)
      if (entry is Map && entry['name'] != null)
        entry['name'].toString()
      else if (entry is String && entry.isNotEmpty)
        entry,
  ];
}
