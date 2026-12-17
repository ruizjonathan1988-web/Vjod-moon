import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';

import '../auth/repositories/server_repository.dart';
import '../auth/repositories/session_repository.dart';
import '../data/services/vjod/tv_sources.dart' show maTvServiceRelay;
import '../util/vjod_home_server.dart';

/// Le serveur SeerrNG des demandes de jeux, un par utilisateur.
///
/// SeerrNG est aux jeux ce que Seerr est aux films : on y demande un jeu,
/// ROMarrNG le récupère sur le serveur et le range dans RomM.
class GameRequestsPreferences {
  GameRequestsPreferences(this._store, this._session);

  final PreferenceStore _store;
  final SessionRepository _session;

  String _userKey(String key) =>
      'game_requests_${key}_${_session.activeUserId ?? ''}';

  /// Adresse de SeerrNG, sans barre finale (ex. https://jeux.exemple.fr).
  String get baseUrl => _store.getString(_userKey('url')) ?? '';

  /// Clé d'API de SeerrNG (Réglages › Général › Clé d'API).
  String get apiKey => _store.getString(_userKey('api_key')) ?? '';

  /// Réglé à la main sur cet appareil (adresse et clé).
  bool get isManual => baseUrl.isNotEmpty && apiKey.isNotEmpty;

  /// VJOD 5.56 : sans réglage à la main, VJOD passe par Ma TV (3.126), qui
  /// connaît la clé : plus rien à taper.
  bool get usesMaTv => !isManual && maTvServiceRelay('seerrng') != null;

  /// L'adresse et la clé vraiment utilisées.
  String get effectiveUrl => isManual ? baseUrl : (maTvServiceRelay('seerrng')?.url ?? '');
  String get effectiveKey => isManual ? apiKey : (maTvServiceRelay('seerrng')?.key ?? '');

  bool get isConfigured => effectiveUrl.isNotEmpty && effectiveKey.isNotEmpty;

  /// VJOD : l'adresse proposée d'office, SeerrNG étant installé à côté de
  /// Jellyfin (`/seerrng` à la place de `/jellyfin`). '' si rien ne convient.
  String get suggestedUrl {
    var active = '';
    try {
      final serverId = _session.activeServerId;
      final getIt = GetIt.instance;
      if (serverId != null && getIt.isRegistered<ServerRepository>()) {
        active = getIt<ServerRepository>().getServer(serverId)?.address ?? '';
      }
    } catch (_) {}
    return siblingServiceAddress(homeOrActiveJellyfin(active), 'seerrng');
  }

  /// La dernière console choisie, pour la retrouver en revenant.
  String get lastSystem => _store.getString(_userKey('system')) ?? '';

  Future<void> setLastSystem(String slug) =>
      _store.setString(_userKey('system'), slug);

  Future<void> save({required String baseUrl, required String apiKey}) async {
    await _store.setString(_userKey('url'), normalizeServerUrl(baseUrl));
    await _store.setString(_userKey('api_key'), apiKey.trim());
  }

  Future<void> clear() async {
    for (final key in ['url', 'api_key', 'system']) {
      await _store.remove(_userKey(key));
    }
  }
}

/// Adresse propre : espaces, barres finales et « /api/v1 » retirés,
/// https:// ajouté si aucun schéma n'est donné.
String normalizeServerUrl(String raw) {
  var url = raw.trim();
  if (url.isEmpty) return '';
  if (!url.startsWith('http://') && !url.startsWith('https://')) {
    url = 'https://$url';
  }
  while (url.endsWith('/')) {
    url = url.substring(0, url.length - 1);
  }
  if (url.endsWith('/api/v1')) url = url.substring(0, url.length - 7);
  while (url.endsWith('/')) {
    url = url.substring(0, url.length - 1);
  }
  return url;
}
