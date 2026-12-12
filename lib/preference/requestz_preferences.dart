import 'package:jellyfin_preference/jellyfin_preference.dart';

import '../auth/repositories/session_repository.dart';

/// Le serveur G.G. Requestz lié sur cet appareil, un par utilisateur.
///
/// G.G. Requestz est aux jeux ce que Seerr est aux films : on y demande un
/// jeu, l'automatisation du serveur le récupère et le dépose dans RomM.
class RequestzPreferences {
  RequestzPreferences(this._store, this._session);

  final PreferenceStore _store;
  final SessionRepository _session;

  String _userKey(String key) =>
      'requestz_${key}_${_session.activeUserId ?? ''}';

  /// Adresse du serveur, sans barre finale (ex. https://jeux.exemple.fr).
  String get baseUrl => _store.getString(_userKey('url')) ?? '';

  /// Clé d'API (« ggr_… »), créée dans G.G. Requestz › Profil › Clés d'API.
  String get apiKey => _store.getString(_userKey('api_key')) ?? '';

  bool get isConfigured => baseUrl.isNotEmpty && apiKey.isNotEmpty;

  Future<void> save({required String baseUrl, required String apiKey}) async {
    await _store.setString(_userKey('url'), normalizeRequestzUrl(baseUrl));
    await _store.setString(_userKey('api_key'), apiKey.trim());
  }

  Future<void> clear() async {
    await _store.remove(_userKey('url'));
    await _store.remove(_userKey('api_key'));
  }
}

/// Adresse propre : espaces et barres finales retirés, https:// ajouté si
/// aucun schéma n'est donné.
String normalizeRequestzUrl(String raw) {
  var url = raw.trim();
  if (url.isEmpty) return '';
  if (!url.startsWith('http://') && !url.startsWith('https://')) {
    url = 'https://$url';
  }
  while (url.endsWith('/')) {
    url = url.substring(0, url.length - 1);
  }
  return url;
}
