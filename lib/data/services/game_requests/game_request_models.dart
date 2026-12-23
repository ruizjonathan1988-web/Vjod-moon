/// Ce que VJOD lit de SeerrNG pour les jeux : consoles, jeux du catalogue
/// (IGDB) et demandes.
library;

/// Où en est une demande de jeu, avec les mots qu'on montre à la maison.
enum GameRequestStatus {
  pending('En attente'),
  approved('Acceptée'),
  searching('Recherche en cours'),
  downloading('Téléchargement'),
  importing('Rangement'),
  available('Disponible'),
  failed('Échec'),
  declined('Refusée'),
  cancelled('Annulée'),
  unknown('État inconnu');

  const GameRequestStatus(this.label);

  final String label;

  static GameRequestStatus parse(Object? raw) {
    final value = raw?.toString().trim().toLowerCase();
    for (final status in values) {
      if (status.name == value) return status;
    }
    return unknown;
  }

  /// La demande est encore en cours (ni finie, ni abandonnée).
  bool get isOpen =>
      this == pending ||
      this == approved ||
      this == searching ||
      this == downloading ||
      this == importing;

  /// La demande s'est arrêtée sans donner le jeu : on le dit, et on peut
  /// redemander.
  bool get isRefusal => this == failed || this == declined;

  /// Le statut Seerr qui donne la même pastille sur l'affiche
  /// (SeerrMediaStatus : 2 demandé, 3 en route, 5 prêt), ou null.
  int? get seerrMediaStatus => switch (this) {
    pending => 2,
    approved || searching || downloading || importing => 3,
    available => 5,
    _ => null,
  };
}

/// Une console que ROMarrNG sait récupérer, rangée par SeerrNG en « retro »
/// ou « modern ».
class GameSystem {
  const GameSystem({
    required this.slug,
    required this.name,
    required this.group,
  });

  /// Null quand la console n'est pas proposée aux demandes.
  static GameSystem? fromJson(Map<dynamic, dynamic> json) {
    final slug = json['slug']?.toString() ?? '';
    final group = json['group']?.toString() ?? '';
    if (slug.isEmpty || (group != 'retro' && group != 'modern')) return null;
    final name = json['name']?.toString() ?? '';
    return GameSystem(slug: slug, name: name.isEmpty ? slug : name, group: group);
  }

  final String slug;
  final String name;

  /// La catégorie SeerrNG : « retro » ou « modern ».
  final String group;
}

/// Un jeu du catalogue de SeerrNG (IGDB).
class CatalogGame {
  const CatalogGame({
    required this.igdbId,
    required this.title,
    this.summary = '',
    this.coverUrl,
    this.year,
    this.platforms = const [],
    this.genres = const [],
    this.screenshots = const [],
    this.rating,
    this.systemSlugs = const [],
  });

  /// [baseUrl] sert aux images relatives.
  factory CatalogGame.fromJson(Map<dynamic, dynamic> json, String baseUrl) {
    final igdb = json['igdbId'] ?? json['catalogId'] ?? json['id'];
    return CatalogGame(
      igdbId: int.tryParse(igdb?.toString() ?? '') ?? 0,
      title: (json['title'] ?? json['name'] ?? '').toString(),
      summary: (json['summary'] ?? '').toString(),
      coverUrl: absoluteServerUrl(json['coverUrl'], baseUrl),
      year: _year(json['releaseDate']),
      platforms: _names(json['platformOptions']).isNotEmpty
          ? _names(json['platformOptions'])
          : _names(json['platforms']),
      genres: _names(json['genres']),
      screenshots: [
        for (final shot
            in (json['screenshots'] is List ? json['screenshots'] as List : const []))
          ?absoluteServerUrl(shot is Map ? shot['url'] : shot, baseUrl),
      ],
      rating: _rating(json['rating']),
      systemSlugs: [
        for (final system
            in (json['emulationSystems'] is List
                ? json['emulationSystems'] as List
                : const []))
          if (system is Map && (system['slug']?.toString() ?? '').isNotEmpty)
            system['slug'].toString(),
      ],
    );
  }

  /// Copie avec d'autres consoles (fusion d'une recherche sur toutes).
  CatalogGame withSystems(List<String> slugs) => CatalogGame(
    igdbId: igdbId,
    title: title,
    summary: summary,
    coverUrl: coverUrl,
    year: year,
    platforms: platforms,
    genres: genres,
    screenshots: screenshots,
    rating: rating,
    systemSlugs: slugs,
  );

  /// L'identifiant IGDB, celui que SeerrNG attend pour une demande.
  final int igdbId;
  final String title;
  final String summary;
  final String? coverUrl;
  final int? year;
  final List<String> platforms;
  final List<String> genres;
  final List<String> screenshots;

  /// Note sur 10 (IGDB la donne sur 100), ou null.
  final double? rating;

  /// VJOD 5.59 : les consoles ouvertes aux demandes où SeerrNG range ce jeu
  /// (`emulationSystems`), pour demander sans avoir choisi la console avant.
  final List<String> systemSlugs;

  /// Image de fond : une capture en grand, sinon la jaquette en grand.
  String? get backdropUrl {
    final source = screenshots.isNotEmpty ? screenshots.first : coverUrl;
    return source == null ? null : igdbSize(source, 't_1080p');
  }

  /// Jaquette nette pour une affiche.
  String? get posterUrl =>
      coverUrl == null ? null : igdbSize(coverUrl!, 't_cover_big');
}

/// Une demande de jeu (de la maison, pas seulement la sienne).
class GameRequest {
  const GameRequest({
    required this.id,
    required this.title,
    required this.status,
    this.catalogId,
    this.coverUrl,
    this.platformSlug,
    this.platformName,
    this.percent,
    this.canCancel = false,
    this.message,
    this.requestedBy,
  });

  /// Lit un résultat de `/request/software/status` (`{request, status,
  /// message}`) ou la demande seule.
  factory GameRequest.fromJson(Map<dynamic, dynamic> json, String baseUrl) {
    final inner = json['request'] is Map ? json['request'] as Map : json;
    final platform = inner['platform'] is Map ? inner['platform'] as Map : null;
    final actions = inner['actions'] is Map ? inner['actions'] as Map : null;
    final by = inner['requestedBy'] is Map ? inner['requestedBy'] as Map : null;
    final percent = inner['percent'];
    final message = json['message'] ?? inner['error'];
    return GameRequest(
      id: int.tryParse(inner['id']?.toString() ?? '') ?? 0,
      title: (inner['title'] ?? '').toString(),
      status: GameRequestStatus.parse(json['status'] ?? inner['status']),
      catalogId: int.tryParse(inner['catalogId']?.toString() ?? ''),
      coverUrl: absoluteServerUrl(inner['coverUrl'], baseUrl),
      platformSlug: platform?['slug']?.toString(),
      platformName: platform?['name']?.toString(),
      percent: percent is num ? percent.toDouble() : null,
      canCancel: actions?['cancel'] == true,
      message: message is String && message.trim().isNotEmpty
          ? message.trim()
          : null,
      requestedBy: by?['displayName']?.toString(),
    );
  }

  final int id;
  final String title;
  final GameRequestStatus status;

  /// L'identifiant IGDB du jeu demandé.
  final int? catalogId;
  final String? coverUrl;
  final String? platformSlug;
  final String? platformName;

  /// Avancement du téléchargement, de 0 à 100, quand il est connu.
  final double? percent;

  /// ROMarrNG accepte d'arrêter le téléchargement en cours.
  final bool canCancel;

  /// L'explication de SeerrNG (souvent en anglais), en cas d'échec.
  final String? message;
  final String? requestedBy;

  /// Une demande en attente se retire ; une demande lancée s'annule si
  /// ROMarrNG le permet.
  bool get canWithdraw => status == GameRequestStatus.pending;

  /// Ce que la ligne d'état affiche, avec le pourcentage s'il est connu.
  String get statusText {
    final p = percent;
    if (status == GameRequestStatus.downloading && p != null && p > 0) {
      return '${status.label} ${p.clamp(0, 100).round()} %';
    }
    return status.label;
  }

  /// La même demande pour ce jeu sur cette console ?
  bool matches(CatalogGame game, GameSystem? system) {
    if (catalogId == null || catalogId != game.igdbId) return false;
    return system == null || platformSlug == null || platformSlug == system.slug;
  }
}

/// Les demandes à montrer : celles en cours ou prêtes, puis celles qui ont
/// échoué ou été refusées, si rien n'a été redemandé depuis pour ce jeu sur
/// cette console.
List<GameRequest> followedRequests(List<GameRequest> requests) {
  String about(GameRequest r) => '${r.catalogId}|${r.platformSlug}';
  final live = [
    for (final r in requests)
      if (r.status.isOpen || r.status == GameRequestStatus.available) r,
  ];
  final covered = {for (final r in live) about(r)};
  final last = <String, GameRequest>{};
  for (final r in requests) {
    final known = last[about(r)];
    if (known == null || r.id > known.id) last[about(r)] = r;
  }
  return [
    ...live,
    for (final MapEntry(:key, :value) in last.entries)
      if (value.status.isRefusal && !covered.contains(key)) value,
  ];
}

/// La demande à montrer pour [game] sur [system], s'il y en a une.
GameRequest? followedRequestFor(
  List<GameRequest> requests,
  CatalogGame game,
  GameSystem? system,
) => followedRequests(
  requests,
).where((r) => r.matches(game, system)).firstOrNull;

/// Image utilisable par l'appli : adresse complète, https forcé pour les
/// adresses « //images.igdb.com », relative complétée par [baseUrl].
String? absoluteServerUrl(Object? raw, String baseUrl) {
  final url = raw?.toString().trim() ?? '';
  if (url.isEmpty) return null;
  if (url.startsWith('http://') || url.startsWith('https://')) return url;
  if (url.startsWith('//')) return 'https:$url';
  if (baseUrl.isEmpty) return null;
  return url.startsWith('/') ? '$baseUrl$url' : '$baseUrl/$url';
}

/// Change la taille d'une image IGDB (t_thumb, t_cover_big, t_1080p…),
/// y compris quand elle passe par un relais d'images (`?url=`).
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

/// L'année de sortie : en texte ISO, en millisecondes ou en secondes.
int? _year(Object? raw) {
  if (raw == null) return null;
  if (raw is num) {
    final v = raw.toInt();
    final ms = v < 100000000000 ? v * 1000 : v;
    return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).year;
  }
  final text = raw.toString();
  if (RegExp(r'^\d{4}$').hasMatch(text)) return int.parse(text);
  return DateTime.tryParse(text)?.year;
}

/// Des noms, ou des objets avec un « name ».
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
