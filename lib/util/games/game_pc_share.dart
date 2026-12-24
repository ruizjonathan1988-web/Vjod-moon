import 'dart:async';
import 'dart:convert';

import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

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
///
/// Ce qu'elle n'a pas encore reçu est noté par profil : `+id` à renvoyer,
/// `-id` à retirer là-bas, `!id` refusé (gardé ici seulement). Sans cette
/// note, sa liste effacerait le changement à la prochaine ouverture.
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
  /// les PC des autres profils de l'appareil restent, et ceux qu'elle n'a
  /// pas encore reçus repartent. True si quelque chose a changé.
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
      final keep = await _sendWaiting(me, remote, c);
      final all = await GamePcStore.loadAll();
      final next = mergeGamePcShare(all, remote, me, keep: keep);
      if (encodeGamePcList(next) == encodeGamePcList(all)) return false;
      await GamePcStore.saveAll(next);
      return true;
    } catch (_) {
      return false;
    } finally {
      if (client == null) c.close();
    }
  }

  /// Envoie un PC ajouté ou changé. Rend la phrase à montrer si Ma TV ne
  /// l'a pas pris, sinon null.
  static Future<String?> push(GamePcConfig pc, {http.Client? client}) =>
      _change('+${pc.id}', pc, client);

  /// Retire un PC pour tout le monde. Rend la phrase à montrer, ou null.
  static Future<String?> remove(String id, {http.Client? client}) =>
      _change('-$id', null, client);

  static Future<String?> _change(
    String mark,
    GamePcConfig? pc,
    http.Client? client,
  ) async {
    final me = gamePcProfile;
    // Noté avant l'envoi : appli fermée entre-temps, il repartira.
    await _note(me, mark);
    // Pas de Ma TV réglée : les PC restent sur l'appareil, rien à dire.
    if (_uri() == null) return null;
    final c = client ?? http.Client();
    try {
      final (answer, reason) = await _send(me, mark, pc, c);
      return switch (answer) {
        _Answer.taken => null,
        _Answer.refused =>
          pc == null
              ? null
              : 'Ma TV refuse ce réglage ($reason) : il reste sur cet '
                    'appareil seulement.',
        _Answer.silent =>
          pc == null
              ? 'Ma TV ne répond pas : ce PC est retiré ici, et le sera pour '
                    'les autres dès qu\'elle revient.'
              : 'Ma TV ne répond pas : ce réglage est gardé ici, et partira '
                    'dès qu\'elle revient.',
      };
    } finally {
      if (client == null) c.close();
    }
  }

  /// Envoie un changement et note ce qu'il devient.
  static Future<(_Answer, String)> _send(
    String me,
    String mark,
    GamePcConfig? pc,
    http.Client c,
  ) async {
    final id = mark.substring(1);
    try {
      final res = await c
          .post(
            _uri()!,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(pc == null ? {'retirer': id} : {'poste': pc.toJson()}),
          )
          .timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) {
        await _forget(me, mark);
        return (_Answer.taken, '');
      }
      if (res.statusCode == 400 || res.statusCode == 403) {
        // Le renvoyer ne changerait rien.
        await (pc == null ? _forget(me, mark) : _note(me, '!$id'));
        return (_Answer.refused, _reason(res));
      }
    } catch (_) {}
    return (_Answer.silent, '');
  }

  static String _reason(http.Response res) {
    try {
      final body = jsonDecode(utf8.decode(res.bodyBytes));
      final reason = body is Map ? body['error'] : null;
      if (reason is String && reason.isNotEmpty) return reason;
    } catch (_) {}
    return 'erreur ${res.statusCode}';
  }

  /// Renvoie ce que Ma TV n'a pas reçu. Rend les PC pour lesquels la liste
  /// de l'appareil l'emporte sur la sienne ([remote]).
  static Future<Set<String>> _sendWaiting(
    String me,
    List<GamePcConfig> remote,
    http.Client c,
  ) async {
    final marks = await _marks(me);
    if (marks.isEmpty) return const {};
    final all = await GamePcStore.loadAll();
    GamePcConfig? find(List<GamePcConfig> pcs, String id) =>
        pcs.where((p) => p.id == id).firstOrNull;

    final keep = <String>{};
    var silent = false;
    for (final mark in marks) {
      final id = mark.substring(1);
      final mine = find(all, id);
      if (!mark.startsWith('-')) {
        final theirs = find(remote, id);
        // Changé depuis sur un autre appareil : le plus récent l'emporte.
        if (mine == null || (theirs != null && theirs.at > mine.at)) {
          await _forget(me, mark);
          continue;
        }
      }
      keep.add(id);
      if (silent || mark.startsWith('!')) continue;
      final (answer, _) = await _send(
        me,
        mark,
        mark.startsWith('-') ? null : mine,
        c,
      );
      silent = answer == _Answer.silent;
    }
    return keep;
  }

  static String _notesKey(String me) => 'vjod_game_pc_attente_$me';

  static Future<List<String>> _marks(String me) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_notesKey(me)) ?? const [];
  }

  static Future<void> _write(String me, List<String> marks) async {
    final prefs = await SharedPreferences.getInstance();
    if (marks.isEmpty) {
      await prefs.remove(_notesKey(me));
    } else {
      await prefs.setStringList(_notesKey(me), marks);
    }
  }

  static Future<void> _note(String me, String mark) async => _write(me, [
    for (final m in await _marks(me))
      if (m.substring(1) != mark.substring(1)) m,
    mark,
  ]);

  static Future<void> _forget(String me, String mark) async => _write(me, [
    for (final m in await _marks(me))
      if (m != mark) m,
  ]);
}

/// Ce que Ma TV a fait d'un changement.
enum _Answer { taken, refused, silent }

/// Pur, testé : la liste de l'appareil après une lecture de Ma TV. Les PC
/// que [me] voit viennent de Ma TV ; ceux qu'il ne voit pas (autres profils
/// de l'appareil) sont gardés tels quels. [keep] : ceux que Ma TV n'a pas
/// encore reçus, qui restent comme ici (réglés ou retirés).
List<GamePcConfig> mergeGamePcShare(
  List<GamePcConfig> local,
  List<GamePcConfig> remote,
  String me, {
  Set<String> keep = const {},
}) {
  final out = [
    for (final pc in local)
      if (keep.contains(pc.id) ||
          (!pc.visibleTo(me) && !remote.any((r) => r.id == pc.id)))
        pc,
  ];
  for (final pc in remote) {
    if (pc.visibleTo(me) && !keep.contains(pc.id)) out.add(pc);
  }
  return out;
}
