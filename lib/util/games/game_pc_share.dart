import 'dart:async';
import 'dart:convert';

import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../auth/repositories/user_repository.dart';
import '../../data/services/vjod/tv_sources.dart';
import 'freebox_service.dart';
import 'freebox_wol.dart';
import 'game_pc.dart';
import 'game_pc_service.dart';

/// VJOD 5.57 : le « PC de ton pote » est réservé à ces profils Jellyfin.
const Set<String> gamePcProfiles = {'juan', 'ava88'};

/// Si le profil Jellyfin [name] a droit au PC de l'ami.
bool gamePcAllowedFor(String? name) =>
    gamePcProfiles.contains((name ?? '').trim().toLowerCase());

/// Le profil Jellyfin connecté a droit au PC de l'ami.
bool get gamePcAllowed {
  try {
    final getIt = GetIt.instance;
    if (!getIt.isRegistered<UserRepository>()) return false;
    return gamePcAllowedFor(getIt<UserRepository>().currentUser?.name);
  } catch (_) {
    return false;
  }
}

/// Ce que Ma TV garde pour les deux joueurs : le PC, le compte Sunshine, la
/// Freebox de l'ami et son association, et quand cela a été changé.
class GamePcShared {
  const GamePcShared({
    required this.pc,
    this.password = '',
    this.freebox = const FreeboxLink(),
    this.freeboxToken = '',
    this.at = 0,
  });

  final GamePcConfig pc;
  final String password;
  final FreeboxLink freebox;
  final String freeboxToken;

  /// Millisecondes depuis 1970 : le plus récent l'emporte.
  final int at;

  Map<String, dynamic> toJson() => {
    'pc': pc.encode(),
    'password': password,
    'freebox': freebox.encode(),
    'freeboxToken': freeboxToken,
    'at': at,
  };

  static GamePcShared? fromJson(Object? json) {
    if (json is! Map) return null;
    final pc = GamePcConfig.decode(json['pc']?.toString());
    if (!pc.isSet) return null;
    return GamePcShared(
      pc: pc,
      password: json['password']?.toString() ?? '',
      freebox: FreeboxLink.decode(json['freebox']?.toString()),
      freeboxToken: json['freeboxToken']?.toString() ?? '',
      at: (json['at'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Met le réglage du PC en commun par Ma TV (3.127) : celui qui le règle le
/// pousse, l'autre le reçoit à l'ouverture de Jeux.
class GamePcShare {
  static const _atKey = 'vjod_game_pc_partage_at';

  static Uri? _uri() {
    try {
      return TvSourcesClient().server?.endpoint('/tv/api/pc_ami');
    } catch (_) {
      return null;
    }
  }

  static Future<int> _localAt() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getInt(_atKey) ?? 0;
    } catch (_) {
      return 0;
    }
  }

  static Future<void> _setLocalAt(int at) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_atKey, at);
    } catch (_) {}
  }

  /// Reprend le réglage gardé par Ma TV s'il est plus récent que celui de
  /// l'appareil. True s'il a changé quelque chose.
  static Future<bool> pull({http.Client? client}) async {
    if (!gamePcAllowed) return false;
    final uri = _uri();
    if (uri == null) return false;
    final c = client ?? http.Client();
    try {
      final res = await c.get(uri).timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return false;
      final body = jsonDecode(utf8.decode(res.bodyBytes));
      final shared = GamePcShared.fromJson(body is Map ? body['pc'] : null);
      if (shared == null || shared.at <= await _localAt()) return false;
      await GamePcStore.save(shared.pc);
      await GamePcStore.setPassword(shared.password);
      await FreeboxStore.save(shared.freebox);
      await FreeboxStore.setToken(shared.freeboxToken);
      await _setLocalAt(shared.at);
      return true;
    } catch (_) {
      return false;
    } finally {
      if (client == null) c.close();
    }
  }

  /// Envoie le réglage de l'appareil à Ma TV, après un changement.
  static Future<void> push({http.Client? client}) async {
    if (!gamePcAllowed) return;
    final uri = _uri();
    if (uri == null) return;
    final pc = await GamePcStore.load();
    if (!pc.isSet) return;
    final shared = GamePcShared(
      pc: pc,
      password: await GamePcStore.password(),
      freebox: await FreeboxStore.load(),
      freeboxToken: await FreeboxStore.token(),
      at: DateTime.now().millisecondsSinceEpoch,
    );
    final c = client ?? http.Client();
    try {
      final res = await c
          .post(
            uri,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'pc': shared.toJson()}),
          )
          .timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) await _setLocalAt(shared.at);
    } catch (_) {
      // Pas grave : il sera renvoyé au prochain changement.
    } finally {
      if (client == null) c.close();
    }
  }
}
