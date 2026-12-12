import 'package:dio/dio.dart';

import 'requestz_models.dart';

/// Adresse et clé d'API du serveur G.G. Requestz.
class RequestzConfig {
  const RequestzConfig({required this.baseUrl, required this.apiKey});

  final String baseUrl;
  final String apiKey;

  bool get isConfigured => baseUrl.isNotEmpty && apiKey.isNotEmpty;
}

/// Pourquoi G.G. Requestz n'a pas répondu ce qu'on attendait, en français.
class RequestzException implements Exception {
  const RequestzException(this.message, {this.alreadyRequested = false});

  final String message;

  /// Le jeu est déjà demandé et la demande est encore ouverte.
  final bool alreadyRequested;

  @override
  String toString() => message;
}

/// Client de l'API de G.G. Requestz (clé d'API en « Bearer »).
///
/// Il ne fait que demander un jeu et suivre la demande. Le reste (Prowlarr,
/// qBittorrent, dépôt dans RomM) tourne sur le serveur : VJOD n'y parle
/// jamais. Chaque appel a un délai court et toute erreur devient une
/// [RequestzException] : rien ici ne doit pouvoir faire tomber l'appli.
///
/// Portées de clé utilisées : games:read, requests:read, requests:write.
class RequestzClient {
  RequestzClient(this._config, {Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 8),
              receiveTimeout: const Duration(seconds: 15),
              sendTimeout: const Duration(seconds: 10),
            ),
          );

  final RequestzConfig Function() _config;
  final Dio _dio;

  bool get isConfigured => _config().isConfigured;

  /// Vérifie l'adresse et la clé en lisant les demandes de l'utilisateur.
  Future<void> checkConnection() async {
    await myRequests(limit: 1);
  }

  /// Cherche un jeu dans IGDB via G.G. Requestz.
  Future<List<RequestzGame>> search(String query, {int perPage = 20}) async {
    final text = query.trim();
    if (text.length < 2) return const [];
    final data = await _get(
      '/api/search',
      query: {'q': text, 'page': 1, 'per_page': perPage},
    );
    final hits = data['hits'];
    if (hits is! List) return const [];
    final baseUrl = _config().baseUrl;
    return [
      for (final hit in hits)
        if (hit is Map && hit['document'] is Map)
          RequestzGame.fromJson(hit['document'] as Map, baseUrl),
    ].where((game) => game.title.isNotEmpty).toList(growable: false);
  }

  /// Les jeux populaires (rangée « Populaires »).
  Future<List<RequestzGame>> popular({int limit = 20}) =>
      _list('/api/games/popular', limit);

  /// Les sorties récentes (rangée « Récents »).
  Future<List<RequestzGame>> recent({int limit = 20}) =>
      _list('/api/games/recent', limit);

  /// La fiche complète d'un jeu (captures, genres, résumé).
  Future<RequestzGame> game(String igdbId) async {
    if (!RegExp(r'^\d+$').hasMatch(igdbId)) {
      throw const RequestzException('Jeu introuvable.');
    }
    final data = await _get('/api/games/$igdbId');
    final game = RequestzGame.fromJson(data, _config().baseUrl);
    if (game.title.isEmpty) {
      throw const RequestzException('Jeu introuvable.');
    }
    return game;
  }

  Future<List<RequestzGame>> _list(String path, int limit) async {
    final data = await _get(path, query: {'page': 1, 'limit': limit});
    final list = data['games'] ?? data['items'];
    if (list is! List) return const [];
    final baseUrl = _config().baseUrl;
    return [
      for (final entry in list)
        if (entry is Map) RequestzGame.fromJson(entry, baseUrl),
    ].where((game) => game.title.isNotEmpty).toList(growable: false);
  }

  /// Les demandes de l'utilisateur, les plus récentes d'abord.
  Future<List<RequestzRequest>> myRequests({int limit = 50}) async {
    final data = await _get('/api/request', query: {'limit': limit});
    final list = data['requests'];
    if (list is! List) return const [];
    return [
      for (final entry in list)
        if (entry is Map) RequestzRequest.fromJson(entry),
    ];
  }

  /// Demande un jeu. Renvoie la demande créée (souvent « En attente »).
  Future<RequestzRequest> request(RequestzGame game) async {
    final data = await _post(
      '/api/request',
      body: {
        'request_type': 'game',
        'title': game.title,
        if (game.igdbId.isNotEmpty) 'igdb_id': game.igdbId,
        'platforms': game.platforms,
        'priority': 'medium',
        'description': 'Demandé depuis VJOD',
      },
    );
    final created = data['request'];
    if (created is Map) return RequestzRequest.fromJson(created);
    throw const RequestzException('Réponse inattendue de G.G. Requestz.');
  }

  /// Retire une demande encore ouverte.
  Future<void> cancel(int requestId) async {
    await _post('/api/request/rescind', body: {'request_id': requestId});
  }

  Future<Map<dynamic, dynamic>> _get(
    String path, {
    Map<String, Object> query = const {},
  }) => _send(() => _dio.get<Object?>(
    _url(path),
    queryParameters: query,
    options: _options(),
  ));

  Future<Map<dynamic, dynamic>> _post(
    String path, {
    required Map<String, Object?> body,
  }) => _send(() => _dio.post<Object?>(
    _url(path),
    data: body,
    options: _options(),
  ));

  String _url(String path) {
    final config = _config();
    if (!config.isConfigured) {
      throw const RequestzException(
        'G.G. Requestz n’est pas encore réglé (adresse et clé d’API).',
      );
    }
    return '${config.baseUrl}$path';
  }

  Options _options() => Options(
    headers: {'Authorization': 'Bearer ${_config().apiKey}'},
    responseType: ResponseType.json,
    // Le corps des erreurs porte un message utile : on le lit nous-mêmes.
    validateStatus: (_) => true,
  );

  Future<Map<dynamic, dynamic>> _send(
    Future<Response<Object?>> Function() call,
  ) async {
    final Response<Object?> response;
    try {
      response = await call();
    } on RequestzException {
      rethrow;
    } on DioException catch (error) {
      throw RequestzException(_networkMessage(error));
    } catch (_) {
      throw const RequestzException('G.G. Requestz est injoignable.');
    }
    final status = response.statusCode ?? 0;
    final data = response.data;
    final body = data is Map ? data : const <dynamic, dynamic>{};
    if (status >= 200 && status < 300 && data is Map) {
      if (body['success'] == false) {
        throw RequestzException(_serverMessage(body) ?? 'Demande refusée.');
      }
      return body;
    }
    throw RequestzException(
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
      return 'G.G. Requestz met trop de temps à répondre.';
    case DioExceptionType.badCertificate:
      return 'Le certificat de G.G. Requestz n’est pas reconnu.';
    default:
      return 'G.G. Requestz est injoignable. Vérifie l’adresse.';
  }
}

String? _serverMessage(Map<dynamic, dynamic> body) {
  final text = body['error'] ?? body['message'];
  return text is String && text.trim().isNotEmpty ? text.trim() : null;
}

/// Message clair selon le code HTTP. Le texte du serveur est en anglais :
/// on ne le reprend pas, sauf pour un cas qu'on ne sait pas nommer.
String _statusMessage(int status, Map<dynamic, dynamic> body) {
  switch (status) {
    case 401:
      return 'Clé d’API refusée par G.G. Requestz.';
    case 403:
      return 'Cette clé d’API n’a pas les droits nécessaires '
          '(games:read, requests:read, requests:write).';
    case 404:
      return 'Introuvable sur G.G. Requestz. Vérifie l’adresse.';
    case 409:
      return 'Ce jeu est déjà demandé.';
    case 429:
      return 'Trop de demandes d’un coup, réessaie dans un instant.';
  }
  if (status >= 500) return 'G.G. Requestz a un souci, réessaie plus tard.';
  return _serverMessage(body) ?? 'Réponse inattendue de G.G. Requestz.';
}
