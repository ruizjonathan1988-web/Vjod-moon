import 'package:server_core/server_core.dart';

import '../../data/services/games/local_games.dart';
import '../accent_folding.dart';

/// Library id of the games stored on this device when no server game library
/// can be shown (no Moonbase plugin, or offline). Routes under
/// `/games/local-games` never touch the server.
const String localGamesLibraryId = 'local-games';

/// Whether [libraryId] is the device-only games library.
bool isLocalGamesLibrary(String libraryId) => libraryId == localGamesLibraryId;

/// Whether [gameId] names a game stored on the device (see [LocalGame.idFor]).
bool isLocalGameId(String gameId) => gameId.startsWith('local:');

/// What the Tous · Serveur · Appareil filter keeps.
enum GameOriginFilter {
  all,
  server,
  device;

  /// Value stored in the preferences.
  String get storageKey => name;

  /// Reads a stored value; anything unknown is [all].
  static GameOriginFilter fromStorage(String? value) {
    for (final filter in GameOriginFilter.values) {
      if (filter.storageKey == value) return filter;
    }
    return GameOriginFilter.all;
  }
}

/// One game of the merged library: the server copy, the device copy, or both
/// when the same game is on each side.
class MergedGameEntry {
  const MergedGameEntry({
    required this.system,
    required this.title,
    this.local,
    this.server,
  }) : assert(local != null || server != null);

  /// The device copy, when there is one.
  final LocalGame? local;

  /// The server copy, when there is one.
  final GameSummary? server;

  /// System key shared by the server and the device.
  final String system;

  /// Display title.
  final String title;

  /// A device copy wins: it starts without any download.
  GameOrigin get origin => local != null ? GameOrigin.device : GameOrigin.server;

  /// Id used in the grid: the device id when there is a device copy.
  String get id => local?.id ?? server!.id;

  String get fileName => local?.fileName ?? server!.fileName;

  bool get hasDeviceVersion => local != null;
  bool get hasServerVersion => server != null;

  /// Both sides have the game.
  bool get isDuplicate => local != null && server != null;

  /// The origin to show on the badge under [filter]: a game on both sides
  /// shows « Serveur » when only server games are listed.
  GameOrigin badgeOrigin(GameOriginFilter filter) =>
      filter == GameOriginFilter.server && server != null
      ? GameOrigin.server
      : origin;

  /// Whether this entry is kept by [filter].
  bool matches(GameOriginFilter filter) => switch (filter) {
    GameOriginFilter.all => true,
    GameOriginFilter.server => server != null,
    GameOriginFilter.device => local != null,
  };

  /// A server-shaped summary of this entry, so the existing grid can show it.
  /// A device copy keeps its 'local:' id.
  GameSummary toSummary() {
    final device = local;
    if (device == null) return server!;
    return GameSummary(
      id: device.id,
      title: device.title,
      system: device.system,
      core: server?.core ?? '',
      fileName: device.fileName,
    );
  }
}

final RegExp _bracketTags = RegExp(r'\([^)]*\)|\[[^\]]*\]|\{[^}]*\}');
final RegExp _trailingArticle = RegExp(r',\s*(the|les|le|la|l)\s*$');
final RegExp _leadingArticle = RegExp(r'^(the)\s+');
final RegExp _notLetterOrDigit = RegExp(r'[^a-z0-9]+');
final RegExp _romExtension = RegExp(r'\.[A-Za-z0-9]{1,4}$');

/// Key used to recognize the same game on both sides: lower case, without
/// accents, punctuation, spaces or `(...)` / `[...]` tags, and without a
/// leading « The » or a trailing « , The ».
///
/// `Super Mario Bros. 3 (USA) [!]` and `super mario bros 3` give the same key.
String normalizeGameTitle(String title) {
  var value = foldForSearch(title.trim());
  value = value.replaceAll(_bracketTags, ' ').trim();
  value = value.replaceAll(_trailingArticle, '').trim();
  value = value.replaceAll(_leadingArticle, '');
  value = value.replaceAll('&', 'and');
  return value.replaceAll(_notLetterOrDigit, '');
}

/// [fileName] without its short extension (`.sfc`, `.zip`...).
String _fileStem(String fileName) {
  final name = fileName.trim();
  final match = _romExtension.firstMatch(name);
  if (match == null || match.start == 0) return name;
  return name.substring(0, match.start);
}

/// The keys a game can be recognized by: its title and its file name.
Set<String> _matchKeys(String title, String fileName) => {
  for (final key in [normalizeGameTitle(title), normalizeGameTitle(_fileStem(fileName))])
    if (key.isNotEmpty) key,
};

String _systemKey(String system) => system.trim().toLowerCase();

/// Merges the server games of a system with the device games.
///
/// Only device games of the same system as [system] are kept when [system]
/// is given (compared without case). A device game whose normalized title or
/// file name matches a server game of the same system is merged into one
/// entry carrying both copies; every other game keeps its own entry. The
/// result keeps server games first in their order, then device-only games.
List<MergedGameEntry> mergeGames({
  required List<GameSummary> serverGames,
  required List<LocalGame> localGames,
  String? system,
}) {
  final systemFilter = system == null ? null : _systemKey(system);
  final locals = [
    for (final game in localGames)
      if (systemFilter == null || _systemKey(game.system) == systemFilter) game,
  ];

  // system -> key -> device game, first one wins.
  final localByKey = <String, Map<String, LocalGame>>{};
  for (final game in locals) {
    final bySystem = localByKey.putIfAbsent(_systemKey(game.system), () => {});
    for (final key in _matchKeys(game.title, game.fileName)) {
      bySystem.putIfAbsent(key, () => game);
    }
  }

  final usedLocalIds = <String>{};
  final entries = <MergedGameEntry>[];
  for (final server in serverGames) {
    final serverSystem = _systemKey(
      server.system.isNotEmpty ? server.system : (systemFilter ?? ''),
    );
    LocalGame? match;
    final candidates = localByKey[serverSystem];
    if (candidates != null) {
      for (final key in _matchKeys(server.title, server.fileName)) {
        final found = candidates[key];
        if (found != null && !usedLocalIds.contains(found.id)) {
          match = found;
          break;
        }
      }
    }
    if (match != null) usedLocalIds.add(match.id);
    entries.add(
      MergedGameEntry(
        system: match?.system ?? server.system,
        title: match?.title ?? server.title,
        server: server,
        local: match,
      ),
    );
  }
  for (final game in locals) {
    if (usedLocalIds.contains(game.id)) continue;
    entries.add(
      MergedGameEntry(system: game.system, title: game.title, local: game),
    );
  }
  return entries;
}

/// Keeps the entries [filter] lets through.
List<MergedGameEntry> filterGamesByOrigin(
  List<MergedGameEntry> entries,
  GameOriginFilter filter,
) => filter == GameOriginFilter.all
    ? entries
    : entries.where((entry) => entry.matches(filter)).toList(growable: false);

/// One system of the merged library.
class MergedGameSystem {
  const MergedGameSystem({
    required this.id,
    required this.name,
    required this.serverCount,
    required this.localCount,
    this.server,
    this.duplicateCount = 0,
  });

  /// Server id when the server has it, otherwise the device system key.
  final String id;
  final String name;
  final int serverCount;
  final int localCount;

  /// The server system, when the server has this system.
  final GameSystem? server;

  /// Games present both on the server and on the device, once the server
  /// list of this system has been compared (see [countDuplicateGames]).
  final int duplicateCount;

  /// Whether the « Tous » count may hold doubles that a comparison with the
  /// server list would remove.
  bool get needsDuplicateCheck => hasServerGames && hasDeviceGames;

  /// This system with [duplicates] games known on both sides.
  MergedGameSystem withDuplicates(int duplicates) => MergedGameSystem(
    id: id,
    name: name,
    serverCount: serverCount,
    localCount: localCount,
    server: server,
    duplicateCount: duplicates,
  );

  bool get hasServerGames => server != null && serverCount > 0;
  bool get hasDeviceGames => localCount > 0;

  /// Number of games shown for [filter]. Under [GameOriginFilter.all] a game
  /// on both sides counts once, as in the system's grid.
  int countFor(GameOriginFilter filter) => switch (filter) {
    GameOriginFilter.all => mergedGameCount(
      serverCount: serverCount,
      localCount: localCount,
      duplicateCount: duplicateCount,
    ),
    GameOriginFilter.server => serverCount,
    GameOriginFilter.device => localCount,
  };

  bool matches(GameOriginFilter filter) => switch (filter) {
    GameOriginFilter.all => true,
    GameOriginFilter.server => server != null,
    GameOriginFilter.device => localCount > 0,
  };

  /// A [GameSystem] for the system card.
  GameSystem toGameSystem(GameOriginFilter filter) => GameSystem(
    id: id,
    name: name,
    core: server?.core ?? id,
    gameCount: countFor(filter),
    // The server's preview panels show server games only.
    previewArtwork: filter == GameOriginFilter.device
        ? null
        : server?.previewArtwork,
  );
}

/// Number of games under « Tous »: each side, minus the games on both.
/// Never below the bigger side, whatever [duplicateCount] says.
int mergedGameCount({
  required int serverCount,
  required int localCount,
  required int duplicateCount,
}) {
  final total = serverCount + localCount - (duplicateCount < 0 ? 0 : duplicateCount);
  final floor = serverCount > localCount ? serverCount : localCount;
  return total < floor ? floor : total;
}

/// Number of games of [system] present both in [serverGames] and on the
/// device, recognized the same way as [mergeGames].
int countDuplicateGames({
  required List<GameSummary> serverGames,
  required List<LocalGame> localGames,
  required String system,
}) => mergeGames(
  serverGames: serverGames,
  localGames: localGames,
  system: system,
).where((entry) => entry.isDuplicate).length;

/// Merges the server systems with the systems of the device games.
///
/// A server system gets the number of device games of the same system; a
/// system that only has device games is added after them, named by
/// [labelFor] (the device system key otherwise).
List<MergedGameSystem> mergeGameSystems({
  required List<GameSystem> serverSystems,
  required List<LocalGame> localGames,
  String Function(String system)? labelFor,
}) {
  final localCounts = <String, int>{};
  final localKeys = <String, String>{};
  for (final game in localGames) {
    final key = _systemKey(game.system);
    if (key.isEmpty) continue;
    localCounts[key] = (localCounts[key] ?? 0) + 1;
    localKeys.putIfAbsent(key, () => game.system);
  }
  final seen = <String>{};
  final systems = <MergedGameSystem>[];
  for (final server in serverSystems) {
    final key = _systemKey(server.id);
    seen.add(key);
    systems.add(
      MergedGameSystem(
        id: server.id,
        name: server.name,
        serverCount: server.gameCount,
        localCount: localCounts[key] ?? 0,
        server: server,
      ),
    );
  }
  final deviceOnly = <MergedGameSystem>[
    for (final entry in localCounts.entries)
      if (!seen.contains(entry.key))
        MergedGameSystem(
          id: localKeys[entry.key]!,
          name: labelFor?.call(localKeys[entry.key]!) ?? localKeys[entry.key]!,
          serverCount: 0,
          localCount: entry.value,
        ),
  ]..sort((a, b) => foldForSearch(a.name).compareTo(foldForSearch(b.name)));
  return [...systems, ...deviceOnly];
}

/// Keeps the systems [filter] lets through.
List<MergedGameSystem> filterSystemsByOrigin(
  List<MergedGameSystem> systems,
  GameOriginFilter filter,
) => systems.where((system) => system.matches(filter)).toList(growable: false);
