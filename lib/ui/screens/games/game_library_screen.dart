import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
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
import '../../../util/games/game_lists.dart';
import '../../../util/games/game_ready.dart';
import '../../../util/focus/dpad_keys.dart';
import '../../../util/focus/grid_focus_node_mixin.dart';
import '../../../util/games/game_pc_service.dart';
import '../../../util/games/game_pc_share.dart';
import '../../../util/game_library.dart';
import '../../../util/games/merged_game_library.dart';
import '../../../util/games/romm.dart';
import '../../../util/games/romm_service.dart';
import '../../../preference/preference_constants.dart';
import '../../../util/platform_detection.dart';
import '../../navigation/destinations.dart';
import '../../navigation/route_lifecycle_observer.dart';
import '../../widgets/bottom_nav/bottom_navbar.dart' show bottomNavContentPadding;
import '../../widgets/game/game_system_card.dart';
import '../../widgets/games/arena_card.dart';
import '../../widgets/games/game_cartridge.dart';
import '../../widgets/games/game_origin_filter_bar.dart';
import '../../widgets/games/game_pc_card.dart';
import '../../widgets/games/netplay_card.dart';
import '../../widgets/games/romm_card.dart';
import '../../widgets/games/vjod_console_bar.dart';
import '../../widgets/games/vjod_game_shelves.dart';
import '../../widgets/games/vjod_recent_games.dart';
import '../../widgets/games/vjod_request_shelves.dart';
import '../../widgets/media_card.dart';
import '../../widgets/navigation_layout.dart';
import '../../widgets/vjod/vjod_action_sheet.dart';
import '../../widgets/vjod/vjod_section.dart';
import '../../widgets/vjod/vjod_empty.dart';
import '../../widgets/vjod/vjod_retry.dart';
import '../../widgets/vjod/vjod_widgets.dart';
import '../../../util/games/recent_games.dart';

/// Displays the platforms in a retro-game library. Selecting a platform opens
/// its vertically scrolling, searchable game grid.
class GameLibraryScreen extends StatefulWidget {
  const GameLibraryScreen({
    super.key,
    required this.libraryId,
    this.title,
    this.withMenu = false,
  });

  final String libraryId;
  final String? title;

  /// Avec le menu de VJOD au-dessus, comme les autres rubriques.
  final bool withMenu;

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

  /// Les jeux du serveur n'ont pas répondu.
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
  List<MergedGameSystem> get _systems {
    final family = _shownFamily;
    final console = _shownConsole;
    return [
      for (final m in _showFilter ? filterSystemsByOrigin(_merged, _filter) : _merged)
        if ((family == null || _familyOf(m) == family) &&
            (console == null || _consoleOf(m)?.key == console.key))
          m,
    ];
  }

  /// La console choisie sur la deuxième ligne, null pour toutes.
  String? _console;

  VjodConsole? get _shownConsole =>
      _consoles.where((c) => c.key == _console).firstOrNull;

  /// Un tri est en cours : seules ses consoles se montrent.
  bool get _sorted => _shownFamily != null || _shownConsole != null;

  static VjodConsole? _consoleOf(MergedGameSystem m) =>
      vjodConsoleOfSystem(m.toGameSystem(GameOriginFilter.all));

  /// Les consoles qu'on a dans le groupe choisi. Une seule : rien à trier.
  List<VjodConsole> get _consoles {
    final family = _shownFamily;
    final have = {
      for (final m in _showFilter ? filterSystemsByOrigin(_merged, _filter) : _merged)
        ?_consoleOf(m)?.key,
      if (!_deviceOnly)
        for (final s in _shelves) ?vjodConsoleOfSystem(s.system)?.key,
    };
    final out = [
      for (final c in vjodConsoles)
        if (have.contains(c.key) && (family == null || c.family == family)) c,
    ];
    return out.length < 2 ? const [] : out;
  }

  /// La famille de consoles choisie en haut, null pour « Toutes ».
  GameFamily? _family;

  /// Celle qui compte : une famille partie (jeux retirés) rend « Toutes ».
  GameFamily? get _shownFamily => _families.contains(_family) ? _family : null;

  static GameFamily _familyOf(MergedGameSystem m) =>
      gameFamilyOfSystem(m.toGameSystem(GameOriginFilter.all));

  /// Les familles qu'on a vraiment sous le filtre d'origine, dans l'ordre
  /// des filtres : aucun choix ne mène à une page vide. Une seule :
  /// rien à filtrer.
  List<GameFamily> get _families {
    final have = {
      for (final m in _showFilter ? filterSystemsByOrigin(_merged, _filter) : _merged)
        _familyOf(m),
      if (!_deviceOnly)
        for (final s in _shelves) gameFamilyOfSystem(s.system),
    };
    return have.length < 2
        ? const []
        : [for (final f in GameFamily.values) if (have.contains(f)) f];
  }
  RetroArtworkActivityGate? _retroArtworkActivityGate;
  RetroArtworkTransport? _retroArtworkTransport;
  String? _retroArtworkServerIdentity;
  ModalRoute<dynamic>? _observedRoute;
  bool _routeIsCovered = false;

  @override
  void initState() {
    super.initState();
    unawaited(_initializePreviewArtwork());
    _deviceStore.addListener(_onDeviceGames);
    // The one place device games are scanned again on their own.
    unawaited(_deviceStore.rescanIfStale());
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

  /// « Appareil » : ni les rangées de RomM et du serveur, ni les jeux à leur
  /// demander.
  bool get _deviceOnly => _showFilter && _filter == GameOriginFilter.device;

  /// Les rangées à l'écran.
  List<VjodGameShelf> get _shownShelves {
    if (_deviceOnly) return const [];
    final family = _shownFamily;
    final console = _shownConsole;
    return [
      for (final s in _shelves)
        if ((family == null || gameFamilyOfSystem(s.system) == family) &&
            (console == null || vjodConsoleOfSystem(s.system)?.key == console.key))
          s,
    ];
  }

  /// D'autres rangées arrivent sous celles-ci.
  bool _shelvesLoading = false;

  /// Des consoles n'ont pas répondu.
  bool _shelvesMissing = false;

  /// L'ouverture demande les rangées deux fois (RomM prêt, puis consoles du
  /// serveur lues) : la dernière demande compte.
  int _shelvesTurn = 0;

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
    final turn = ++_shelvesTurn;
    void showSoFar(List<VjodGameShelf> shelves) {
      if (!mounted || turn != _shelvesTurn) return;
      setState(() {
        _shelves = shelves;
        _shelvesLoading = true;
      });
    }

    void showAll(List<VjodGameShelf> shelves, {bool missing = false}) {
      if (!mounted || turn != _shelvesTurn) return;
      setState(() {
        _shelves = shelves;
        _shelvesLoading = false;
        _shelvesMissing = missing;
      });
      VjodRequestShelves.prepare(shelves);
    }

    final sources = _shelfSources;
    final cached = VjodGameShelvesLoader.cached(sources);
    if (cached != null) return showAll(cached);
    showSoFar(_shelves);
    final read = await VjodGameShelvesLoader.load(
      sources,
      onProgress: (shelves) {
        // Une relecture ne retire pas les rangées déjà à l'écran.
        if (shelves.length > _shelves.length) showSoFar(shelves);
      },
    );
    showAll(read.shelves, missing: read.missing);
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
    // Le choix a pu changer dans la console qu'on quitte : c'est le même.
    if (mounted) setState(() => _filter = readGameOriginFilter());
    // Un jeu a pu être préparé, ou effacé dans les réglages.
    _refreshReadyBadges();
  }

  @override
  void dispose() {
    if (_observedRoute != null) routeLifecycleObserver.unsubscribe(this);
    _deviceStore.removeListener(_onDeviceGames);
    GameReady.stopPrefetch(this);
    _retroArtworkTransport?.dispose();
    disposeGridFocusNodes();
    super.dispose();
  }

  Future<void> _load() async {
    // « Réessayer » reste sous la télécommande jusqu'à la réponse.
    setState(() => _loading = true);
    await _loadDeviceGames();
    var games = _localOnly ? null : gamesApiForLibrary(widget.libraryId);
    if (games == null && _romm) {
      // Ouverte avant que RomM soit prêt (juste après le démarrage).
      await RommStore.preload();
      games = gamesApiForLibrary(widget.libraryId);
    }
    if (!mounted) return;
    if (games == null) {
      if (_localOnly || _deviceGames.isNotEmpty) {
        _hasError = false;
        _showSystems(const []);
        return;
      }
      setState(() {
        _loading = false;
        _hasError = true;
      });
      return;
    }

    try {
      final systems = await (_romm
          ? GameLists.systems(games, widget.libraryId)
          : games.getSystems(widget.libraryId));
      if (!mounted) return;
      _hasError = false;
      _showSystems(systems);
    } catch (e) {
      debugPrint('[GameLibraryScreen] Failed to load systems: $e');
      if (!mounted) return;
      // Offline: the device games still play.
      if (_deviceGames.isNotEmpty) _showSystems(const []);
      setState(() {
        _loading = false;
        _hasError = true;
      });
    }
  }

  final LocalGamesStore _deviceStore = LocalGamesStore.instance;

  /// Les jeux de l'appareil, dans leur dernier état connu.
  List<LocalGame> get _deviceGames => _romm ? const [] : _deviceStore.games;

  /// Ceux que l'écran montre.
  List<LocalGame>? _shownDeviceGames;

  /// Le dossier des jeux est relu à l'ouverture : ce qu'il donne de neuf
  /// arrive ici, sans avoir à rouvrir l'écran.
  void _onDeviceGames() {
    if (!mounted || _loading || identical(_deviceGames, _shownDeviceGames)) {
      return;
    }
    _showSystems(_serverSystems ?? const []);
  }

  Future<void> _loadDeviceGames() async {
    if (_romm) return;
    try {
      // Only the device-only library waits for the first read; the server's
      // systems never wait on the device's storage.
      if (_localOnly) {
        await _deviceStore.load();
      } else if (!_deviceStore.loaded) {
        unawaited(_deviceStore.load().catchError((Object _) {}));
      }
    } catch (_) {}
  }

  void _showSystems(List<GameSystem> serverSystems) {
    final local = _shownDeviceGames = _deviceGames;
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
        final serverGames = await GameLists.all(
          games,
          widget.libraryId,
          system.id,
          count: system.server?.gameCount,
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

  /// « Plus » : demander un jeu, et les réglages des jeux.
  Future<void> _more() async {
    final picked = await showVjodActionSheet(
      context,
      title: AppLocalizations.of(context).more,
      actions: [
        const VjodSheetAction('ask', Icons.add_rounded, 'Demander un jeu'),
        if (_deviceGames.isNotEmpty && !_localOnly)
          const VjodSheetAction('device', Icons.smartphone_rounded, 'Jeux de l’appareil'),
        const VjodSheetAction('romm', Icons.dns_outlined, 'Régler RomM'),
        // VJOD : un administrateur règle les jeux du serveur d'ici.
        if (_canSetUpServerGames())
          const VjodSheetAction('server', Icons.settings_outlined, 'Régler les jeux du serveur'),
      ],
    );
    if (!mounted || picked == null) return;
    switch (picked) {
      case 'ask':
        unawaited(context.push(Destinations.gameRequests));
      case 'device':
        unawaited(context.push(Destinations.gamesLibrary(localGamesLibraryId)));
      case 'romm':
        await _openRommSettings();
      case 'server':
        context.navigateTopLevel(Destinations.adminServerGames);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Sous le menu : c'est lui qui dit la place prise par la barre du bas.
    final page = Builder(
      builder: (context) => VjodConsoleBarPage(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(context),
            Expanded(child: _buildBody(context)),
          ],
        ),
      ),
    );
    return Scaffold(
      backgroundColor: AppColorScheme.background,
      body: widget.withMenu
          ? NavigationLayout(
              activeRoute: Destinations.gamesLibrary(widget.libraryId),
              child: Stack(
                fit: StackFit.expand,
                children: [const VjodSectionGlow(VjodSection.jeux), page],
              ),
            )
          : page,
    );
  }

  Widget _header(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 600;
    final isMobile = PlatformDetection.useMobileUi;
    final s = compact || isMobile
        ? 0.8
        : (MediaQuery.sizeOf(context).width / 1280).clamp(0.6, 1.2);
    final menuOnTop =
        widget.withMenu &&
        _prefs.get(UserPreferences.navbarPosition) == NavbarPosition.top;
    final menu = menuOnTop
        ? (PlatformDetection.isTV ? 95.0 : (isMobile ? 60.0 : 80.0))
        : 0.0;
    final left = _side;
    // Avec le menu, on sort par lui. Sans lui, le web ouvre l'écran sans rien
    // derrière : Retour ramène alors à l'Accueil.
    final back =
        !widget.withMenu ||
        (!PlatformDetection.isTV && Navigator.of(context).canPop());
    final families = _families;
    final family = _shownFamily;
    final consoles = _consoles;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            left,
            MediaQuery.paddingOf(context).top + menu + 12,
            left,
            8 * s,
          ),
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 16 * s,
            runSpacing: 10,
            children: [
              if (back) BackButton(color: vjodInk, onPressed: () => context.popOrHome()),
              Text(
                (widget.title ??
                        (_romm
                            ? 'RomM'
                            : (_localOnly && !_gamePc
                                  ? 'Jeux de l\'appareil'
                                  : 'Jeux')))
                    .toUpperCase(),
                style: vjodDisplay(48 * s),
              ),
              if (families.isNotEmpty)
                VjodSegmented(
                  scale: s,
                  options: ['Toutes', for (final f in families) f.label],
                  selected: family == null ? 0 : families.indexOf(family) + 1,
                  onSelect: (i) => _selectFamily(i == 0 ? null : families[i - 1]),
                ),
              // VJOD : la loupe, pour chercher un jeu dans toutes les consoles
              // d'un coup.
              _headerButton('Chercher', Icons.search_rounded, s, () {
                unawaited(context.push(Destinations.gameSearchOf(widget.libraryId)));
              }),
              _headerButton(
                AppLocalizations.of(context).more,
                Icons.more_horiz_rounded,
                s,
                () => unawaited(_more()),
              ),
            ],
          ),
        ),
        if (consoles.isNotEmpty)
          VjodConsoleBar(
            consoles: consoles,
            selected: _shownConsole?.key,
            onSelect: _selectConsole,
            scale: s,
            side: left,
          ),
      ],
    );
  }

  Widget _headerButton(String label, IconData icon, double s, VoidCallback onTap) =>
      VjodFocusable(
        touchTarget: true,
        onTap: onTap,
        builder: (context, focused) => VjodButton(
          label: label,
          icon: icon,
          compact: true,
          ringed: focused,
          scale: s,
          onTap: onTap,
        ),
      );

  void _selectFamily(GameFamily? family) {
    setState(() {
      _family = family;
      _console = null;
    });
    _afterSort();
  }

  /// La même console une deuxième fois : toutes reviennent.
  void _selectConsole(String key) {
    setState(() => _console = _shownConsole?.key == key ? null : key);
    _afterSort();
  }

  void _afterSort() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) cleanupGridFocusNodes(_systems.length);
    });
  }

  /// La marge de côté. Le menu posé à gauche garde sa place.
  double get _side {
    if (MediaQuery.sizeOf(context).width < 600) return 16;
    final side = 48.0 * _prefs.get(UserPreferences.desktopUiScale).scaleFactor;
    final menuOnLeft =
        widget.withMenu &&
        !PlatformDetection.useMobileUi &&
        _prefs.get(UserPreferences.navbarPosition) == NavbarPosition.left;
    return menuOnLeft ? math.max(side, 120.0) : side;
  }

  Widget _buildBody(BuildContext context) {
    final recent = readRecentGames();
    // RomM, l'Arena, le PC de jeu… : là même quand le serveur est lent ou en
    // panne.
    final others =
        _showNetplay ||
        _showArena ||
        _showGamePc ||
        _showRomm ||
        recent.isNotEmpty ||
        _shelves.isNotEmpty ||
        _shelvesMissing;
    final empty = !others && !_shelvesLoading && _merged.isEmpty;
    if (_loading && empty) {
      return const Center(child: CircularProgressIndicator());
    }
    final emptyScale = MediaQuery.sizeOf(context).width < 600
        ? 0.9
        : _prefs.get(UserPreferences.desktopUiScale).scaleFactor;
    if (_hasError && empty) {
      return VjodRetry(
        art: VjodEmptyArt.server,
        title: 'Le serveur ne répond pas',
        message: _romm ? RommStore.failure : 'Tes jeux reviendront dès qu’il sera de nouveau en ligne.',
        onRetry: _load,
        scale: emptyScale,
        autofocus: true,
      );
    }
    if (empty) {
      return VjodEmpty(
        art: VjodEmptyArt.games,
        title: 'Aucun jeu pour l’instant',
        message: _localOnly
            ? 'Ajoute un jeu à cet appareil : il se rangera ici tout seul.'
            : 'Ajoute des jeux sur le serveur ou sur cet appareil : ils se rangeront ici tout seuls.',
        scale: emptyScale,
      );
    }

    if (!_showFilter && !others && !_hasError && _merged.isNotEmpty) {
      return _buildGrid();
    }
    final compact = MediaQuery.sizeOf(context).width < 600;
    final layoutScale = compact
        ? 1.0
        : _prefs.get(UserPreferences.desktopUiScale).scaleFactor;
    final side = _side;
    // Pas de Clip.none ici : le contenu passerait sous l'en-tête.
    return ListView(
      padding: EdgeInsets.only(bottom: bottomNavContentPadding(context, 0)),
      // Une page d'avance de chaque côté : Bas trouve toujours la rangée
      // suivante, sans construire toutes les consoles d'un coup.
      scrollCacheExtent: const ScrollCacheExtent.viewport(1),
      children: [
        if (_hasError)
          _notice(
            _romm
                ? RommStore.failure
                : 'Les jeux du serveur ne répondent pas.',
            _load,
            layoutScale,
            side,
          ),
        if (_showFilter)
          Padding(
            padding: EdgeInsets.fromLTRB(side, 12 * layoutScale, side, 0),
            child: GameOriginFilterBar(
              selected: _filter,
              onChanged: _selectFilter,
            ),
          ),
        if (recent.isNotEmpty && !_sorted)
          VjodRecentGames(
            games: recent,
            scale: layoutScale,
            side: side,
            autofocus: PlatformDetection.isTV,
            onOpen: (g) => context.push(g.route),
          ),
        if (!_sorted) _cards(layoutScale, side),
        for (final (i, shelf) in _shownShelves.indexed)
          VjodGameShelfRow(
            shelf: shelf,
            scale: layoutScale,
            side: side,
            autofocus: PlatformDetection.isTV && i == 0 && recent.isEmpty,
            onOpenGame: _openShelfGame,
            onOpenSystem: _openShelfSystem,
          ),
        if ((_shelvesLoading && !_deviceOnly) || _loading)
          Padding(
            padding: EdgeInsets.symmetric(vertical: 28 * layoutScale),
            child: const Center(child: CircularProgressIndicator()),
          ),
        if (_shelvesMissing && !_deviceOnly && !(_romm && _hasError))
          _notice(
            RommStore.silent || RommStore.refused
                ? RommStore.failure
                : 'Certaines consoles n\'ont pas répondu.',
            _loadShelves,
            layoutScale,
            side,
          ),
        // Le reste vient une fois les rangées toutes là : elles s'ajoutent
        // au-dessus, et le pousseraient sous les yeux.
        if (!_shelvesLoading || _shownShelves.isEmpty) ...[
          // VJOD 5.51 : les jeux populaires qu'on n'a pas, à demander.
          if (_shownShelves.isNotEmpty && !_sorted)
            VjodRequestShelves(shelves: _shelves, scale: layoutScale, side: side),
          if (_systems.isNotEmpty)
            VjodGameRowTitle(
              _shownShelves.isEmpty || _sorted
                  ? 'Consoles'
                  : 'Toutes les consoles',
              scale: layoutScale,
              side: side,
            ),
          _buildGrid(inList: true),
        ],
      ],
    );
  }

  /// Jouer en ligne, l'Arena, RomM et le PC de jeu : deux par ligne, une
  /// seule sur un écran étroit.
  Widget _cards(double scale, double side) {
    final cards = [
      if (_showNetplay) NetplayCard(scale: scale),
      if (_showArena) ArenaCard(libraryId: widget.libraryId, scale: scale),
      if (_showRomm) RommCard(scale: scale),
      // En dernier : il s'efface tout seul quand aucun PC n'est réglé.
      if (_showGamePc) GamePcCard(scale: scale),
    ];
    if (cards.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.fromLTRB(side, 16 * scale, side, 0),
      child: LayoutBuilder(
        builder: (context, box) {
          final gap = 12 * scale;
          final width = box.maxWidth < 640 ? box.maxWidth : (box.maxWidth - gap) / 2;
          return Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [for (final c in cards) SizedBox(width: width, child: c)],
          );
        },
      ),
    );
  }

  /// Une panne, dite sans cacher le reste, avec de quoi réessayer.
  Widget _notice(String text, VoidCallback retry, double scale, double side) =>
      Padding(
        padding: EdgeInsets.fromLTRB(side, 18 * scale, side, 0),
        child: Wrap(
          spacing: 14 * scale,
          runSpacing: 8 * scale,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              text,
              style: TextStyle(
                color: vjodInk.withValues(alpha: 0.7),
                fontSize: 16 * scale,
              ),
            ),
            VjodFocusable(
              onTap: retry,
              builder: (context, focused) => VjodButton(
                label: 'Réessayer',
                compact: true,
                ringed: focused,
                scale: scale,
                onTap: retry,
              ),
            ),
          ],
        ),
      );

  Widget _buildGrid({bool inList = false}) {
    final systems = _systems;
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 600;
        final desktopScale = _prefs
            .get(UserPreferences.desktopUiScale)
            .scaleFactor;
        final layoutScale = compact ? 1.0 : desktopScale;
        final horizontalPadding = _side;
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
            inList ? 32 * layoutScale : bottomNavContentPadding(context, 32 * layoutScale),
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
              autofocus:
                  PlatformDetection.isTV &&
                  index == 0 &&
                  _shownShelves.isEmpty &&
                  (_sorted || readRecentGames().isEmpty),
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
