import 'dart:async';
import 'dart:convert';

import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;

import '../../auth/repositories/user_repository.dart';
import '../../data/services/vjod/tv_sources.dart';
import 'game_pc.dart';
import 'game_pc_service.dart';

/// Les profils Jellyfin qui peuvent ajouter le PC d'un ami (VJOD 5.57 :
/// juan et ava88 ; phil ensuite). Les autres ne voient que les PC où
/// leur profil a été ajouté.
const Set<String> gamePcOwners = {'juan', 'ava88', 'phil'};

/// Si le profil Jellyfin [name] peut ajouter un PC.
bool gamePcOwnerFor(String? name) =>
    gamePcOwners.contains(normalizeGamePcProfile(name));

/// Le profil Jellyfin connecté, en minuscules (vide si inconnu).
String get gamePcProfile {
  try {
    final getIt = GetIt.instance;
    if (!getIt.isRegistered<UserRepository>()) return '';
    return normalizeGamePcProfile(getIt<UserRepository>().currentUser?.name);
  } catch (_) {
    return '';
  }
}

/// Le profil connecté peut ajouter un PC.
bool get gamePcOwner => gamePcOwnerFor(gamePcProfile);

/// Le profil connecté a la carte « PC de jeu » : il peut en ajouter un, ou
/// un ami l'a ajouté à son PC.
bool get gamePcAllowed => gamePcOwner || GamePcStore.configured;

/// Ce que Ma TV (3.131) renvoie : les PC que ce profil peut voir. Les
/// anciens champs (mot de passe Sunshine, Freebox) ne sont jamais lus.
List<GamePcConfig> parseGamePcShare(Object? body) =>
    body is Map ? parseGamePcList(body['pcs']) : const [];

/// Met les PC en commun par Ma TV : celui qui règle un PC l'envoie, les
/// profils qu'il a ajoutés le reçoivent à l'ouverture de Jeux. Ma TV ne
/// garde que les champs de [GamePcConfig.toJson] et refuse qu'un profil
/// change le PC d'un autre.
class GamePcShare {
  static Uri? _uri() {
    try {
      return TvSourcesClient().server?.endpoint('/tv/api/pc_ami');
    } catch (_) {
      return null;
    }
  }

  /// Reprend les PC gardés par Ma TV. Pour ce profil, la liste de Ma TV
  /// remplace celle de l'appareil (un PC retiré là-bas disparaît ici) ;
  /// les PC des autres profils de l'appareil restent. True si quelque
  /// chose a changé.
  static Future<bool> pull({http.Client? client}) async {
    final uri = _uri();
    final me = gamePcProfile;
    if (uri == null || me.isEmpty) return false;
    final c = client ?? http.Client();
    try {
      final res = await c.get(uri).timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return false;
      final body = jsonDecode(utf8.decode(res.bodyBytes));
      if (body is! Map || body['pcs'] is! List) return false;
      final remote = parseGamePcShare(body);
      final all = await GamePcStore.loadAll();
      final next = mergeGamePcShare(all, remote, me);
      if (encodeGamePcList(next) == encodeGamePcList(all)) return false;
      await GamePcStore.saveAll(next);
      return true;
    } catch (_) {
      return false;
    } finally {
      if (client == null) c.close();
    }
  }

  static Future<bool> _post(Map<String, Object> body, http.Client? client) async {
    final uri = _uri();
    if (uri == null) return false;
    final c = client ?? http.Client();
    try {
      final res = await c
          .post(
            uri,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 8));
      return res.statusCode == 200;
    } catch (_) {
      // Pas grave : il sera renvoyé au prochain changement.
      return false;
    } finally {
      if (client == null) c.close();
    }
  }

  /// Envoie un PC ajouté ou changé.
  static Future<bool> push(GamePcConfig pc, {http.Client? client}) =>
      pc.isSet ? _post({'poste': pc.toJson()}, client) : Future.value(false);

  /// Retire un PC pour tout le monde.
  static Future<bool> remove(String id, {http.Client? client}) =>
      _post({'retirer': id}, client);
}

/// Pur, testé : la liste de l'appareil après une lecture de Ma TV. Les PC
/// que [me] voit viennent de Ma TV ; ceux qu'il ne voit pas (autres profils
/// de l'appareil) sont gardés tels quels.
List<GamePcConfig> mergeGamePcShare(
  List<GamePcConfig> local,
  List<GamePcConfig> remote,
  String me,
) {
  final out = [
    for (final pc in local)
      if (!pc.visibleTo(me) && !remote.any((r) => r.id == pc.id)) pc,
  ];
  for (final pc in remote) {
    if (pc.visibleTo(me)) out.add(pc);
  }
  return out;
}
