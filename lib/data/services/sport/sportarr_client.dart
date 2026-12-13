import 'package:dio/dio.dart';

/// VJOD : Sportarr, le « Sonarr du sport ». On y demande une compétition
/// (Ligue 1, UFC, F1…) : Sportarr la suit et récupère chaque nouvel
/// événement, que Jellyfin range ensuite comme le reste. Toute erreur
/// devient une [SportException] : rien ici ne doit faire tomber l'appli.
class SportConfig {
  const SportConfig({required this.baseUrl, required this.apiKey});

  final String baseUrl;
  final String apiKey;

  bool get isConfigured => baseUrl.isNotEmpty && apiKey.isNotEmpty;
}

class SportException implements Exception {
  const SportException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Une compétition, trouvée dans le catalogue ou déjà suivie.
class SportLeague {
  const SportLeague({
    required this.externalId,
    required this.name,
    required this.sport,
    this.libraryId,
    this.country,
    this.formedYear,
    this.imageUrl,
    this.description,
    this.monitored = false,
    this.eventCount = 0,
    this.fileCount = 0,
  });

  /// Identifiant TheSportsDB, commun au catalogue et à la bibliothèque.
  final String externalId;
  final String name;
  final String sport;

  /// Id dans Sportarr quand la compétition est déjà suivie.
  final int? libraryId;
  final String? country;
  final String? formedYear;
  final String? imageUrl;
  final String? description;
  final bool monitored;
  final int eventCount;
  final int fileCount;

  bool get inLibrary => libraryId != null;

  /// Une ligne sous le nom : sport, pays, année.
  String get subtitle => [
    sportLabel(sport),
    ?country,
    ?formedYear,
  ].where((s) => s.trim().isNotEmpty).join(' · ');

  /// Ce que renvoie la recherche du catalogue (champs à la TheSportsDB).
  static SportLeague? fromCatalog(Map<dynamic, dynamic> json) {
    final id = _text(json['idLeague']);
    final name = _text(json['strLeague']);
    if (id == null || name == null) return null;
    return SportLeague(
      externalId: id,
      name: name,
      sport: _text(json['strSport']) ?? '',
      country: _text(json['strCountry']),
      formedYear: _year(json['intFormedYear']),
      imageUrl:
          _text(json['strPoster']) ??
          _text(json['strBadge']) ??
          _text(json['strLogo']),
      description: _text(json['strDescriptionEN']),
    );
  }

  /// Une compétition déjà suivie par Sportarr.
  static SportLeague? fromLibrary(
    Map<dynamic, dynamic> json,
    String base, {
    String apiKey = '',
  }) {
    final id = json['id'];
    final name = _text(json['name']);
    if (id is! int || name == null) return null;
    return SportLeague(
      externalId: _text(json['externalId']) ?? '',
      name: name,
      sport: _text(json['sport']) ?? '',
      libraryId: id,
      country: _text(json['country']),
      formedYear: _year(json['formedYear']),
      imageUrl: _image(
        _text(json['posterUrl']) ??
            _text(json['logoUrl']) ??
            _text(json['bannerUrl']),
        base,
        apiKey,
      ),
      description: _text(json['description']),
      monitored: json['monitored'] == true,
      eventCount: _int(json['eventCount']),
      fileCount: _int(json['fileCount']),
    );
  }
}

/// Un événement à venir ou passé d'une compétition suivie.
class SportEvent {
  const SportEvent({
    required this.id,
    required this.title,
    required this.date,
    this.leagueName,
    this.imageUrl,
    this.hasFile = false,
    this.monitored = false,
  });

  final int id;
  final String title;
  final DateTime date;
  final String? leagueName;
  final String? imageUrl;
  final bool hasFile;
  final bool monitored;

  static SportEvent? fromJson(
    Map<dynamic, dynamic> json,
    String base, {
    String apiKey = '',
  }) {
    final id = json['id'];
    final title = _text(json['title']);
    final date = DateTime.tryParse(_text(json['eventDate']) ?? '');
    if (id is! int || title == null || date == null) return null;
    final images = json['images'];
    final firstImage = images is List && images.isNotEmpty
        ? _text(images.first)
        : null;
    return SportEvent(
      id: id,
      title: title,
      // Sportarr range les dates en UTC, parfois sans le « Z ».
      date: date.isUtc
          ? date
          : DateTime.utc(
              date.year,
              date.month,
              date.day,
              date.hour,
              date.minute,
              date.second,
            ),
      leagueName: _text(json['leagueName']),
      imageUrl: _image(
        firstImage ?? _text(json['leagueLogoUrl']),
        base,
        apiKey,
      ),
      hasFile: json['hasFile'] == true,
      monitored: json['monitored'] == true,
    );
  }

  /// « Disponible », « Prévu » ou « En attente » pour la carte.
  String statusText(DateTime now) {
    if (hasFile) return 'Disponible';
    if (date.isAfter(now)) return 'Prévu';
    return 'En attente';
  }
}

class SportarrClient {
  SportarrClient(this._config, {Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 8),
              receiveTimeout: const Duration(seconds: 25),
              sendTimeout: const Duration(seconds: 10),
            ),
          );

  final SportConfig Function() _config;
  final Dio _dio;

  bool get isConfigured => _config().isConfigured;

  String get _base => _config().baseUrl;

  /// Vérifie l'adresse et la clé ; renvoie la version de Sportarr.
  Future<String> checkConnection() async {
    final data = await _get('/api/system/status');
    if (data is! Map) {
      throw const SportException('Ce serveur ne répond pas comme Sportarr.');
    }
    final app = _text(data['appName']) ?? '';
    if (app.isNotEmpty && app.toLowerCase() != 'sportarr') {
      throw SportException('Ce serveur est $app, pas Sportarr.');
    }
    return _text(data['version']) ?? '';
  }

  /// Les compétitions déjà suivies.
  Future<List<SportLeague>> library() async {
    final data = await _get('/api/leagues');
    if (data is! List) return const [];
    final leagues = [
      for (final entry in data)
        if (entry is Map) ?SportLeague.fromLibrary(
            entry,
            _base,
            apiKey: _config().apiKey,
          ),
    ];
    leagues.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return leagues;
  }

  /// Cherche une compétition dans le catalogue, en marquant celles déjà
  /// suivies (même identifiant TheSportsDB).
  Future<List<SportLeague>> search(
    String query, {
    List<SportLeague> library = const [],
  }) async {
    final text = query.trim();
    if (text.length < 2) return const [];
    final data = await _get('/api/leagues/search/${Uri.encodeComponent(text)}');
    if (data is! List) return const [];
    final byId = {
      for (final league in library)
        if (league.externalId.isNotEmpty) league.externalId: league,
    };
    return [
      for (final entry in data)
        if (entry is Map)
          if (SportLeague.fromCatalog(entry) case final found?)
            byId[found.externalId] ?? found,
    ];
  }

  /// Demande une compétition : Sportarr la suit et récupère ses prochains
  /// événements (ses réglages par défaut décident du dossier et de la
  /// qualité).
  Future<void> request(SportLeague league) async {
    if (league.inLibrary) {
      throw SportException(
        league.monitored
            ? '${league.name} est déjà suivie.'
            : '${league.name} est en pause dans Sportarr : réactive-la là-bas.',
      );
    }
    await _send(
      () => _dio.post<Object?>(
        _url('/api/leagues'),
        data: {
          'externalId': league.externalId,
          'name': league.name,
          'sport': league.sport,
          if (league.country != null) 'country': league.country,
          if (league.description != null) 'description': league.description,
          'monitored': true,
        },
        options: _options(),
      ),
    );
  }

  /// Les événements suivis de [from] à [to] (par défaut, les deux
  /// prochaines semaines), triés par date.
  Future<List<SportEvent>> upcoming({DateTime? from, DateTime? to}) async {
    final start = (from ?? DateTime.now()).toUtc();
    final end = (to ?? start.add(const Duration(days: 14))).toUtc();
    final data = await _get(
      '/api/calendar',
      query: {
        'start': start.toIso8601String(),
        'end': end.toIso8601String(),
      },
    );
    if (data is! List) return const [];
    final events = [
      for (final entry in data)
        if (entry is Map) ?SportEvent.fromJson(entry, _base, apiKey: _config().apiKey),
    ];
    events.sort((a, b) => a.date.compareTo(b.date));
    return events;
  }

  Future<Object?> _get(String path, {Map<String, Object> query = const {}}) =>
      _send(
        () => _dio.get<Object?>(
          _url(path),
          queryParameters: query,
          options: _options(),
        ),
      );

  String _url(String path) {
    final config = _config();
    if (!config.isConfigured) {
      throw const SportException(
        'Sportarr n’est pas encore réglé (adresse et clé d’API).',
      );
    }
    return '${config.baseUrl}$path';
  }

  Options _options() => Options(
    headers: {'X-Api-Key': _config().apiKey},
    responseType: ResponseType.json,
    validateStatus: (_) => true,
  );

  Future<Object?> _send(Future<Response<Object?>> Function() call) async {
    final Response<Object?> response;
    try {
      response = await call();
    } on SportException {
      rethrow;
    } on DioException catch (error) {
      throw SportException(_networkMessage(error));
    } catch (_) {
      throw const SportException('Sportarr est injoignable.');
    }
    final status = response.statusCode ?? 0;
    if (status >= 200 && status < 300) return response.data;
    final body = response.data;
    throw SportException(
      _statusMessage(status, body is Map ? body : const <dynamic, dynamic>{}),
    );
  }
}

String _networkMessage(DioException error) {
  switch (error.type) {
    case DioExceptionType.connectionTimeout:
    case DioExceptionType.receiveTimeout:
    case DioExceptionType.sendTimeout:
      return 'Sportarr met trop de temps à répondre.';
    case DioExceptionType.badCertificate:
      return 'Le certificat de Sportarr n’est pas reconnu.';
    default:
      return 'Sportarr est injoignable. Vérifie l’adresse.';
  }
}

String _statusMessage(int status, Map<dynamic, dynamic> body) {
  final server = _text(body['error']) ?? _text(body['message']) ?? '';
  switch (status) {
    case 401:
    case 403:
      return 'Clé d’API refusée par Sportarr.';
    case 404:
      return 'Introuvable sur Sportarr. Vérifie l’adresse.';
    case 409:
      return 'Cette compétition est déjà suivie.';
    case 429:
      return 'Trop de demandes d’un coup, réessaie dans un instant.';
    default:
      if (server.toLowerCase().contains('already')) {
        return 'Cette compétition est déjà suivie.';
      }
      return server.isNotEmpty
          ? 'Sportarr : $server'
          : 'Sportarr a répondu une erreur ($status).';
  }
}

/// Le nom français des sports les plus courants ; les autres restent tels
/// que Sportarr les donne.
String sportLabel(String sport) {
  const labels = {
    'soccer': 'Football',
    'american football': 'Football américain',
    'basketball': 'Basket',
    'ice hockey': 'Hockey',
    'baseball': 'Baseball',
    'rugby': 'Rugby',
    'tennis': 'Tennis',
    'motorsport': 'Sport auto',
    'fighting': 'Sports de combat',
    'golf': 'Golf',
    'cycling': 'Cyclisme',
    'handball': 'Handball',
    'volleyball': 'Volley',
    'cricket': 'Cricket',
    'darts': 'Fléchettes',
    'snooker': 'Snooker',
    'athletics': 'Athlétisme',
  };
  return labels[sport.trim().toLowerCase()] ?? sport;
}

String? _text(Object? value) {
  if (value == null) return null;
  final text = value.toString().trim();
  return text.isEmpty || text == 'null' ? null : text;
}

String? _year(Object? value) {
  final text = _text(value);
  if (text == null || text == '0') return null;
  return text;
}

int _int(Object? value) =>
    value is int ? value : int.tryParse(value?.toString() ?? '') ?? 0;

/// Une image Sportarr : absolue telle quelle, relative rattachée au serveur
/// (avec la clé, une image ne pouvant pas porter d'en-tête).
String? _image(String? url, String base, String apiKey) {
  if (url == null) return null;
  if (url.startsWith('http://') || url.startsWith('https://')) return url;
  if (!url.startsWith('/') || base.isEmpty) return null;
  if (!url.startsWith('/api/') || apiKey.isEmpty) return '$base$url';
  final sep = url.contains('?') ? '&' : '?';
  return '$base$url${sep}apikey=${Uri.encodeQueryComponent(apiKey)}';
}
