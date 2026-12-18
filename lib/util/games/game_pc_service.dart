import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'game_pc.dart';
import 'game_pc_http_stub.dart'
    if (dart.library.io) 'game_pc_http_io.dart';

/// Range la configuration du PC de jeu. Le mot de passe Sunshine va dans le
/// coffre de l'appareil, le reste dans les préférences.
class GamePcStore {
  static const _key = 'vjod_game_pc';
  static const _passwordKey = 'vjod_game_pc_sunshine_password';
  static const _vault = FlutterSecureStorage(
    mOptions: MacOsOptions(usesDataProtectionKeychain: false),
  );

  static bool _configured = false;

  /// Le PC est réglé (adresse valable), d'après la dernière lecture. Sert à
  /// afficher la tuile « Jeux » sans attendre : voir [preload].
  static bool get configured => _configured;

  /// Lit la configuration une fois, pour que [configured] soit juste dès le
  /// premier affichage de l'accueil.
  static Future<void> preload() async {
    await load();
  }

  static Future<GamePcConfig> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final config = GamePcConfig.decode(prefs.getString(_key));
      _configured = config.isSet;
      return config;
    } catch (_) {
      return const GamePcConfig();
    }
  }

  static Future<void> save(GamePcConfig config) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, config.encode());
    _configured = config.isSet;
  }

  static Future<String> password() async {
    try {
      return await _vault.read(key: _passwordKey) ?? '';
    } catch (_) {
      return '';
    }
  }

  static Future<void> setPassword(String value) async {
    try {
      if (value.isEmpty) {
        await _vault.delete(key: _passwordKey);
      } else {
        await _vault.write(key: _passwordKey, value: value);
      }
    } catch (_) {}
  }
}

/// Parle à Sunshine : état du PC, liste des jeux, jaquettes.
class GamePcSunshine {
  static Future<GamePcStatus> status(GamePcConfig config) async {
    final uri = gamePcStatusUri(config.address);
    if (uri == null) return GamePcStatus.offline;
    final body = await gamePcGetText(uri);
    return body == null ? GamePcStatus.offline : parseServerInfo(body);
  }

  /// La liste des jeux, ou null si Sunshine n'a pas répondu (PC éteint,
  /// mauvais identifiant…).
  static Future<List<GamePcGame>?> games(
    GamePcConfig config,
    String password,
  ) async {
    final uri = gamePcAppsUri(config.address);
    if (uri == null || config.sunshineUser.trim().isEmpty) return null;
    final body = await gamePcGetText(
      uri,
      auth: sunshineAuthHeader(config.sunshineUser.trim(), password),
    );
    return body == null ? null : parseSunshineApps(body);
  }

  static Future<Uint8List?> cover(
    GamePcConfig config,
    String password,
    GamePcGame game,
  ) async {
    final uri = gamePcCoverUri(config.address, game.index);
    if (uri == null || config.sunshineUser.trim().isEmpty) return null;
    final bytes = await gamePcGetBytes(
      uri,
      auth: sunshineAuthHeader(config.sunshineUser.trim(), password),
    );
    return bytes == null || bytes.isEmpty ? null : Uint8List.fromList(bytes);
  }
}

/// Ouvre Moonlight (Android seulement). Ailleurs, chaque appel répond
/// « non » pour que l'écran affiche une explication.
class MoonlightLauncher {
  static const _channel = MethodChannel('org.moonfin.vjod/game_pc');

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<bool> isInstalled([
    List<String> packages = moonlightPackages,
  ]) async {
    if (!supported) return false;
    try {
      return await _channel.invokeMethod<bool>(
            'isInstalled',
            {'packages': packages},
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> launch(String pcName, [String? game]) async {
    if (!supported) return false;
    try {
      return await _channel.invokeMethod<bool>('launch', {
            'packages': moonlightPackages,
            'activity': moonlightTrampoline,
            'extras': moonlightExtras(pcName, game),
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Ouvre la page d'une appli dans le magasin de l'appareil (Play Store,
  /// Amazon), Moonlight par défaut.
  static Future<bool> openStore([String package = 'com.limelight']) async {
    if (!supported) return false;
    try {
      return await _channel.invokeMethod<bool>(
            'openStore',
            {'package': package},
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }
}
