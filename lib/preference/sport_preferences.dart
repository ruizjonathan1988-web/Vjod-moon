import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';

import '../auth/repositories/server_repository.dart';
import '../auth/repositories/session_repository.dart';
import '../data/services/vjod/tv_sources.dart' show maTvServiceRelay;
import '../util/vjod_home_server.dart';
import 'game_requests_preferences.dart' show normalizeServerUrl;

/// VJOD : le serveur Sportarr des demandes de sport, un par utilisateur.
class SportPreferences {
  SportPreferences(this._store, this._session);

  final PreferenceStore _store;
  final SessionRepository _session;

  String _userKey(String key) =>
      'sport_${key}_${_session.activeUserId ?? ''}';

  /// Adresse de Sportarr, sans barre finale.
  String get baseUrl => _store.getString(_userKey('url')) ?? '';

  /// Clé d'API de Sportarr (Réglages › Général).
  String get apiKey => _store.getString(_userKey('api_key')) ?? '';

  /// Réglé à la main sur cet appareil (adresse et clé).
  bool get isManual => baseUrl.isNotEmpty && apiKey.isNotEmpty;

  /// VJOD 5.56 : sans réglage à la main, VJOD passe par Ma TV (3.126), qui
  /// connaît la clé : plus rien à taper.
  bool get usesMaTv => !isManual && maTvServiceRelay('sportarr') != null;

  /// L'adresse et la clé vraiment utilisées.
  String get effectiveUrl => isManual ? baseUrl : (maTvServiceRelay('sportarr')?.url ?? '');
  String get effectiveKey => isManual ? apiKey : (maTvServiceRelay('sportarr')?.key ?? '');

  bool get isConfigured => effectiveUrl.isNotEmpty && effectiveKey.isNotEmpty;

  /// L'adresse proposée d'office : Sportarr installé à côté de Jellyfin
  /// (`/sportarr` à la place de `/jellyfin`). '' si rien ne convient.
  String get suggestedUrl {
    var active = '';
    try {
      final serverId = _session.activeServerId;
      final getIt = GetIt.instance;
      if (serverId != null && getIt.isRegistered<ServerRepository>()) {
        active = getIt<ServerRepository>().getServer(serverId)?.address ?? '';
      }
    } catch (_) {}
    return siblingServiceAddress(homeOrActiveJellyfin(active), 'sportarr');
  }

  Future<void> save({required String baseUrl, required String apiKey}) async {
    var url = normalizeServerUrl(baseUrl);
    if (url.endsWith('/api')) url = url.substring(0, url.length - 4);
    await _store.setString(_userKey('url'), url);
    await _store.setString(_userKey('api_key'), apiKey.trim());
  }

  Future<void> clear() async {
    for (final key in ['url', 'api_key']) {
      await _store.remove(_userKey(key));
    }
  }
}
