import 'package:dio/dio.dart';

import 'game_request_models.dart';

/// Adresse et clé d'API du serveur SeerrNG.
class GameRequestsConfig {
  const GameRequestsConfig({required this.baseUrl, required this.apiKey});

  final String baseUrl;
  final String apiKey;

  bool get isConfigured => baseUrl.isNotEmpty && apiKey.isNotEmpty;
}

/// Pourquoi SeerrNG n'a pas répondu ce qu'on attendait, en français.
class GameRequestsException implements Exception {
  const GameRequestsException(this.message, {this.alreadyRequested = false});

  final String message;

  /// Le jeu est déjà demandé et la demande est encore ouverte.
  final bool alreadyRequested;

  @override
  String toString() => message;
}

/// Client des demandes de jeux de SeerrNG (clé d'API en `X-Api-Key`).
///
/// SeerrNG est aux jeux ce que Seerr est aux films. VJOD ne fait que lui
/// demander un jeu et suivre la demande ; ROMarrNG (Prowlarr, qBittorrent)
/// tourne derrière, sur le serveur, et range le jeu dans la bibliothèque de
/// RomM. VJOD ne lui parle jamais. Chaque appel a un délai court et toute
/// erreur devient une [GameRequestsException] : rien ici ne doit pouvoir
/// faire tomber l'appli.
class SeerrngGamesClient {
  SeerrngGamesClient(this._config, {Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 8),
              receiveTimeout: const Duration(seconds: 20),
              sendTimeout: const Duration(seconds: 10),
            ),
          );

  final GameRequestsConfig Function() _config;
  final Dio _dio;

  bool get isConfigured => _config().isConfigured;

  String get _base => _config().baseUrl;

  /// Vérifie l'adresse et la clé en lisant les consoles proposées.
  Future<void> checkConnection() async {
    await systems();
  }

  /// Les consoles proposées aux demandes (« retro » puis « modern »).
  Future<List<GameSystem>> systems() async {
    final data = await _get('/request/software/catalog/systems');
    final list = data['results'];
    if (list is! List) return const [];
    final systems = [
      for (final entry in list)
        if (entry is Map) ?GameSystem.fromJson(entry),
    ];
    systems.sort((a, b) {
      if (a.group != b.group) return a.group == 'retro' ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return systems;
  }

  /// Les jeux populaires d'une console.
  Future<List<CatalogGame>> popular(GameSystem system, {int limit = 20}) async {
    final data = await _get(
      '/request/software/catalog/popular',
      query: {'category': system.group, 'system': system.slug, 'limit': limit},
    );
    return _popularGames(data);
  }

  /// Cherche un jeu pour une console.
  Future<List<CatalogGame>> search(
    String query,
    GameSystem system, {
    int limit = 30,
  }) async {
    final text = query.trim();
    if (text.length < 2) return const [];
    final data = await _get(
      '/request/software/catalog/search',
      query: {
        'q': text,
        'category': system.group,
        'system': system.slug,
        'limit': limit,
      },
    );
    return _games(data['results']);
  }

  /// VJOD 5.59 : les populaires de toutes les consoles ouvertes aux demandes
  /// (une requête par catégorie, sans console). [onMissing] : une catégorie
  /// n'a pas répondu, la liste rendue est incomplète.
  Future<List<CatalogGame>> popularEverywhere(
    List<GameSystem> systems, {
    int limit = 20,
    void Function(GameRequestsException failure)? onMissing,
  }) => _everywhere(
    onMissing: onMissing,
    systems,
    (group) => _get(
      '/request/software/catalog/popular',
      query: {'category': group, 'limit': limit},
    ),
    read: _popularGames,
  );

  /// Une réponse sans liste est une panne, pas « aucun jeu populaire ».
  List<CatalogGame> _popularGames(Map<dynamic, dynamic> data) {
    if (data['results'] is! List) {
      throw const GameRequestsException('Réponse inattendue de SeerrNG.');
    }
    return _games(data['results']);
  }

  /// VJOD 5.59 : cherche un jeu sur toutes les consoles ouvertes aux
  /// demandes. Chaque jeu garde les consoles où on peut le demander.
  Future<List<CatalogGame>> searchEverywhere(
    String query,
    List<GameSystem> systems, {
    int limit = 30,
  }) async {
    final text = query.trim();
    if (text.length < 2) return const [];
    return _everywhere(
      systems,
      (group) => _get(
        '/request/software/catalog/search',
        query: {'q': text, 'category': group, 'limit': limit},
      ),
    );
  }

  /// Une requête par catégorie (« retro », « modern »), jeux fusionnés par
  /// id IGDB avec leurs consoles. Une catégorie en panne n'efface pas
  /// l'autre ; l'erreur ne remonte que si toutes échouent.
  Future<List<CatalogGame>> _everywhere(
    List<GameSystem> systems,
    Future<Map<dynamic, dynamic>> Function(String group) load, {
    void Function(GameRequestsException failure)? onMissing,
    List<CatalogGame> Function(Map<dynamic, dynamic> data)? read,
  }) async {
    final games = read ?? (data) => _games(data['results']);
    final groups = {for (final s in systems) s.group}.toList();
    if (groups.isEmpty) return const [];
    final known = {for (final s in systems) s.slug};
    GameRequestsException? failure;
    final pages = await Future.wait([
      for (final group in groups)
        load(group).then<List<CatalogGame>>(games)
            .catchError((Object error) {
          failure ??= error is GameRequestsException
              ? error
              : const GameRequestsException('SeerrNG est injoignable.');
          return const <CatalogGame>[];
        }),
    ]);
    if (failure != null && pages.every((p) => p.isEmpty)) throw failure!;
    if (failure != null) onMissing?.call(failure!);
    final order = <int>[];
    final byId = <int, CatalogGame>{};
    for (final game in pages.expand((p) => p)) {
      final seen = byId[game.igdbId];
      if (seen == null) order.add(game.igdbId);
      final slugs = {...?seen?.systemSlugs, ...game.systemSlugs}
          .where(known.contains)
          .toList();
      byId[game.igdbId] = (seen ?? game).withSystems(slugs);
    }
    return [for (final id in order) byId[id]!];
  }

  /// La fiche complète d'un jeu (captures, genres, résumé).
  Future<CatalogGame> game(int igdbId, GameSystem system) async {
    if (igdbId <= 0) throw const GameRequestsException('Jeu introuvable.');
    final data = await _get(
      '/request/software/catalog/games/$igdbId',
      query: {'category': system.group},
    );
    final raw = data['game'];
    if (raw is! Map) throw const GameRequestsException('Jeu introuvable.');
    final game = CatalogGame.fromJson(raw, _base);
    if (game.title.isEmpty) {
      throw const GameRequestsException('Jeu introuvable.');
    }
    return game;
  }

  /// Les demandes de jeux, les plus récentes d'abord.
  Future<List<GameRequest>> requests({int take = 50}) async {
    final data = await _get(
      '/request/software/status',
      query: {'take': take, 'skip': 0},
    );
    final list = data['results'];
    if (list is! List) return const [];
    return [
      for (final entry in list)
        if (entry is Map) GameRequest.fromJson(entry, _base),
    ];
  }

  /// Demande un jeu pour une console.
  Future<GameRequest> request(CatalogGame game, GameSystem system) async {
    if (game.igdbId <= 0) {
      throw const GameRequestsException('Ce jeu ne peut pas être demandé.');
    }
    final data = await _post(
      '/request/software',
      body: {
        'category': system.group,
        'catalogId': game.igdbId,
        'platformSlug': system.slug,
      },
    );
    if (data['request'] is Map) return GameRequest.fromJson(data, _base);
    throw const GameRequestsException('Réponse inattendue de SeerrNG.');
  }

  /// Retire une demande en attente, ou arrête une demande lancée.
  Future<void> cancel(GameRequest request) async {
    if (request.canWithdraw) {
      await _post('/request/software/status/${request.id}/withdraw');
    } else {
      await _post('/request/software/status/${request.id}/cancel', body: {});
    }
  }

  List<CatalogGame> _games(Object? list) {
    if (list is! List) return const [];
    return [
      for (final entry in list)
        if (entry is Map) CatalogGame.fromJson(entry, _base),
    ].where((g) => g.title.isNotEmpty && g.igdbId > 0).toList(growable: false);
  }

  Future<Map<dynamic, dynamic>> _get(
    String path, {
    Map<String, Object> query = const {},
  }) => _send(
    () => _dio.get<Object?>(_url(path), queryParameters: query, options: _options()),
    needsBody: true,
  );

  Future<Map<dynamic, dynamic>> _post(
    String path, {
    Map<String, Object?>? body,
  }) => _send(
    () => _dio.post<Object?>(_url(path), data: body, options: _options()),
  );

  String _url(String path) {
    final config = _config();
    if (!config.isConfigured) {
      throw const GameRequestsException(
        'SeerrNG n’est pas encore réglé (adresse et clé d’API).',
      );
    }
    return '${config.baseUrl}/api/v1$path';
  }

  Options _options() => Options(
    headers: {'X-Api-Key': _config().apiKey},
    responseType: ResponseType.json,
    // Le corps des erreurs porte un message utile : on le lit nous-mêmes.
    validateStatus: (_) => true,
  );

  Future<Map<dynamic, dynamic>> _send(
    Future<Response<Object?>> Function() call, {
    bool needsBody = false,
  }) async {
    final Response<Object?> response;
    try {
      response = await call();
    } on GameRequestsException {
      rethrow;
    } on DioException catch (error) {
      throw GameRequestsException(_networkMessage(error));
    } catch (_) {
      throw const GameRequestsException('SeerrNG est injoignable.');
    }
    final status = response.statusCode ?? 0;
    final data = response.data;
    final body = data is Map ? data : const <dynamic, dynamic>{};
    if (status >= 200 && status < 300) {
      // Une autre appli à cette adresse répond aussi « 200 », avec sa page :
      // l'adresse passait pour bonne et remplaçait celle de Ma TV.
      if (needsBody && data is! Map) {
        throw const GameRequestsException(
          'Ce n’est pas SeerrNG qui répond à cette adresse.',
        );
      }
      return body;
    }
    throw GameRequestsException(
      _statusMessage(status, body),
      alreadyRequested: status == 409,
    );
  }
}

String _networkMessage(DioException error) {
  switch (error.type) {
    case DioExceptionType.connectionTimeout:
    case DioExceptionType.receiveTimeout:
    case DioExceptionType.sendTimeout:
      return 'SeerrNG met trop de temps à répondre.';
    case DioExceptionType.badCertificate:
      return 'Le certificat de SeerrNG n’est pas reconnu.';
    default:
      return 'SeerrNG est injoignable. Vérifie l’adresse.';
  }
}

String? _serverMessage(Map<dynamic, dynamic> body) {
  final text = body['error'] ?? body['message'];
  if (text is! String || text.trim().isEmpty) return null;
  // Une adresse du serveur n'a rien à faire à l'écran.
  return text.trim().replaceAll(_address, '[adresse]');
}

final _address = RegExp(
  r'https?://\S+|\b\d{1,3}(?:\.\d{1,3}){3}(?::\d+)?|\b[\w-]+(?:\.[\w-]+)*:\d{2,5}\b',
  caseSensitive: false,
);

/// Message clair selon le code HTTP. Les textes de SeerrNG sont en anglais :
/// on les traduit pour les cas connus, sinon on les reprend tels quels.
String _statusMessage(int status, Map<dynamic, dynamic> body) {
  final server = _serverMessage(body) ?? '';
  switch (status) {
    case 401:
    case 403:
      return 'Clé d’API refusée par SeerrNG.';
    case 404:
      return 'Introuvable sur SeerrNG. Vérifie l’adresse.';
    case 409:
      return 'Ce jeu est déjà demandé.';
    case 429:
      return 'Trop de demandes d’un coup, réessaie dans un instant.';
    case 503:
      if (server.toLowerCase().contains('not configured')) {
        return 'SeerrNG n’est pas encore relié à ROMarrNG.';
      }
  }
  if (server.contains('not listed for this system')) {
    return 'Ce jeu n’existe pas sur cette console.';
  }
  if (server.contains('Choose a system')) {
    return 'Cette console n’est pas ouverte aux demandes.';
  }
  // VJOD 5.55 : dire d'où vient la panne au lieu d'un message vague.
  if (status == 502 || status == 504) {
    return 'SeerrNG ne répond pas : le service est sans doute arrêté sur le serveur.';
  }
  if (status >= 500) {
    if (server.isEmpty) return 'SeerrNG a un souci ($status), réessaie plus tard.';
    final short = server.length > 120 ? '${server.substring(0, 120)}…' : server;
    return 'SeerrNG a un souci ($status) : $short';
  }
  return server.isNotEmpty ? server : 'Réponse inattendue de SeerrNG.';
}
