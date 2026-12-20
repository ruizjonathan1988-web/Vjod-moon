import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'game_pc.dart';
import 'game_pc_share.dart' show gamePcProfile;
import 'game_pc_http_stub.dart'
    if (dart.library.io) 'game_pc_http_io.dart';

/// Range les PC de jeu des amis dans les préférences : nom, adresse, nom
/// Moonlight, jeux et profils, rien de secret. Le PC « choisi » est celui
/// que l'écran montre en premier.
class GamePcStore {
  static const _key = 'vjod_game_pcs';
  static const _selectedKey = 'vjod_game_pc_choisi';

  /// L'ancien réglage (un seul PC), repris une fois puis effacé.
  static const _legacyKey = 'vjod_game_pc';

  /// Ce que les anciennes versions gardaient et qui ne doit plus exister :
  /// le mot de passe d'administration de Sunshine et le jeton Freebox.
  static const _legacyVaultKeys = [
    'vjod_game_pc_sunshine_password',
    'vjod_game_pc_freebox_token',
  ];
  static const _legacyPrefKeys = ['vjod_game_pc_freebox'];
  static const _vault = FlutterSecureStorage(
    mOptions: MacOsOptions(usesDataProtectionKeychain: false),
  );

  static bool _configured = false;
  static bool _purged = false;

  /// Au moins un PC est visible pour ce profil, d'après la dernière lecture.
  /// Sert à afficher la tuile « Jeux » sans attendre : voir [preload].
  static bool get configured => _configured;

  /// Lit les PC une fois, pour que [configured] soit juste dès le premier
  /// affichage de l'accueil.
  static Future<void> preload() async {
    await load();
  }

  /// Tous les PC rangés sur l'appareil (y compris ceux d'autres profils).
  static Future<List<GamePcConfig>> loadAll() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      var pcs = decodeGamePcList(prefs.getString(_key));
      final legacy = prefs.getString(_legacyKey);
      if (legacy != null) {
        final old = migrateLegacyGamePc(legacy);
        if (old != null && !pcs.any((p) => p.id == old.id)) {
          pcs = [...pcs, old];
          await prefs.setString(_key, encodeGamePcList(pcs));
        }
        await prefs.remove(_legacyKey);
      }
      await _purgeSecrets(prefs);
      return pcs;
    } catch (_) {
      return const [];
    }
  }

  static Future<void> _purgeSecrets(SharedPreferences prefs) async {
    if (_purged) return;
    _purged = true;
    for (final k in _legacyPrefKeys) {
      await prefs.remove(k);
    }
    for (final k in _legacyVaultKeys) {
      try {
        await _vault.delete(key: k);
      } catch (_) {}
    }
  }

  static Future<void> saveAll(List<GamePcConfig> pcs) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, encodeGamePcList(pcs));
    _configured = visibleGamePcs(pcs, gamePcProfile).isNotEmpty;
  }

  /// Les PC que le profil connecté peut voir.
  static Future<List<GamePcConfig>> loadVisible() async {
    final visible = visibleGamePcs(await loadAll(), gamePcProfile);
    _configured = visible.isNotEmpty;
    return visible;
  }

  /// Le PC choisi s'il est visible, sinon le premier visible, sinon vide.
  static Future<GamePcConfig> load() async {
    final visible = await loadVisible();
    if (visible.isEmpty) return const GamePcConfig();
    try {
      final prefs = await SharedPreferences.getInstance();
      final id = prefs.getString(_selectedKey);
      return visible.firstWhere((p) => p.id == id, orElse: () => visible.first);
    } catch (_) {
      return visible.first;
    }
  }

  static Future<void> select(String id) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_selectedKey, id);
    } catch (_) {}
  }

  /// Ajoute ou remplace un PC, et le choisit.
  static Future<void> save(GamePcConfig pc) async {
    await saveAll(upsertGamePc(await loadAll(), pc));
    await select(pc.id);
  }

  static Future<void> remove(String id) async {
    await saveAll(removeGamePc(await loadAll(), id));
  }
}

/// Parle à Sunshine : seulement l'état du PC (/serverinfo, sans mot de
/// passe). La liste des jeux et les jaquettes demandaient le mot de passe
/// d'administration du PC : VJOD ne les lit plus.
class GamePcSunshine {
  static Future<GamePcStatus> status(GamePcConfig config) async {
    final uri = gamePcStatusUri(config.address);
    if (uri == null) return GamePcStatus.offline;
    final body = await gamePcGetText(uri);
    return body == null ? GamePcStatus.offline : parseServerInfo(body);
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
