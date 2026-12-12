import 'dart:convert';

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
    await _store.remove(_userKey('known_games'));
  }

  /// Jeux déjà vus (titre → id IGDB + jaquette). La liste des demandes de
  /// G.G. Requestz ne donne ni l'un ni l'autre : on s'en souvient ici pour
  /// montrer l'affiche et ouvrir la fiche d'une demande.
  Map<String, RequestzKnownGame> get knownGames {
    final raw = _store.getString(_userKey('known_games'));
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      return {
        for (final entry in decoded.entries)
          if (entry.value is Map)
            entry.key.toString(): RequestzKnownGame(
              igdbId: (entry.value as Map)['id']?.toString() ?? '',
              coverUrl: (entry.value as Map)['cover']?.toString(),
            ),
      };
    } catch (_) {
      return const {};
    }
  }

  Future<void> rememberGames(
    Iterable<({String title, String igdbId, String? coverUrl})> games,
  ) async {
    final known = Map.of(knownGames);
    var changed = false;
    for (final game in games) {
      final key = requestzTitleKey(game.title);
      if (key.isEmpty || game.igdbId.isEmpty) continue;
      final previous = known[key];
      if (previous?.igdbId == game.igdbId &&
          previous?.coverUrl == game.coverUrl) {
        continue;
      }
      known.remove(key);
      known[key] = RequestzKnownGame(
        igdbId: game.igdbId,
        coverUrl: game.coverUrl,
      );
      changed = true;
    }
    if (!changed) return;
    // Les 300 plus récents suffisent largement.
    final kept = known.entries.toList();
    final start = kept.length > 300 ? kept.length - 300 : 0;
    await _store.setString(
      _userKey('known_games'),
      jsonEncode({
        for (final entry in kept.skip(start))
          entry.key: {'id': entry.value.igdbId, 'cover': entry.value.coverUrl},
      }),
    );
  }
}

class RequestzKnownGame {
  const RequestzKnownGame({required this.igdbId, this.coverUrl});

  final String igdbId;
  final String? coverUrl;
}

/// Clé de rapprochement d'un titre : minuscules, espaces simples.
String requestzTitleKey(String title) =>
    title.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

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
