import 'package:flutter/foundation.dart';
import 'package:server_core/server_core.dart';

import 'romm_service.dart';

/// Les consoles et les jeux déjà lus (RomM, serveur), partagés par tous les
/// écrans Jeux : une liste n'est demandée qu'une fois, même par deux écrans en
/// même temps. Un échec n'est jamais gardé : la demande suivante repart.
class GameLists {
  const GameLists._();

  /// De quoi remplir une rangée de jaquettes. RomM rend la fiche complète de
  /// chaque jeu : lire toute la console pour ça figeait l'ouverture de Jeux.
  static const int firstCount = 48;

  static final Map<String, _Kept<GameSystem>> _systems = {};
  static final Map<String, _Kept<GameSummary>> _games = {};
  static final Map<String, _Kept<GameSummary>> _first = {};

  static String _key(String libraryId, String system) => '$libraryId|$system';

  /// Les consoles d'une bibliothèque.
  static Future<List<GameSystem>> systems(GamesApi api, String libraryId) =>
      _read(_systems, libraryId, api, null, () => api.getSystems(libraryId));

  /// Tous les jeux d'une console. [count] : son nombre de jeux, s'il est
  /// connu ; tant qu'il ne change pas, la liste sert plus longtemps.
  static Future<List<GameSummary>> all(
    GamesApi api,
    String libraryId,
    String system, {
    int? count,
  }) => _read(
    _games,
    _key(libraryId, system),
    api,
    count,
    () => api.getGames(libraryId, system: system),
  );

  /// Les premiers jeux d'une console, ou tous s'ils sont déjà en mémoire (ou
  /// peu nombreux, ou rendus en une liste légère par le serveur).
  static Future<List<GameSummary>> first(
    GamesApi api,
    String libraryId,
    String system, {
    int? count,
  }) {
    if (api is! RommGamesApi ||
        (count != null && count <= firstCount) ||
        _games[_key(libraryId, system)]?.value(api, count) != null) {
      return all(api, libraryId, system, count: count);
    }
    return _read(
      _first,
      _key(libraryId, system),
      api,
      count,
      () => api.getFirstGames(system, limit: firstCount),
    );
  }

  /// Ce que [systems] rendrait sans rien demander, ou null.
  static List<GameSystem>? knownSystems(GamesApi api, String libraryId) =>
      _systems[libraryId]?.value(api, null);

  /// Ce que [first] rendrait sans rien demander, ou null.
  static List<GameSummary>? knownFirst(
    GamesApi api,
    String libraryId,
    String system, {
    int? count,
  }) {
    final key = _key(libraryId, system);
    return _games[key]?.value(api, count) ?? _first[key]?.value(api, count);
  }

  static Future<List<T>> _read<T>(
    Map<String, _Kept<T>> kept,
    String key,
    GamesApi api,
    int? count,
    Future<List<T>> Function() ask,
  ) {
    final known = kept[key];
    if (known != null && known.serves(api, count)) return known.reading;
    final entry = _Kept<T>(api, count);
    kept[key] = entry;
    return entry.reading = Future.sync(ask).then(
      (list) => entry.list = List.unmodifiable(list),
      onError: (Object error, StackTrace stack) {
        if (identical(kept[key], entry)) kept.remove(key);
        Error.throwWithStackTrace(error, stack);
      },
    );
  }

  /// Chaque test repart de zéro.
  @visibleForTesting
  static void clear() {
    _systems.clear();
    _games.clear();
    _first.clear();
  }
}

/// Une lecture, en cours ou finie.
class _Kept<T> {
  _Kept(this.api, this.count);

  final GamesApi api;
  final int? count;
  late final Future<List<T>> reading;

  /// Null tant que la réponse n'est pas là.
  List<T>? get list => _list;
  List<T>? _list;
  DateTime? _at;

  set list(List<T>? list) {
    _list = list;
    _at = DateTime.now();
  }

  /// Vaut encore pour ce nombre de jeux, et par le même accès : RomM branché
  /// ailleurs n'a pas les mêmes jeux.
  bool serves(GamesApi api, int? count) {
    if (!identical(api, this.api)) return false;
    if (count != null && this.count != null && count != this.count) {
      return false;
    }
    final at = _at;
    if (at == null) return true;
    final same = count != null && count == this.count;
    return DateTime.now().difference(at) <
        (same ? const Duration(hours: 3) : const Duration(minutes: 10));
  }

  List<T>? value(GamesApi api, int? count) => serves(api, count) ? _list : null;
}
