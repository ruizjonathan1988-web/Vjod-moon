import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:server_core/server_core.dart';

import '../../util/game_browse_filter.dart';
import '../../util/game_library.dart';
import '../../util/games/game_lists.dart';
import '../../util/games/merged_game_library.dart';
import '../../util/games/romm.dart';
import '../../util/games/romm_service.dart';
import '../services/games/local_game_thumbnails.dart';
import '../services/games/local_games.dart';

enum GameSystemBrowseError { unsupported, loadFailed }

/// Games-scoped state for browsing one retro-game system.
///
/// Focus nodes and responsive layout remain in the screen; API work, prepared
/// search data, debounce timers, selection, and detail caching live here so the
/// widget does not mix rendering with data orchestration.
class GameSystemBrowseViewModel extends ChangeNotifier {
  GameSystemBrowseViewModel({
    required GamesApi? gamesApi,
    required this.libraryId,
    required this.systemId,
    String? systemName,
    Future<List<LocalGame>> Function()? localGames,
    this.originFilter = GameOriginFilter.all,
  }) : _gamesApi = gamesApi,
       _providedSystemName = systemName?.trim(),
       _localGames = localGames ?? _storeLocalGames;

  /// The device games, from [LocalGamesStore]. Never throws, never waits
  /// for the store's first read: the menus start it when the app opens, and
  /// the server's games mustn't wait on it ([load] awaits it only for the
  /// device-only library).
  static Future<List<LocalGame>> _storeLocalGames() async {
    try {
      final store = LocalGamesStore.instance;
      if (!store.loaded) unawaited(store.load().catchError((Object _) {}));
      return store.games;
    } catch (_) {
      return const [];
    }
  }

  static const searchDebounceDuration = Duration(milliseconds: 150);
  // Descriptions should feel immediate while still ignoring a pointer merely
  // crossing a card. Full-screen backdrop work can wait until navigation has
  // clearly settled so normal browsing does not churn blurred backgrounds.
  static const detailDebounceDuration = Duration(milliseconds: 75);
  static const backdropDebounceDuration = Duration(milliseconds: 650);
  static const detailCacheCapacity = 128; // max limit for LRU cache. Semi-arbitrary and tunable if issues arise

  GamesApi? _gamesApi;
  final String libraryId;
  final String systemId;
  final String? _providedSystemName;
  final Future<List<LocalGame>> Function() _localGames;

  /// Tous · Serveur · Appareil.
  GameOriginFilter originFilter;

  /// Every game of the system, server and device merged, by grid id.
  Map<String, MergedGameEntry> entries = const {};
  bool _hasDeviceGames = false;

  bool loading = true;
  GameSystemBrowseError? error;

  /// Le serveur (ou RomM) n'a pas répondu : [games] n'a que les jeux de
  /// l'appareil. L'écran le dit, sinon les autres semblent effacés.
  bool serverMissing = false;

  /// Nouvel essai en cours, la liste déjà là restant à l'écran.
  bool retrying = false;
  String selectedLetter = '';
  String appliedSearchQuery = '';
  String? resolvedSystemName;
  List<GameSummary> games = const [];
  List<GameSummary> visibleGames = const [];
  Map<String, String> displayTitles = const {};
  Map<String, GameBrowseTextIndex> _browseIndexes = const {};
  final Map<String, GameDetail> gameDetails = {};
  final Map<String, Future<GameDetail?>> _detailRequests = {};
  GameSummary? activeGame;
  GameSummary? hudGame;
  GameSummary? backdropGame;
  Timer? _detailDebounce;
  Timer? _backdropDebounce;
  Timer? _searchDebounce;
  bool _disposed = false;

  String get displaySystemName => _providedSystemName?.isNotEmpty == true
      ? _providedSystemName!
      : (resolvedSystemName ??
            (isLocalGamesLibrary(libraryId)
                ? localGameSystemLabel(systemId)
                : systemId));

  /// The merged entry behind a grid game.
  MergedGameEntry? entryFor(String gameId) => entries[gameId];

  /// Some games come from the server and some from the device, so the origin
  /// filter is worth showing.
  bool get hasBothOrigins =>
      entries.values.any((entry) => entry.hasServerVersion) &&
      entries.values.any((entry) => entry.hasDeviceVersion);

  /// The origin badge to draw on [gameId]'s card, null when no badge is
  /// needed (no device game in this system: everything is on the server).
  GameOrigin? badgeOriginFor(String gameId) {
    if (!_hasDeviceGames) return null;
    final entry = entries[gameId];
    if (entry == null) return null;
    return entry.badgeOrigin(originFilter);
  }

  void setOriginFilter(GameOriginFilter filter) {
    if (filter == originFilter) return;
    originFilter = filter;
    _rebuildVisibleGames();
    _notify();
  }

  Future<List<LocalGame>> _deviceGamesOfSystem() async {
    try {
      final all = await _localGames();
      final key = systemId.toLowerCase();
      return [
        for (final game in all)
          if (game.system.toLowerCase() == key) game,
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<void> load() async {
    if (retrying) return;
    // « Réessayer » garde la liste et reste sous la télécommande.
    retrying = serverMissing;
    loading = !retrying;
    error = null;
    _notify();

    if (isLocalGamesLibrary(libraryId)) {
      try {
        await LocalGamesStore.instance.load();
      } catch (_) {}
    }
    if (_gamesApi == null && isRommLibrary(libraryId)) {
      // Ouverte avant que RomM soit branché, ou « Réessayer » après une panne.
      RommStore.forgetMaTvProbe();
      await RommStore.load();
      _gamesApi = gamesApiForLibrary(libraryId);
    }
    final deviceGames = await _deviceGamesOfSystem();
    final localOnly = isLocalGamesLibrary(libraryId);
    final api = localOnly ? null : _gamesApi;
    if (api == null && !localOnly && deviceGames.isEmpty) {
      loading = false;
      retrying = false;
      serverMissing = false;
      error = GameSystemBrowseError.unsupported;
      _notify();
      return;
    }

    try {
      final systemNameFuture =
          api == null || _providedSystemName?.isNotEmpty == true
          ? null
          : _resolveSystemName(api);
      var serverGames = const <GameSummary>[];
      // Une console de RomM, et RomM pas joint du tout.
      var missing = api == null && isRommLibrary(libraryId);
      if (api != null) {
        try {
          serverGames = await GameLists.all(api, libraryId, systemId);
        } catch (exception) {
          // Offline: the device games still play.
          if (deviceGames.isEmpty) rethrow;
          missing = true;
          debugPrint(
            '[GameSystemBrowseViewModel] Server games unavailable, showing '
            'device games: $exception',
          );
        }
      }
      final merged = mergeGames(
        serverGames: serverGames,
        localGames: deviceGames,
        system: systemId,
      );
      entries = {for (final entry in merged) entry.id: entry};
      _hasDeviceGames = merged.any((entry) => entry.hasDeviceVersion);
      final loadedGames = [for (final entry in merged) entry.toSummary()];
      final loadedDisplayTitles = {
        for (final game in loadedGames)
          game.id: gameDisplayTitle(game.title, game.fileName),
      };
      final loadedIndexes = {
        for (final game in loadedGames)
          game.id: GameBrowseTextIndex(
            loadedDisplayTitles[game.id]!,
            alternateText: game.fileName,
          ),
      };
      loadedGames.sort(
        (a, b) => loadedIndexes[a.id]!.sortKey.compareTo(
          loadedIndexes[b.id]!.sortKey,
        ),
      );

      games = loadedGames;
      displayTitles = loadedDisplayTitles;
      _browseIndexes = loadedIndexes;
      resolvedSystemName = systemNameFuture == null
          ? null
          : await systemNameFuture;
      activeGame = null;
      hudGame = null;
      backdropGame = null;
      loading = false;
      retrying = false;
      serverMissing = missing;
      _rebuildVisibleGames();
      _notify();
    } catch (exception) {
      debugPrint(
        '[GameSystemBrowseViewModel] Failed to load games: $exception',
      );
      loading = false;
      retrying = false;
      serverMissing = false;
      error = GameSystemBrowseError.loadFailed;
      _notify();
    }
  }

  void updateSearch(String query) {
    _searchDebounce?.cancel();
    if (query.isEmpty) {
      appliedSearchQuery = '';
      _rebuildVisibleGames();
      _notify();
      return;
    }
    if (appliedSearchQuery.isEmpty && selectedLetter.isNotEmpty) {
      selectedLetter = '';
      _rebuildVisibleGames();
      _notify();
    }
    _searchDebounce = Timer(searchDebounceDuration, () {
      appliedSearchQuery = query;
      _rebuildVisibleGames();
      _notify();
    });
  }

  void selectLetter(String letter) {
    selectedLetter = letter;
    _rebuildVisibleGames();
    _notify();
  }

  void activateGame(
    GameSummary game, {
    required bool showBackdrop,
    required bool loadDetails,
  }) {
    if (activeGame?.id != game.id) {
      activeGame = game;
      _notify();
    }
    _detailDebounce?.cancel();
    _backdropDebounce?.cancel();
    if (loadDetails) {
      _detailDebounce = Timer(detailDebounceDuration, () {
        unawaited(_showHudAfterDetails(game));
      });
    }
    if (showBackdrop) {
      _backdropDebounce = Timer(backdropDebounceDuration, () {
        if (activeGame?.id != game.id) return;
        backdropGame = game;
        _notify();
      });
    }
  }

  void deactivateGame(GameSummary game) {
    if (activeGame?.id != game.id) return;
    clearActiveGame();
  }

  void clearActiveGame() {
    _detailDebounce?.cancel();
    _backdropDebounce?.cancel();
    if (activeGame == null && hudGame == null && backdropGame == null) return;
    activeGame = null;
    hudGame = null;
    backdropGame = null;
    _notify();
  }

  void _rebuildVisibleGames() {
    final queryWords = gameBrowseQueryWords(appliedSearchQuery);
    // Le choix est gardé d'une console à l'autre. Sans les deux provenances, son
    // bouton n'est pas là pour en sortir : il ne cache rien.
    final filter = hasBothOrigins ? originFilter : GameOriginFilter.all;
    visibleGames = games
        .where(
          (game) =>
              (entries[game.id]?.matches(filter) ?? true) &&
              (_browseIndexes[game.id]?.matches(
                queryWords: queryWords,
                letter: selectedLetter,
              ) ??
              true),
        )
        .toList(growable: false);
    final activeId = activeGame?.id;
    if (activeId != null && !visibleGames.any((game) => game.id == activeId)) {
      _detailDebounce?.cancel();
      _backdropDebounce?.cancel();
      activeGame = null;
      hudGame = null;
      backdropGame = null;
    }
  }

  Future<String?> _resolveSystemName(GamesApi api) async {
    try {
      final systems = await api.getSystems(libraryId);
      for (final system in systems) {
        if (system.id.toLowerCase() == systemId.toLowerCase()) {
          return system.name;
        }
      }
    } catch (exception) {
      debugPrint(
        '[GameSystemBrowseViewModel] Failed to resolve system name: '
        '$exception',
      );
    }
    return null;
  }

  Future<void> _showHudAfterDetails(GameSummary game) async {
    await _loadGameDetails(game);
    if (activeGame?.id != game.id) return;
    hudGame = game;
    _notify();
  }

  Future<GameDetail?> _loadGameDetails(GameSummary game) {
    if (isLocalGameId(game.id)) {
      final detail = _deviceGameDetail(game.id);
      if (detail != null) _cacheDetail(detail);
      return Future.value(detail);
    }
    final cached = gameDetails.remove(game.id);
    if (cached != null) {
      // Map preserves insertion order, so reinsert cache hits to maintain LRU.
      gameDetails[game.id] = cached;
      return Future.value(cached);
    }

    final pending = _detailRequests[game.id];
    if (pending != null) return pending;

    final api = _gamesApi;
    if (api == null) return Future.value();

    late final Future<GameDetail?> request;
    request = _fetchGameDetails(api, game).whenComplete(() {
      if (identical(_detailRequests[game.id], request)) {
        _detailRequests.remove(game.id);
      }
    });
    _detailRequests[game.id] = request;
    return request;
  }

  /// What the focused-game header shows for a device game: its gamelist
  /// description, system and size. Nothing is asked of the server.
  GameDetail? _deviceGameDetail(String gameId) {
    final local = entries[gameId]?.local;
    if (local == null) return null;
    final description = local.description?.trim();
    return GameDetail(
      id: local.id,
      title: local.title,
      system: local.system,
      core: entries[gameId]?.server?.core ?? '',
      fileName: local.fileName,
      sizeBytes: local.sizeBytes,
      bios: const [],
      overview: description == null || description.isEmpty
          ? null
          : description,
    );
  }

  void _cacheDetail(GameDetail detail) {
    gameDetails.remove(detail.id);
    gameDetails[detail.id] = detail;
    if (gameDetails.length > detailCacheCapacity) {
      gameDetails.remove(gameDetails.keys.first);
    }
  }

  Future<GameDetail?> _fetchGameDetails(GamesApi api, GameSummary game) async {
    try {
      final detail = await api.getGame(libraryId, game.id);
      if (detail == null) return null;
      gameDetails.remove(game.id);
      gameDetails[game.id] = detail;
      if (gameDetails.length > detailCacheCapacity) {
        gameDetails.remove(gameDetails.keys.first);
      }
      return detail;
    } catch (exception) {
      debugPrint(
        '[GameSystemBrowseViewModel] Failed to load game details: $exception',
      );
      return null;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _detailDebounce?.cancel();
    _backdropDebounce?.cancel();
    _searchDebounce?.cancel();
    super.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }
}
