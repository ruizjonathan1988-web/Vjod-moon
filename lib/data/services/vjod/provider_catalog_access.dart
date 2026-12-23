import 'dart:async';
import 'dart:convert';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:get_it/get_it.dart';

import '../../../preference/seerr_preferences.dart';
import '../../../preference/user_preferences.dart';
import '../../../util/language_codes.dart' show kIso6391To6392;
import 'tv_playlists.dart';
import 'tv_sources.dart';
import 'web_iptv.dart';
import 'xtream_cache_store.dart';
import 'xtream_catalog.dart';

/// The language tags the signed-in profile asked for first, most wanted
/// first. Empty means no preference.
///
/// Sans langues choisies dans Ma TV, la langue audio du compte (celle du
/// serveur, « fra » → `FR`) : « Regarder » lance alors directement cette
/// langue, les autres restent dans « Choisir le fichier » et « Version ».
List<String> currentProviderLanguages() {
  final getIt = GetIt.instance;
  if (!getIt.isRegistered<SeerrPreferences>()) return const [];
  final chosen = getIt<SeerrPreferences>().vjodProviderLanguages;
  if (chosen.isNotEmpty || !getIt.isRegistered<UserPreferences>()) return chosen;
  final audio = getIt<UserPreferences>().get(UserPreferences.defaultAudioLanguage) as String?;
  final tag = providerTagOfLanguage(audio ?? '');
  if (tag.isNotEmpty) return [tag];
  // « Auto » (le réglage par défaut, gardé tel quel sur la plupart des
  // appareils) : la langue de l'appareil, comme le lecteur du serveur.
  final device = providerTagOfLanguage(PlatformDispatcher.instance.locale.languageCode);
  return device.isEmpty ? const [] : [device];
}

/// Les étiquettes des fournisseurs qui ne sont pas le code ISO à deux lettres.
const _providerTagAliases = {
  'ja': 'JP', 'ko': 'KR', 'zh': 'CN', 'el': 'GR', 'sv': 'SE', 'da': 'DK',
  'cs': 'CZ', 'uk': 'UA', 'he': 'IL', 'vi': 'VN', 'fa': 'IR', 'sq': 'AL',
  'nb': 'NO', 'nn': 'NO',
};

/// L'étiquette de fournisseur (`FR`, `EN`…) d'une langue du serveur, en code
/// à trois lettres (`fra`, `fre`) ou à deux (`fr`). Vide pour « auto » ou
/// une langue inconnue.
String providerTagOfLanguage(String code) {
  var c = code.trim().toLowerCase();
  if (c.isEmpty || c == 'auto' || c == 'none') return '';
  // Codes bibliographiques que le serveur peut garder.
  const biblio = {'fre': 'fra', 'ger': 'deu', 'chi': 'zho', 'dut': 'nld', 'gre': 'ell', 'cze': 'ces', 'per': 'fas', 'alb': 'sqi', 'rum': 'ron'};
  c = biblio[c] ?? c;
  if (c.length == 3) {
    final two = kIso6391To6392.entries.where((e) => e.value == c).firstOrNull?.key;
    if (two == null) return '';
    c = two;
  }
  if (c.length != 2) return '';
  return _providerTagAliases[c] ?? c.toUpperCase();
}

XtreamAccount? _accountFrom(String json) {
  if (json.isEmpty) return null;
  try {
    return XtreamAccount.fromJson(jsonDecode(json));
  } catch (_) {
    return null;
  }
}

/// The provider account the house's Jellyfin hands out, if any.
XtreamAccount? _jellyfinAccount(SeerrPreferences prefs) =>
    _accountFrom(prefs.vjodJellyfinProviderAccountJson);

/// The provider account the seedbox last handed this device, if any.
XtreamAccount? _serverAccount(SeerrPreferences prefs) {
  final json = prefs.vjodCatalogServerAccountJson;
  if (json.isEmpty) return null;
  try {
    return XtreamAccount.fromJson(jsonDecode(json));
  } catch (_) {
    return null;
  }
}

Future<void> _saveServerAccount(
  SeerrPreferences prefs,
  XtreamAccount account,
) async {
  await prefs.setVjodCatalogServerAccountJson(jsonEncode(account.toJson()));
  // Loads the new account's catalogue (already saved on the device) now
  // rather than at the next hourly check.
  currentProviderCatalog()?.warmUp();
}

Future<void>? _bootstrap;

/// Reads the account out of the seedbox's file once, for a device that was
/// given the seedbox's address but has never had its file yet.
void _bootstrapServerAccount(SeerrPreferences prefs, String url) {
  _bootstrap ??= () async {
    try {
      final body = await fetchServerCatalog(url);
      if (body == null) return;
      final cache = await compute(decodeCatalogCache, body);
      final provider = cache?.provider;
      if (provider == null) return;
      await writeCatalogCache(
        catalogCacheKey(provider.portal, provider.username),
        body,
      );
      await _saveServerAccount(prefs, provider);
    } finally {
      _bootstrap = null;
    }
  }();
}

/// The provider catalogue this device and profile play from. With the
/// seedbox's address set, the account it hands out wins, so changing
/// provider in Jellyfin moves every device; otherwise the profile's first
/// Xtream source. Null in kids mode (the provider's catalogue isn't
/// filtered) or with no account at all. In a browser, Ma TV only, over HTTPS
/// (see web_iptv.dart): an HTTPS page can't reach a plain-HTTP provider.
XtreamCatalog? currentProviderCatalog() {
  final getIt = GetIt.instance;
  if (!getIt.isRegistered<SeerrPreferences>()) return null;
  if (getIt.isRegistered<UserPreferences>() &&
      getIt<UserPreferences>().get(UserPreferences.kidsModeEnabled)) {
    return null;
  }
  final prefs = getIt<SeerrPreferences>();
  // Ma TV (IPTV Checker on the seedbox) first: one catalogue drawn from the
  // best accounts of several providers, played through its relay with a
  // fallback, and handed out with the TV's address, so nothing to set.
  final maTv = maTvCatalogAccount();
  if (kIsWeb) {
    if (maTv == null || !webMayUseCatalog(isMaTv: true, portal: maTv.portal)) return null;
  }
  if (maTv != null) {
    final catalog = XtreamCatalog.maTvUnlessResting(maTv);
    // A Ma TV that failed to hand its catalogue a short while ago (not built
    // yet, unreachable, too slow) gives way to the other sources until it
    // answers again.
    if (catalog != null) {
      catalog.serverCatalogUrl = '';
      catalog.onServerAccount = null;
      return catalog;
    }
  }
  // Never a provider read directly in a browser, even when Ma TV is resting.
  // With nothing to stand in, a resting Ma TV is still the one to ask.
  XtreamCatalog? onlyMaTv() {
    final catalog = maTv == null ? null : XtreamCatalog.forPlaylists([maTv.toPlaylist()]);
    return catalog
      ?..serverCatalogUrl = ''
      ..onServerAccount = null;
  }

  if (kIsWeb) return onlyMaTv();
  final serverUrl = prefs.vjodCatalogServerUrl;
  final fromServer = serverUrl.isEmpty ? null : _serverAccount(prefs);
  if (serverUrl.isNotEmpty && fromServer == null) {
    _bootstrapServerAccount(prefs, serverUrl);
  }
  // The seedbox's file first (set by hand on the owner's devices), then the
  // account Jellyfin hands out to the whole house, then the profile's own.
  final catalog = XtreamCatalog.forPlaylists([
    ?fromServer?.toPlaylist(),
    ?_jellyfinAccount(prefs)?.toPlaylist(),
    ...TvPlaylists.decode(prefs.vjodTvPlaylistsJson),
  ]);
  if (catalog == null) return onlyMaTv();
  catalog.serverCatalogUrl = serverUrl;
  catalog.onServerAccount = (account) =>
      unawaited(_saveServerAccount(prefs, account));
  return catalog;
}

/// Ma TV's films and series, read like a provider's: its Xtream-shaped
/// address on the seedbox, "vjod" and the TV's key as login.
XtreamAccount? maTvCatalogAccount() {
  final server = TvSourcesClient().server;
  if (server == null) return null;
  return XtreamAccount(portal: '${server.url}/tv/xc', username: 'vjod', password: server.key);
}

/// Whether this device plays the provider's catalogue with the account the
/// seedbox hands out rather than one saved in a profile.
bool providerAccountFromServer() {
  final getIt = GetIt.instance;
  if (!getIt.isRegistered<SeerrPreferences>()) return false;
  if (maTvCatalogAccount() != null) return true;
  final prefs = getIt<SeerrPreferences>();
  return (prefs.vjodCatalogServerUrl.isNotEmpty &&
          _serverAccount(prefs) != null) ||
      _jellyfinAccount(prefs) != null;
}
