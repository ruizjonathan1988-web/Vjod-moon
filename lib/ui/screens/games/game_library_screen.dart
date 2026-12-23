import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:server_core/server_core.dart';

import '../../../auth/repositories/user_repository.dart';
import '../../../data/services/games/local_game_thumbnails.dart';
import '../../../data/services/games/local_games.dart';
import '../../../data/services/retro_artwork/retro_artwork_activity_gate.dart';
import '../../../data/services/retro_artwork/retro_artwork_cache.dart';
import '../../../data/services/retro_artwork/retro_artwork_transport.dart';
import '../../../l10n/app_localizations.dart';
import '../../../preference/user_preferences.dart';
import '../../../util/games/external_emulators.dart';
import '../../../util/games/game_ready.dart';
import '../../../util/focus/dpad_keys.dart';
import '../../../util/focus/grid_focus_node_mixin.dart';
import '../../../util/games/game_pc_service.dart';
import '../../../util/games/game_pc_share.dart';
import '../../../util/game_library.dart';
import '../../../util/games/merged_game_library.dart';
import '../../../util/games/romm.dart';
import '../../../util/games/romm_service.dart';
import '../../../util/platform_detection.dart';
import '../../navigation/destinations.dart';
import '../../navigation/route_lifecycle_observer.dart';
import '../../widgets/game/game_system_card.dart';
import '../../widgets/games/arena_card.dart';
import '../../widgets/games/game_origin_filter_bar.dart';
import '../../widgets/games/game_pc_card.dart';
import '../../widgets/games/netplay_card.dart';
import '../../widgets/games/romm_card.dart';
import '../../widgets/games/vjod_game_shelves.dart';
import '../../widgets/games/vjod_request_shelves.dart';
import '../../widgets/media_card.dart';
import '../../widgets/vjod/vjod_widgets.dart';
import '../../../util/games/recent_games.dart';

/// Displays the platforms in a retro-game library. Selecting a platform opens
/// its vertically scrolling, searchable game grid.
class GameLibraryScreen extends StatefulWidget {
  const GameLibraryScreen({super.key, required this.libraryId, this.title});

  final String libraryId;
  final String? title;

  @override
  State<GameLibraryScreen> createState() => _GameLibraryScreenState();
}

class _GameLibraryScreenState extends State<GameLibraryScreen>
    with GridFocusNodeMixin<GameLibraryScreen>, RouteAware {
  final MediaServerClient? _client =
      GetIt.instance.isRegistered<MediaServerClient>()
      ? GetIt.instance<MediaServerClient>()
      : null;
  final UserPreferences _prefs = GetIt.instance<UserPreferences>();

  bool _loading = true;
  bool _hasError = false;

  /// Server systems and device systems, merged.
  List<MergedGameSystem> _merged = const [];
  GameOriginFilter _filter = readGameOriginFilter();

  bool get _localOnly => isLocalGamesLibrary(widget.libraryId);

  /// VJOD : la bibliothèque RomM (ses jeux seuls, sans ceux de l'appareil).
  bool get _romm => isRommLibrary(widget.libraryId);

  /// Both the server and the device have games here, so the filter shows.
  bool get _showFilter =>
      !_localOnly &&
      _merged.any((system) => system.hasServerGames) &&
      _merged.any((system) => system.hasDeviceGames);

  /// The systems on screen.
  List<MergedGameSystem> get _systems => _showFilter
      ? filterSystemsByOrigin(_merged, _filter)
      : _merged;
  RetroArtworkActivityGate? _retroArtworkActivityGate;
  RetroArtworkTransport? _retroArtworkTransport;
  String? _retroArtworkServerIdentity;
  ModalRoute<dynamic>? _observedRoute;
  bool _routeIsCovered = false;

  @override
  void initState() {
    super.initState();
    unawaited(_initializePreviewArtwork());
    // The one place device games are scanned again on their own.
    unawaited(LocalGamesStore.instance.rescanIfStale());
    unawaited(_loadGamePc());
    unawaited(_loadRomm());
    // VJOD 5.49 : les derniers jeux joués dans un émulateur installé se
    // préparent en Wi-Fi, quelques secondes après l'ouverture.
    if (ExternalEmulators.supported) {
      _refreshReadyBadges();
      unawaited(Future<void>.delayed(
        const Duration(seconds: 4),
        () => mounted ? GameReady.prefetchRecents(this) : null,
      ));
    }
    _load();
  }

  /// Pastille « Prêt » sur les jaquettes des jeux déjà sur l'appareil.
  void _refreshReadyBadges() {
    if (!ExternalEmulators.supported) return;
    unawaited(GameReady.scanReady().then((_) {
      if (mounted) setState(() {});
    }));
  }

  /// Le PC de jeu d'un ami est réglé : sa carte se met en tête, sous « Tous ».
  bool _gamePc = GamePcStore.configured;

  Future<void> _loadGamePc() async {
    await GamePcStore.preload();
    // Un ami a pu ajouter ce profil à son PC (par Ma TV).
    if (!GamePcStore.configured) await GamePcShare.pull();
    if (mounted && GamePcStore.configured != _gamePc) {
      setState(() => _gamePc = GamePcStore.configured);
    }
  }

  /// RomM est branché : sa carte se met en tête, sous « Tous ».
  bool _rommReady = RommStore.configured;

  Future<void> _loadRomm() async {
    await RommStore.preload();
    if (!mounted) return;
    if (RommStore.configured != _rommReady) {
      setState(() => _rommReady = RommStore.configured);
    }
    // La bibliothèque RomM s'ouvre avant la lecture des réglages : la
    // relancer une fois RomM prêt.
    if (_romm && _hasError && RommStore.configured) _load();
    unawaited(_loadShelves());
  }

  bool get _showRomm =>
      !_romm &&
      _rommReady &&
      !_shelves.any((r) => isRommLibrary(r.libraryId)) &&
      (!_showFilter || _filter == GameOriginFilter.all);

  /// VJOD 5.45 : les jeux en rangées de jaquettes, comme Films et Séries
  /// (RomM et serveur), au lieu de la seule carte RomM.
  List<VjodGameShelf> _shelves = const [];

  /// Les consoles du serveur, lues une fois par [_load].
  List<GameSystem>? _serverSystems;

  List<VjodGameSource> get _shelfSources {
    final out = <VjodGameSource>[];
    final romm = RommStore.configured ? RommStore.api : null;
    if (romm != null) {
      out.add((libraryId: rommLibraryId, api: romm, systems: null));
    }
    final serverSystems = _serverSystems;
    if (!_romm && !_localOnly && serverSystems != null && serverSystems.isNotEmpty) {
      final server = gamesApiForLibrary(widget.libraryId);
      if (server != null) {
        out.add((libraryId: widget.libraryId, api: server, systems: serverSystems));
      }
    }
    return out;
  }

  Future<void> _loadShelves() async {
    final sources = _shelfSources;
    if (sources.isEmpty) return;
    final cached = VjodGameShelvesLoader.cached(sources);
    if (cached != null) {
      if (mounted) setState(() => _shelves = cached);
      return;
    }
    final shelves = await VjodGameShelvesLoader.load(sources);
    if (mounted) setState(() => _shelves = shelves);
  }

  void _openShelfGame(VjodGameShelf shelf, GameSummary game) {
    context.push(Destinations.gameDetailOf(shelf.libraryId, game.id));
  }

  void _openShelfSystem(VjodGameShelf shelf) {
    context.push(
      Destinations.gameSystemOf(shelf.libraryId, shelf.system.id, systemName: shelf.system.name),
    );
  }

  Future<void> _openRommSettings() async {
    await context.push(Destinations.rommSettings);
    if (mounted) unawaited(_loadRomm());
  }

  /// La carte du PC ne se range sous aucune console : elle n'apparaît que
  /// sous « Tous » (ou sans filtre). VJOD 5.57 : toujours là pour juan et
  /// ava88, même PC pas encore réglé et sur la page RomM.
  /// VJOD 5.57 : « Jouer à deux en ligne » en tête de Jeux (Android, avec
  /// Ma TV), pas sur la seule bibliothèque de l'appareil.
  bool get _showNetplay =>
      !_localOnly &&
      NetplayCard.available &&
      (!_showFilter || _filter == GameOriginFilter.all);

  /// VJOD 5.89 : les tournois entre potes, au même endroit.
  bool get _showArena =>
      !_localOnly &&
      ArenaCard.available &&
      (!_showFilter || _filter == GameOriginFilter.all);

  bool get _showGamePc =>
      gamePcAllowed &&
      (!_showFilter || _filter == GameOriginFilter.all);

  Future<void> _initializePreviewArtwork() async {
    final client = _client;
    if (_localOnly ||
        _romm ||
        client == null ||
        !GetIt.instance.isRegistered<RetroArtworkByteCache>() ||
        !GetIt.instance.isRegistered<RetroArtworkActivityGate>()) {
      // Widget tests and stripped-down embeddings can still use protocol 1.
      return;
    }
    final cache = await GetIt.instance.getAsync<RetroArtworkByteCache>();
    if (!mounted) return;
    final gate = GetIt.instance<RetroArtworkActivityGate>();
    _retroArtworkActivityGate = gate;
    _retroArtworkTransport = RetroArtworkTransport.forServer(
      client: client,
      cache: cache,
      activityGate: gate,
    );
    _retroArtworkServerIdentity = normalizeRetroArtworkServerIdentity(
      client.baseUrl,
    );
    if (mounted && !_routeIsCovered) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route == null || route == _observedRoute) return;
    if (_observedRoute != null) routeLifecycleObserver.unsubscribe(this);
    _observedRoute = route;
    routeLifecycleObserver.subscribe(this, route);
  }

  @override
  void didPushNext() {
    _routeIsCovered = true;
    _retroArtworkTransport?.cancelAll();
  }

  @override
  void didPopNext() {
    _routeIsCovered = false;
    if (mounted) setState(() {});
    // Un jeu a pu être préparé, ou effacé dans les réglages.
    _refreshReadyBadges();
  }

  @override
  void dispose() {
    if (_observedRoute != null) routeLifecycleObserver.unsubscribe(this);
    GameReady.stopPrefetch(this);
    _retroArtworkTransport?.dispose();
    disposeGridFocusNodes();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _hasError = false;
    });
    final deviceGames = await _loadDeviceGames();
    if (!mounted) return;
    final games = _localOnly ? null : gamesApiForLibrary(widget.libraryId);
    if (games == null) {
      if (_localOnly || deviceGames.isNotEmpty) {
        _showSystems(const [], deviceGames);
        return;
      }
      setState(() {
        _loading = false;
        _hasError = true;
      });
      return;
    }

    try {
      final systems = await games.getSystems(widget.libraryId);
      if (!mounted) return;
      _showSystems(systems, deviceGames);
    } catch (e) {
      debugPrint('[GameLibraryScreen] Failed to load systems: $e');
      if (!mounted) return;
      // Offline: the device games still play.
      if (deviceGames.isNotEmpty) {
        _showSystems(const [], deviceGames);
        return;
      }
      setState(() {
        _loading = false;
        _hasError = true;
      });
    }
  }

  Future<List<LocalGame>> _loadDeviceGames() async {
    if (_romm) return const [];
    try {
      final store = LocalGamesStore.instance;
      // Only the device-only library waits for the first read; the server's
      // systems never wait on the device's storage.
      if (_localOnly) {
        await store.load();
      } else if (!store.loaded) {
        unawaited(store.load().catchError((Object _) {}));
      }
      return store.games;
    } catch (_) {
      return const [];
    }
  }

  void _showSystems(List<GameSystem> serverSystems, List<LocalGame> local) {
    final merged = mergeGameSystems(
      serverSystems: serverSystems,
      localGames: local,
      labelFor: localGameSystemLabel,
    );
    setState(() {
      _merged = merged;
      _loading = false;
    });
    _serverSystems = serverSystems;
    unawaited(_loadShelves());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) cleanupGridFocusNodes(_systems.length);
    });
    unawaited(_countDuplicates(local));
  }

  /// Compares the server list of every system that has games on both sides,
  /// so « Tous » counts a game on both sides once. Only those systems are
  /// fetched; a failure keeps the plain sum.
  Future<void> _countDuplicates(List<LocalGame> local) async {
    final games = _localOnly ? null : gamesApiForLibrary(widget.libraryId);
    if (games == null || local.isEmpty) return;
    for (final system in List.of(_merged)) {
      if (!system.needsDuplicateCheck) continue;
      try {
        final serverGames = await games.getGames(
          widget.libraryId,
          system: system.id,
        );
        final duplicates = countDuplicateGames(
          serverGames: serverGames,
          localGames: local,
          system: system.id,
        );
        if (!mounted) return;
        if (duplicates == 0) continue;
        setState(() {
          _merged = [
            for (final s in _merged)
              s.id == system.id ? s.withDuplicates(duplicates) : s,
          ];
        });
      } catch (e) {
        debugPrint('[GameLibraryScreen] Duplicate count failed: $e');
      }
    }
  }

  void _selectFilter(GameOriginFilter filter) {
    if (filter == _filter) return;
    setState(() => _filter = filter);
    saveGameOriginFilter(filter);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) cleanupGridFocusNodes(_systems.length);
    });
  }

  /// Compte administrateur sur un serveur Jellyfin.
  bool _canSetUpServerGames() {
    if (_romm) return false;
    final getIt = GetIt.instance;
    if (!getIt.isRegistered<UserRepository>() ||
        !getIt.isRegistered<MediaServerClient>()) {
      return false;
    }
    final user = getIt<UserRepository>().currentUser;
    return (user?.isAdministrator ?? false) &&
        getIt<MediaServerClient>().serverType == ServerType.jellyfin;
  }

  @override
  Widget build(BuildContext context) {
    final mobile = MediaQuery.sizeOf(context).width < 600;
    return Scaffold(
      backgroundColor: AppColorScheme.background,
      appBar: AppBar(
        // VJOD : même en-tête que Films et Séries (grand titre Anton).
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        toolbarHeight: mobile ? 64 : 84,
        // Web opens a library with go so the address bar stays right, which
        // leaves nothing to pop and takes the back button the bar infers with
        // it. Asking for home instead gives every platform a way out.
        leading: BackButton(onPressed: () => context.popOrHome()),
        title: Text(
          (widget.title ??
                  (_romm
                      ? 'RomM'
                      : (_localOnly && !_gamePc
                            ? 'Jeux de l\'appareil'
                            : 'Jeux')))
              .toUpperCase(),
          style: vjodDisplay(mobile ? 30 : 44),
        ),
        actions: [
          // VJOD : la loupe blanche de Direct, pour chercher un jeu dans
          // toutes les consoles d'un coup.
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: VjodRoundButton(
              size: mobile ? 40 : 48,
              background: Colors.white,
              semanticLabel: 'Chercher un jeu',
              onTap: () => context.push(Destinations.gameSearchOf(widget.libraryId)),
              child: Icon(Icons.search_rounded, color: Colors.black, size: mobile ? 24 : 28),
            ),
          ),
          // VJOD : demander un jeu (SeerrNG), comme on demande un film.
          IconButton(
            tooltip: 'Demander un jeu',
            icon: const Icon(Icons.add_circle_outline),
            onPressed: () => context.push(Destinations.gameRequests),
          ),
          // VJOD : brancher ou régler RomM.
          IconButton(
            tooltip: 'RomM',
            icon: const Icon(Icons.dns_outlined),
            onPressed: _openRommSettings,
          ),
          // VJOD : un administrateur règle les jeux du serveur d'ici.
          if (_canSetUpServerGames())
            IconButton(
              tooltip: 'Jeux du serveur',
              icon: const Icon(Icons.settings_outlined),
              onPressed: () =>
                  context.navigateTopLevel(Destinations.adminServerGames),
            ),
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    final l10n = AppLocalizations.of(context);
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_hasError) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(l10n.failedToLoadLibrary, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton(onPressed: _load, child: Text(l10n.retry)),
            ],
          ),
        ),
      );
    }
    if (_merged.isEmpty && !_showGamePc && !_showRomm && !_showNetplay && _shelves.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(l10n.noItemsFound, textAlign: TextAlign.center),
        ),
      );
    }

    final recent = readRecentGames();
    if (!_showFilter && !_showGamePc && !_showRomm && !_showNetplay && !_showArena && recent.isEmpty && _shelves.isEmpty) {
      return _buildGrid();
    }
    final grid = _buildGrid(inList: true);
    final compact = MediaQuery.sizeOf(context).width < 600;
    final layoutScale = compact
        ? 1.0
        : _prefs.get(UserPreferences.desktopUiScale).scaleFactor;
    final side = compact ? 16.0 : 48.0 * layoutScale;
    // Pas de Clip.none ici : le contenu passerait sous l'en-tête « JEUX ».
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        if (_showFilter)
          Padding(
            padding: EdgeInsets.fromLTRB(side, 12 * layoutScale, side, 0),
            child: GameOriginFilterBar(
              selected: _filter,
              onChanged: _selectFilter,
            ),
          ),
        if (_showNetplay)
          Padding(
            padding: EdgeInsets.fromLTRB(side, 14 * layoutScale, side, 0),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: 520 * layoutScale),
              child: NetplayCard(scale: layoutScale),
            ),
          ),
        if (_showArena)
          Padding(
            padding: EdgeInsets.fromLTRB(side, 14 * layoutScale, side, 0),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: 520 * layoutScale),
              child: ArenaCard(libraryId: widget.libraryId, scale: layoutScale),
            ),
          ),
        if (_showGamePc)
          Padding(
            padding: EdgeInsets.fromLTRB(side, 14 * layoutScale, side, 0),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: 520 * layoutScale),
              child: GamePcCard(scale: layoutScale),
            ),
          ),
        if (_showRomm)
          Padding(
            padding: EdgeInsets.fromLTRB(side, 14 * layoutScale, side, 0),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: 520 * layoutScale),
              child: RommCard(scale: layoutScale),
            ),
          ),
        if (recent.isNotEmpty) ...[
          Padding(
            padding: EdgeInsets.fromLTRB(side, 22 * layoutScale, side, 10 * layoutScale),
            child: Text('REPRENDRE UNE PARTIE', style: vjodDisplay(24 * layoutScale)),
          ),
          SizedBox(
            height: 64 * layoutScale,
            child: ListView(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              padding: EdgeInsets.symmetric(horizontal: side),
              children: [
                for (final g in recent)
                  Padding(
                    padding: EdgeInsets.only(right: 12 * layoutScale),
                    child: VjodFocusable(
                      onTap: () => context.push(g.route),
                      builder: (context, focused) => AnimatedContainer(
                        duration: const Duration(milliseconds: 120),
                        padding: EdgeInsets.symmetric(horizontal: 18 * layoutScale, vertical: 8 * layoutScale),
                        decoration: BoxDecoration(
                          color: focused ? vjodInk : vjodButton,
                          borderRadius: BorderRadius.circular(10 * layoutScale),
                          boxShadow: vjodFocusRing(layoutScale, on: focused),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              g.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: focused ? vjodPage : vjodInk,
                                fontSize: 17 * layoutScale,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (g.system.isNotEmpty)
                              Text(
                                g.system.toUpperCase(),
                                style: TextStyle(
                                  color: (focused ? vjodPage : vjodInk).withValues(alpha: 0.6),
                                  fontSize: 12 * layoutScale,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
        if (_shelves.isNotEmpty)
          VjodGameShelves(
            shelves: _shelves,
            scale: layoutScale,
            side: side,
            autofocusFirst: PlatformDetection.isTV,
            onOpenGame: _openShelfGame,
            onOpenSystem: _openShelfSystem,
          ),
        // VJOD 5.51 : les jeux populaires qu'on n'a pas, à demander.
        if (_shelves.isNotEmpty)
          VjodRequestShelves(shelves: _shelves, scale: layoutScale, side: side),
        if (_systems.isNotEmpty)
          Padding(
            padding: EdgeInsets.fromLTRB(side, 22 * layoutScale, side, 0),
            child: Text(
              _shelves.isEmpty ? 'CONSOLES' : 'TOUTES LES CONSOLES',
              style: vjodDisplay(24 * layoutScale),
            ),
          ),
        grid,
      ],
    );
  }

  Widget _buildGrid({bool inList = false}) {
    final systems = _systems;
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 600;
        final desktopScale = _prefs
            .get(UserPreferences.desktopUiScale)
            .scaleFactor;
        final layoutScale = compact ? 1.0 : desktopScale;
        final horizontalPadding = compact ? 16.0 : 48.0 * layoutScale;
        final isNeon = ThemeRegistry.active.id == ThemeRegistry.neonPulseId;
        final focusColor = isNeon
            ? ThemeRegistry.active.borders.focusBorder.color
            : Color(_prefs.get(UserPreferences.focusColor).colorValue);
        final cardFocusExpansion = _prefs.get(
          UserPreferences.cardFocusExpansion,
        );
        final textScale = MediaQuery.textScalerOf(context).scale(1);
        final minimumCardHeight = (compact ? 116.0 : 126.0) * layoutScale;
        // Theme fonts can have line heights substantially above their nominal
        // size. Reserve enough growth for a two-line title and count rather
        // than relying on a font-specific multiplier.
        final cardHeight = minimumCardHeight + math.max(0, textScale - 1) * 96;
        final maximumCardWidth = (compact ? 360.0 : 320.0) * layoutScale;
        final isMobile = compact || PlatformDetection.useMobileUi;
        final expansionHeadroom = (cardFocusExpansion && !isMobile)
            ? (cardHeight * (MediaCard.focusScale - 1.0)) / 2.0
            : 0.0;
        final topPadding = (20 * layoutScale) + expansionHeadroom;
        final spacing = (cardFocusExpansion && !isMobile)
            ? MediaCard.focusGap(maximumCardWidth, minimum: 18 * layoutScale)
            : (18 * layoutScale);
        final availableWidth = constraints.maxWidth - horizontalPadding * 2;
        final crossAxisCount =
            ((availableWidth + spacing) / (maximumCardWidth + spacing))
                .ceil()
                .clamp(1, 20);
        return GridView.builder(
          shrinkWrap: inList,
          physics: inList ? const NeverScrollableScrollPhysics() : null,
          padding: EdgeInsets.fromLTRB(
            horizontalPadding,
            topPadding,
            horizontalPadding,
            32 * layoutScale,
          ),
          clipBehavior: Clip.none,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: crossAxisCount,
            mainAxisExtent: cardHeight,
            mainAxisSpacing: spacing,
            crossAxisSpacing: spacing,
          ),
          itemCount: systems.length,
          itemBuilder: (context, index) {
            final merged = systems[index];
            final system = merged.toGameSystem(
              _showFilter ? _filter : GameOriginFilter.all,
            );
            // Device-only systems have no server artwork.
            final serverArt = !_routeIsCovered && merged.server != null;
            return GameSystemCard(
              key: ValueKey('game-system-${merged.id}'),
              system: system,
              gameCount: system.gameCount,
              retroArtworkTransport: serverArt ? _retroArtworkTransport : null,
              retroArtworkActivityGate: serverArt
                  ? _retroArtworkActivityGate
                  : null,
              libraryId: widget.libraryId,
              serverIdentity: _retroArtworkServerIdentity,
              autofocus: PlatformDetection.isTV && index == 0 && _shelves.isEmpty,
              focusNode: getGridItemFocusNode(index, prefix: 'game_system'),
              focusColor: focusColor,
              cardFocusExpansion: cardFocusExpansion,
              suppressFocusGlow: isNeon,
              onKeyEvent: (_, event) {
                if (event.isActionable && event.logicalKey.isRightKey) {
                  final isLastColumn =
                      (index % crossAxisCount) == crossAxisCount - 1;
                  final isLastItem = index == systems.length - 1;
                  if (isLastColumn || isLastItem) {
                    return KeyEventResult.handled;
                  }
                }
                return KeyEventResult.ignored;
              },
              onTap: () => context.push(
                Destinations.gameSystemOf(
                  widget.libraryId,
                  system.id,
                  systemName: system.name,
                ),
              ),
            );
          },
        );
      },
    );
  }
}
