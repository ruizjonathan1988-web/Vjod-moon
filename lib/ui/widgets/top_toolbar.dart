import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart' show PreferenceStore;
import 'package:moonfin_design/moonfin_design.dart';
import 'package:server_core/server_core.dart';

import '../screens/browse/vjod_library_page.dart';
import '../../data/services/vjod/ma_tv.dart';
import '../../data/services/vjod/simple_mode.dart';
import '../../auth/repositories/session_repository.dart';
import '../../util/pin_code_util.dart';
import 'pin_entry_dialog.dart';
import '../../l10n/app_localizations.dart';
import '../../auth/repositories/user_repository.dart';
import '../../data/models/aggregated_library.dart';
import '../../data/services/games/local_games.dart';
import '../../data/repositories/multi_server_repository.dart';
import '../../data/repositories/seerr_repository.dart';
import '../../data/services/row_data_source.dart';
import '../../data/services/seerr/my_requests.dart';
import '../../data/services/seerr/seerr_page_cache.dart';
import '../../data/repositories/user_views_repository.dart';
import '../../data/services/achievements_service.dart';
import '../../data/services/library_scope_service.dart';
import '../../data/services/plugin_sync_service.dart';
import '../../preference/preference_constants.dart';
import '../../data/services/sport/sport_hub.dart';
import '../../preference/seerr_preferences.dart';
import '../../preference/user_preferences.dart';
import '../../util/audio_artwork_url.dart';
import '../../util/clock_format.dart';
import '../../util/games/merged_game_library.dart' show localGamesLibraryId;
import '../../util/game_library.dart';
import '../../util/secondary_library.dart';
import '../../util/live_tv_library.dart';
import '../../util/overlay_color_palette.dart';
import '../../util/platform_detection.dart';
import '../../util/vjod_text.dart';
import '../navigation/destinations.dart';
import '../navigation/home_refresh_bus.dart';
import '../navigation/route_lifecycle_observer.dart';
import 'downloads_nav_slot.dart';
import 'friends_nav_slot.dart';
import 'expandable_icon_button.dart';
import 'marquee_text.dart';
import 'overlay_sheet.dart';
import '../layout/screen_form.dart';
import 'navigation_layout.dart';
import 'settings/settings_panel.dart';
import '../screens/downloads/downloads_panel.dart';
import '../screens/settings/settings_side_panel.dart';
import '../screens/syncplay/syncplay_screen.dart';
import 'seerr_icons.dart';
import 'server_messages_dialog.dart';
import 'server_messages_nav_slot.dart';
import 'shuffle_overlay.dart';
import '../screens/tonight/tonight_screen.dart';
import '../../data/services/vjod/aura/aura_service.dart';
import 'vjod/aura_drawer.dart';
import 'user_menu_dialog.dart';

import 'offline_aware_image.dart';
import 'paced_network_image.dart';
import 'package:playback_core/playback_core.dart';
import '../../data/models/aggregated_item.dart';
import '../../data/services/media_server_client_factory.dart';
import '../../util/focus/dpad_keys.dart';
import '../../util/focus/input_mode_tracker.dart';
import '../navigation/app_router.dart';
import 'adaptive/sf_symbol.dart';
import 'vjod/vjod_page.dart' show vjodExplorerShelfRoute, vjodFavoritesName, vjodPagesDrawn;
import 'vjod/vjod_widgets.dart';
import 'vjod/vjod_phone_tabs.dart';
import 'vjod/vjod_section.dart';
import '../../util/vjod_light.dart';
import '../../util/while_seen.dart';

const _kToolbarHeightTV = 95.0;
const _kToolbarHeightDesktop = 80.0;
const _kToolbarHeightMobile = 60.0;
const _kOverscanH = 48.0;
const _kOverscanV = 27.0;
const _kNavbarBackdrop = Color(0x1AFFFFFF);
const _kAvatarSize = 40.0;
const _kPillRadius = 36.0;
const _kButtonSpacing = 12.0;
const _kButtonSpacingMobile = 8.0;
const _kButtonSpacingTV = 2.0;
const _kMusicBarTitleMaxWidth = 280.0;

class TopToolbar extends StatefulWidget {
  final String? activeRoute;
  final bool showBackButton;
  final FocusNode? contentFocusNode;

  /// True while focus is inside the toolbar, so screens can avoid stealing its
  /// d-pad keys. Mirrors [LeftSidebar.isFocusedNotifier].
  static final ValueNotifier<bool> isFocusedNotifier = ValueNotifier<bool>(
    false,
  );

  const TopToolbar({
    super.key,
    this.activeRoute,
    this.showBackButton = false,
    this.contentFocusNode,
  });

  /// Extra height the embedded music bar adds to the toolbar when audio is
  /// playing, or 0 when it is not. Single source of truth so the toolbar's own
  /// layout and the content inset stay in sync.
  static double musicBarExtraHeight() {
    final manager = GetIt.instance<PlaybackManager>();
    final item = manager.queueService.currentItem;
    final isMusic = item is AggregatedItem && item.isAudioLike;
    if (!isMusic) return 0.0;
    return PlatformDetection.useLeanbackUi ? 64.0 : 54.0;
  }

  /// Base height of the toolbar for the current platform (excluding music bar).
  static double baseHeightFor(BuildContext context) {
    return PlatformDetection.useLeanbackUi
        ? _kToolbarHeightTV
        : PlatformDetection.useMobileUi
        ? _kToolbarHeightMobile
        : _kToolbarHeightDesktop;
  }

  /// Total laid-out height of the toolbar for the current platform.
  /// The tabs VJOD moves to the bottom bar on a narrow screen, published by
  /// the toolbar for the layout to draw.
  static final vjodBottomTabs = ValueNotifier<List<VjodNavItem>>(const []);

  /// How many of the viewer's requests are still on their way, for the
  /// counter on the En route tab.
  static final vjodEnRouteCount = ValueNotifier<int>(0);

  /// Whether VJOD's tabs go to the bottom: its look, on a phone-narrow screen.
  static bool vjodNarrow(BuildContext context) =>
      (ThemeRegistry.active.id == ThemeRegistry.vjodId ||
          ThemeRegistry.active.id == ThemeRegistry.ecrinId) &&
      PlatformDetection.useMobileUi &&
      MediaQuery.sizeOf(context).width < 600;

  static double heightFor(BuildContext context) {
    return baseHeightFor(context) + musicBarExtraHeight();
  }

  @override
  State<TopToolbar> createState() => _TopToolbarState();
}

class _TopToolbarState extends State<TopToolbar> with RouteAware {
  final _userRepo = GetIt.instance<UserRepository>();
  final _prefs = GetIt.instance<UserPreferences>();
  final _viewsRepo = GetIt.instance<UserViewsRepository>();

  final _avatarFocus = FocusNode();
  final _homeFocus = FocusNode(debugLabel: 'TopToolbarHome');

  /// L'onglet ouvert, quand ce n'est pas l'Accueil (barre de VJOD).
  final _openTabFocus = FocusNode(debugLabel: 'TopToolbarOpenTab');
  final _settingsFocus = FocusNode(debugLabel: 'TopToolbarSettings');
  final _serverMessagesFocus = FocusNode(
    debugLabel: 'TopToolbarServerMessages',
  );
  final _friendsFocus = FocusNode(debugLabel: 'TopToolbarFriends');
  final _inlineLibrariesTriggerFocus = FocusNode(
    debugLabel: 'TopToolbarInlineLibrariesTrigger',
  );
  final _toolbarScopeNode = FocusNode(
    debugLabel: 'TopToolbarScope',
    canRequestFocus: false,
    skipTraversal: true,
  );
  final _musicBarFocusNode = FocusNode(debugLabel: 'TopMusicBar');
  late final VoidCallback _focusNavbarCallback;
  late final VoidCallback _focusAvatarCallback;
  VoidCallback? _previousFocusNavbarCallback;
  VoidCallback? _previousFocusAvatarCallback;
  FocusNode? _previousFocus;
  // Tracked per instance so only the toolbar that actually held focus
  // clears the shared isFocusedNotifier on dispose.
  bool _toolbarHadFocus = false;
  bool _friendsAvailable = FriendsNavSlot.isAvailable();
  List<AggregatedLibrary> _libraries = [];

  /// The multi-server switch as [_libraries] were read, null until they are.
  bool? _librariesMultiServer;

  /// The server answers with live TV channels even though no Live TV library
  /// shows among the user's views (hidden from My media, or a library scope).
  bool _serverHasChannels = false;
  Timer? _clockTimer;
  Timer? _librariesReloadDebounce;
  late final ValueNotifier<String> _currentTime;
  StreamSubscription? _userSub;
  String? _userImageUrl;
  StreamSubscription? _playSub;
  StreamSubscription? _queueSub;

  @override
  void initState() {
    super.initState();
    _currentTime = ValueNotifier<String>('');
    TopToolbar.vjodEnRouteCount.addListener(_onEnRouteCount);
    unawaited(_refreshEnRouteCount());
    _whileSeen.every(
      // VJOD 5.9: every 45 s (was 2 min), so the badge keeps up; every 5 min
      // on a small device (5.11).
      VjodLight.enRouteBadgeInterval(VjodLight.on),
      _refreshEnRouteCount,
    );
    // Guarded so a stale registration from a torn-down toolbar is a safe
    // no-op instead of focusing a disposed node.
    _focusNavbarCallback = () {
      if (!mounted) return;
      final target = _openTabNode ?? _homeFocus;
      if (target.context == null) return;
      target.requestFocus();
    };
    _focusAvatarCallback = () {
      if (!mounted || _avatarFocus.context == null) return;
      _avatarFocus.requestFocus();
    };
    _previousFocusNavbarCallback = NavigationLayout.focusNavbarNotifier.value;
    _previousFocusAvatarCallback =
        NavigationLayout.focusNavbarAvatarNotifier.value;
    NavigationLayout.focusNavbarNotifier.value = _focusNavbarCallback;
    NavigationLayout.focusNavbarAvatarNotifier.value = _focusAvatarCallback;
    NavigationLayout.chromeFocusRoots.add(_toolbarScopeNode);
    _avatarFocus.addListener(_onAvatarFocusChanged);
    FocusManager.instance.addListener(_trackPreviousFocus);
    _updateClock();
    _clockTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _updateClock(),
    );
    _loadUserImage();
    _userSub = _userRepo.currentUserStream.listen((_) => _loadUserImage());
    _prefs.addListener(_onPrefsChanged);
    unawaited(syncSimpleModeFromServer());
    unawaited(syncAuraModeFromServer());
    _viewsRepo.addListener(_onUserViewsChanged);
    GetIt.instance<PluginSyncService>().addListener(_onPrefsChanged);
    if (GetIt.instance.isRegistered<AchievementsService>()) {
      GetIt.instance<AchievementsService>().addListener(_onAchievementsChanged);
    }
    _loadLibraries();
    // VJOD: device games add a « Jeux » entry when the server has none.
    LocalGamesStore.instance.addListener(_onLocalGamesChanged);
    unawaited(LocalGamesStore.instance.load());
    final manager = GetIt.instance<PlaybackManager>();
    _playSub = manager.state.playingStream.listen((_) {
      if (mounted) setState(() {});
    });
    _queueSub = manager.queueService.queueChangedStream.listen((_) {
      if (mounted) setState(() {});
    });
  }

  ModalRoute<dynamic>? _observedRoute;

  /// What this bar reads again by itself. Every tab visited keeps its own bar
  /// alive under the next ones, and under the film played from there: only
  /// the one on screen has any reason to ask.
  final _whileSeen = WhileSeen();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _whileSeen.follow(context);
    final route = ModalRoute.of(context);
    if (route == null || route == _observedRoute) return;
    if (_observedRoute != null) {
      routeLifecycleObserver.unsubscribe(this);
    }
    _observedRoute = route;
    routeLifecycleObserver.subscribe(this, route);
  }

  @override
  void didPopNext() {
    // Our route is current again. An out of order route teardown can leave
    // the focus bridge pointing at a torn-down chrome instance, so re-assert
    // that it targets this live one.
    NavigationLayout.focusNavbarNotifier.value = _focusNavbarCallback;
    NavigationLayout.focusNavbarAvatarNotifier.value = _focusAvatarCallback;
    // VJOD 5.43 : la barre du bas reprend les onglets de cet écran.
    if (mounted) setState(() {});
  }

  /// La barre qui a publié les onglets du bas (VJOD 5.43).
  static _TopToolbarState? _bottomTabsPublisher;

  /// Ce que « Plus » ouvre, tel qu'au dernier dessin : la barre du bas garde
  /// le même bouton quand un onglet arrive derrière lui.
  List<VjodNavItem> _moreTabs = const [];

  bool get _isCurrentRoute => ModalRoute.of(context)?.isCurrent ?? true;

  void _onEnRouteCount() {
    if (mounted) setState(() {});
  }

  /// Counts the requests that haven't come through yet.
  Future<void> _refreshEnRouteCount() async {
    try {
      if (_kidsMode || !GetIt.instance<PluginSyncService>().seerrAvailable) {
        return;
      }
      final repo = await GetIt.instance.getAsync<SeerrRepository>();
      await repo.ensureInitialized();
      if (!repo.isAvailable) return;
      final user = await repo.getCurrentUser();
      final response = await repo.getRequests(
        requestedBy: user.id,
        sort: 'modified',
        limit: 50,
      );
      final now = DateTime.now();
      var entries = myRequestEntries(
        response.results,
        now: now,
        limit: 30,
      );
      // VJOD 5.9: as in En route, a title the library already holds has
      // arrived, whatever Seerr still says: it no longer counts.
      final candidates = [
        for (final e in libraryCandidates(entries))
          if (e.media.tmdbId != null) e,
      ];
      if (candidates.isNotEmpty) {
        final client = GetIt.instance<MediaServerClient>();
        final inLibrary = await RowDataSource(client).loadLibraryTmdbKeys(
          client.baseUrl,
          [
            for (final e in candidates)
              (
                mediaType: e.request.type == 'tv' ? 'tv' : 'movie',
                tmdbId: e.media.tmdbId!,
              ),
          ],
        );
        entries = promoteInLibrary(entries, inLibrary, now: now);
        SeerrPageCache.libraryHolds(inLibrary);
      }
      final waiting = entries
          .where(
            (e) =>
                e.state == MyRequestState.downloading ||
                e.state == MyRequestState.approved ||
                e.state == MyRequestState.pending,
          )
          .length;
      TopToolbar.vjodEnRouteCount.value = waiting;
    } catch (e) {
      debugPrint('[Toolbar] En route count failed: $e');
    }
  }

  void _onLocalGamesChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    if (identical(_bottomTabsPublisher, this)) _bottomTabsPublisher = null;
    LocalGamesStore.instance.removeListener(_onLocalGamesChanged);
    _whileSeen.dispose();
    TopToolbar.vjodEnRouteCount.removeListener(_onEnRouteCount);
    if (_observedRoute != null) {
      routeLifecycleObserver.unsubscribe(this);
      _observedRoute = null;
    }
    if (identical(
      NavigationLayout.focusNavbarNotifier.value,
      _focusNavbarCallback,
    )) {
      NavigationLayout.focusNavbarNotifier.value = _previousFocusNavbarCallback;
    }
    if (identical(
      NavigationLayout.focusNavbarAvatarNotifier.value,
      _focusAvatarCallback,
    )) {
      NavigationLayout.focusNavbarAvatarNotifier.value =
          _previousFocusAvatarCallback;
    }
    _clockTimer?.cancel();
    _librariesReloadDebounce?.cancel();
    // Only clear the shared flag if this instance held focus, so a torn-down
    // route's toolbar can't wipe the state of the one the user is on.
    if (_toolbarHadFocus) {
      TopToolbar.isFocusedNotifier.value = false;
    }
    NavigationLayout.chromeFocusRoots.remove(_toolbarScopeNode);
    _avatarFocus.removeListener(_onAvatarFocusChanged);
    FocusManager.instance.removeListener(_trackPreviousFocus);
    _toolbarScopeNode.dispose();
    _avatarFocus.dispose();
    _homeFocus.dispose();
    _openTabFocus.dispose();
    _settingsFocus.dispose();
    _serverMessagesFocus.dispose();
    _friendsFocus.dispose();
    _inlineLibrariesTriggerFocus.dispose();
    _musicBarFocusNode.dispose();
    _userSub?.cancel();
    try {
      _viewsRepo.removeListener(_onUserViewsChanged);
    } catch (_) {}
    try {
      GetIt.instance<PluginSyncService>().removeListener(_onPrefsChanged);
    } catch (_) {}
    try {
      GetIt.instance<AchievementsService>().removeListener(
        _onAchievementsChanged,
      );
    } catch (_) {}
    _prefs.removeListener(_onPrefsChanged);
    _currentTime.dispose();
    _playSub?.cancel();
    _queueSub?.cancel();
    super.dispose();
  }

  Color _overlayColor() {
    return OverlayColorPalette.resolveColor(
      _prefs.get(UserPreferences.navbarColor),
    );
  }

  double _overlayOpacity() {
    return _prefs.get(UserPreferences.navbarOpacity) / 100.0;
  }

  Color _toolbarSurfaceColor() {
    if (ThemeRegistry.active.transparentNavbarSurface) {
      return Colors.transparent;
    }
    return _overlayColor().withValues(alpha: _overlayOpacity());
  }

  void _onPrefsChanged() {
    if (!mounted) return;
    _updateClock();
    // Only the multi-server switch changes where the libraries come from.
    if (_prefs.get(UserPreferences.enableMultiServerLibraries) !=
        _librariesMultiServer) {
      _scheduleLibrariesReload();
    }
    setState(() {});
  }

  void _onUserViewsChanged() {
    if (!mounted) return;
    _scheduleLibrariesReload();
  }

  /// The service also notifies on every badge refresh, which the slot redraws
  /// by itself, so the bar only rebuilds when the button comes or goes.
  void _onAchievementsChanged() {
    final available = FriendsNavSlot.isAvailable();
    if (!mounted || available == _friendsAvailable) return;
    setState(() => _friendsAvailable = available);
  }

  // Collapses a burst of change notifications, like the settings sync
  // applying a whole profile, into a single library reload.
  void _scheduleLibrariesReload() {
    _librariesReloadDebounce?.cancel();
    _librariesReloadDebounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) _whileSeen.run(_loadLibraries);
    });
  }

  void _onAvatarFocusChanged() {
    if (!mounted) return;
    setState(() {});
  }

  void _updateClock() {
    final newTime = formatClockTime(
      DateTime.now(),
      use24Hour: _prefs.get(UserPreferences.use24HourClock),
    );
    if (mounted && _currentTime.value != newTime) {
      _currentTime.value = newTime;
    }
  }

  void _loadUserImage() {
    final user = _userRepo.currentUser;
    if (user == null) {
      setState(() => _userImageUrl = null);
      return;
    }
    try {
      final client = GetIt.instance<MediaServerClient>();
      setState(() => _userImageUrl = client.imageApi.getUserImageUrl(user.id));
    } catch (_) {
      setState(() => _userImageUrl = null);
    }
  }

  Future<void> _loadLibraries() async {
    try {
      final useMultiServer = _prefs.get(
        UserPreferences.enableMultiServerLibraries,
      );
      final libs = useMultiServer
          ? await GetIt.instance<MultiServerRepository>()
                .getAggregatedLibraries()
          : await _viewsRepo.getUserViews();
      _librariesMultiServer = useMultiServer;

      unawaited(GetIt.instance<GameLibraryRegistry>().refresh());

      final filtered = useMultiServer
          ? await GetIt.instance<LibraryScopeService>().withoutHiddenLibraries(
              libs,
            )
          : libs;

      if (mounted && !_librariesEqual(_libraries, filtered)) {
        setState(() => _libraries = filtered);
      }
      if (!filtered.any(isLiveTvLibrary)) unawaited(_probeServerChannels());
    } catch (_) {}
  }

  /// A hidden Live TV library must not send the TV tab back to the external
  /// player's lists: ask the server for a single channel instead.
  Future<void> _probeServerChannels() async {
    try {
      final client = GetIt.instance<MediaServerClient>();
      final response = await client.liveTvApi.getChannels(
        limit: 1,
        enableTotalRecordCount: false,
        userId: client.userId,
      );
      final has = ((response['Items'] as List?) ?? const []).isNotEmpty;
      if (mounted && has != _serverHasChannels) {
        setState(() => _serverHasChannels = has);
      }
    } catch (_) {}
  }

  bool _librariesEqual(List<AggregatedLibrary> a, List<AggregatedLibrary> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id) return false;
    }
    return true;
  }

  /// The server offers live TV of its own (a tuner, the Xtream plugin).
  /// Kids Mode sends /live-tv back to home, so there it counts as none.
  bool get _jellyfinLiveTv =>
      !_kidsMode && (_serverHasChannels || _libraries.any(isLiveTvLibrary));

  /// Where the TV tab goes: Jellyfin's guide when the server has live TV,
  /// the external player's lists otherwise.
  String get _tvRoute => _kidsMode && MaTvClient().isConfigured
      ? Destinations.kidsTv
      : (_jellyfinLiveTv || (!_kidsMode && MaTvClient().isConfigured))
      ? Destinations.liveTvGuide
      : Destinations.tv;

  /// VJOD 5.33 : « Direct » remplace TV et Replay quand Ma TV est reliée
  /// (pas en mode enfant ni en mode simple, qui gardent leur TV).
  bool get _directOn => !_kidsMode && !_simple && MaTvClient().isConfigured;

  bool get _isDirectActive =>
      _isActive(Destinations.direct) || _isTvActive || _isActive(Destinations.replay);

  bool get _isTvActive =>
      _isActive(Destinations.tv) ||
      _isActive(Destinations.kidsTv) ||
      _isActive(Destinations.liveTv) ||
      _isActive(Destinations.liveTvGuide);

  // Kids Mode sends /live-tv back to home, so the guide button would only be a
  // dead end.
  bool get _showLiveTvButton =>
      !_kidsMode &&
      _prefs.get(UserPreferences.showLiveTvButton) &&
      _libraries.any(isLiveTvLibrary);

  List<AggregatedLibrary> get _navLibraries =>
      librariesForNav(_libraries, _showLiveTvButton, hideLiveTv: _kidsMode);

  bool get _kidsMode => _prefs.get(UserPreferences.kidsModeEnabled);
  bool get _simple => _prefs.get(UserPreferences.vjodSimpleMode);

  void _trackPreviousFocus() {
    final primary = FocusManager.instance.primaryFocus;
    if (primary == null) return;
    if (primary.skipTraversal) return;
    if (_isInsideToolbar(primary)) return;
    _previousFocus = primary;
  }

  /// Le point d'arrêt de l'onglet ouvert, s'il est dessiné.
  FocusNode? get _openTabNode =>
      (_openTabFocus.context?.mounted ?? false) && _isLaidOutFocusNode(_openTabFocus)
      ? _openTabFocus
      : null;

  /// La touche haut, depuis la page, prend ce qui est juste au-dessus :
  /// « Accueil » le plus souvent. On arrive plutôt sur l'onglet ouvert, son
  /// voisin est à une touche. Seulement avec la flèche : refermer le menu du
  /// profil doit rendre la main à l'avatar.
  void _landOnOpenTab() {
    final target = _openTabNode;
    if (target == null || target.hasFocus) return;
    final up = HardwareKeyboard.instance.logicalKeysPressed
        .contains(LogicalKeyboardKey.arrowUp);
    if (up && !_isDescendantOf(FocusManager.instance.primaryFocus, _musicBarFocusNode)) {
      target.requestFocus();
    }
  }

  bool _isInsideToolbar(FocusNode node) {
    FocusNode? current = node;
    while (current != null) {
      if (identical(current, _toolbarScopeNode)) return true;
      current = current.parent;
    }
    return false;
  }

  bool _isDescendantOf(FocusNode? child, FocusNode parent) {
    FocusNode? current = child;
    while (current != null) {
      if (identical(current, parent)) return true;
      current = current.parent;
    }
    return false;
  }

  bool _isUsableOutsideToolbar(FocusNode? node) {
    if (node == null) return false;
    if (node.skipTraversal) return false;
    if (_isInsideToolbar(node)) return false;
    return _isLaidOutFocusNode(node);
  }

  void _restoreFocusBelowToolbar() {
    if (NavigationLayout.focusDetailsPlayButton()) return;
    final focusContent = NavigationLayout.focusContentFromNavbarNotifier.value;
    if (focusContent != null && widget.activeRoute == Destinations.home) {
      focusContent();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final primary = FocusManager.instance.primaryFocus;
        if (primary == null || _isInsideToolbar(primary)) {
          _restoreFocusBelowToolbarFallback();
        }
      });
      return;
    }

    _restoreFocusBelowToolbarFallback();
  }

  void _restoreFocusBelowToolbarFallback() {
    final previous = _previousFocus;
    if (previous != null && _isUsableOutsideToolbar(previous)) {
      previous.requestFocus();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final primary = FocusManager.instance.primaryFocus;
        if (_isUsableOutsideToolbar(primary)) {
          return;
        }
        _previousFocus = null;
        _moveFocusDown();
      });
      return;
    }
    _previousFocus = null;
    _moveFocusDown();
  }

  /// A node can only take focus once its box exists and has been laid out.
  /// Asking earlier throws out of the focus machinery.
  bool _isReadyForFocus(FocusNode node) {
    final render = node.context?.findRenderObject();
    return render is RenderBox && render.attached && render.hasSize;
  }

  void _moveFocusDown({int attempt = 0}) {
    if (!mounted) return;
    final scope = FocusScope.of(context);
    // Directional traversal measures every candidate it walks, so one node
    // still waiting on layout takes the whole call down. The manual paths below
    // cover the same ground, so a failure here isn't worth surfacing.
    try {
      if (scope.focusInDirection(TraversalDirection.down)) {
        final primary = FocusManager.instance.primaryFocus;
        if (_isUsableOutsideToolbar(primary)) return;
      }
    } catch (_) {}

    final firstBelow = _findFirstFocusableBelowToolbar(scope);
    if (firstBelow != null && _isReadyForFocus(firstBelow)) {
      firstBelow.requestFocus();
      return;
    }
    final fallback = widget.contentFocusNode;
    if (fallback != null && fallback.context != null) {
      final firstContent = _firstFocusableDescendant(fallback);
      if (firstContent != null) {
        if (_isReadyForFocus(firstContent)) {
          firstContent.requestFocus();
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final primary = FocusManager.instance.primaryFocus;
          if (_isUsableOutsideToolbar(primary)) return;
          if (attempt < 3) {
            _moveFocusDown(attempt: attempt + 1);
          }
        });
      } else if (attempt < 3) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _moveFocusDown(attempt: attempt + 1);
        });
      }
      return;
    }
    if (attempt < 3) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _moveFocusDown(attempt: attempt + 1);
      });
    }
  }

  /// Where focus goes on leaving the far end of the inline libraries.
  ///
  /// The row has collapsed by now, so its buttons are gone and the trigger is
  /// what sits in their place. Stepping from there lands on whatever is next,
  /// which is downloads or server messages before it reaches settings.
  void _focusAfterInlineLibraries() {
    final moved = _moveWithinToolbar(
      TraversalDirection.right,
      from: _inlineLibrariesTriggerFocus,
    );
    if (!moved) _settingsFocus.requestFocus();
  }

  /// Renders nothing while there is nothing saved.
  Widget _buildDownloadsButton({
    required Color? navColor,
    required bool alwaysExpanded,
    required String label,
  }) {
    return DownloadsNavSlot(
      builder: (context) => ExpandableIconButton(
        key: const ValueKey('toolbar-downloads'),
        forceExpanded: alwaysExpanded,
        icon: Icons.download_for_offline,
        label: label,
        baseColor: navColor,
        onPressed: () => showDownloadsDialog(context),
      ),
    );
  }

  /// Moves focus one button along the toolbar, in painted order.
  ///
  /// [from] names where to step from when focus hasn't landed there yet. A
  /// request applies a microtask later, so a caller that has just moved focus
  /// can't rely on the primary node having caught up.
  bool _moveWithinToolbar(TraversalDirection direction, {FocusNode? from}) {
    final primary = from ?? FocusManager.instance.primaryFocus;
    if (primary == null || !_isInsideToolbar(primary)) return false;

    final insideMusicBar = _isDescendantOf(primary, _musicBarFocusNode);

    final nodes =
        _toolbarScopeNode.descendants
            .where((n) => !n.skipTraversal && _isLaidOutFocusNode(n))
            .where((n) {
              final isMusicNode = _isDescendantOf(n, _musicBarFocusNode);
              return insideMusicBar == isMusicNode;
            })
            .map((n) {
              final box = n.context!.findRenderObject() as RenderBox?;
              final pos = box?.localToGlobal(Offset.zero);
              return (node: n, x: pos?.dx ?? -1.0);
            })
            .where((item) => item.x > 0)
            .toList()
          ..sort((a, b) => a.x.compareTo(b.x));

    final index = nodes.indexWhere((e) => e.node == primary);
    if (index < 0) return false;
    final nextIndex = direction == TraversalDirection.right
        ? index + 1
        : index - 1;
    if (nextIndex < 0 || nextIndex >= nodes.length) return false;
    nodes[nextIndex].node.requestFocus();
    return true;
  }

  FocusNode? _findFirstFocusableBelowToolbar(FocusScopeNode scope) {
    for (final node in scope.traversalDescendants) {
      if (node.skipTraversal) continue;
      if (!_isLaidOutFocusNode(node)) continue;
      if (_isInsideToolbar(node)) continue;
      return node;
    }
    return null;
  }

  FocusNode? _firstFocusableDescendant(FocusNode node) {
    for (final child in node.children) {
      if (!child.skipTraversal && _isLaidOutFocusNode(child)) {
        return child;
      }
      final found = _firstFocusableDescendant(child);
      if (found != null) return found;
    }
    return null;
  }

  bool _isLaidOutFocusNode(FocusNode node) {
    if (!node.canRequestFocus) {
      return false;
    }
    final context = node.context;
    if (context == null) {
      return false;
    }
    final renderObject = context.findRenderObject();
    return renderObject is RenderBox &&
        renderObject.attached &&
        renderObject.hasSize;
  }

  bool _isActive(String route) => widget.activeRoute == route;

  /// Phones keep the avatar on home only, so other routes leave the back
  /// arrow on its own.
  bool get _showAvatar =>
      !PlatformDetection.useMobileUi || _isActive(Destinations.home);

  bool get _showBackArrow => widget.showBackButton && !PlatformDetection.isTV;

  @override
  void didUpdateWidget(covariant TopToolbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeRoute != widget.activeRoute) {
      _previousFocus = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isTV = PlatformDetection.useLeanbackUi;
    final isMobile = PlatformDetection.useMobileUi;
    final size = MediaQuery.sizeOf(context);
    final isLandscape = size.width > size.height;
    final hPad = isTV
        ? _kOverscanH
        : isMobile
        ? 12.0
        : 32.0;
    final vPad = isTV
        ? _kOverscanV
        : isMobile
        ? 8.0
        : 10.0;
    final clockBehavior = _prefs.get(UserPreferences.clockBehavior);
    final showClock =
        clockBehavior == ClockBehavior.always ||
        clockBehavior == ClockBehavior.inMenus;
    final hasEndSection = !isMobile && showClock;
    final startReservedWidth = switch ((_showAvatar, _showBackArrow)) {
      (true, true) => 96.0,
      (false, false) => 0.0,
      _ => 44.0,
    };
    final endReservedWidth = hasEndSection ? 96.0 : 0.0;
    final centerSidePadding =
        math.max(startReservedWidth, endReservedWidth) + 14.0;
    final toolbarHeight = isTV
        ? _kToolbarHeightTV
        : isMobile
        ? _kToolbarHeightMobile
        : _kToolbarHeightDesktop;

    final manager = GetIt.instance<PlaybackManager>();
    final currentItem = manager.queueService.currentItem;
    final isMusicActive =
        currentItem is AggregatedItem && currentItem.isAudioLike;
    final totalHeight = toolbarHeight + TopToolbar.musicBarExtraHeight();

    return SafeArea(
      bottom: false,
      child: SizedBox(
        height: totalHeight,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: hPad, vertical: vPad),
          child: Focus(
            focusNode: _toolbarScopeNode,
            onFocusChange: (hasFocus) {
              _toolbarHadFocus = hasFocus;
              TopToolbar.isFocusedNotifier.value = hasFocus;
              if (hasFocus) _landOnOpenTab();
            },
            onKeyEvent: (_, event) {
              if (event is KeyDownEvent &&
                  event.logicalKey == LogicalKeyboardKey.arrowDown) {
                final primary = FocusManager.instance.primaryFocus;
                if (primary != null) {
                  final insideMusicBar = _isDescendantOf(
                    primary,
                    _musicBarFocusNode,
                  );
                  if (!insideMusicBar && isMusicActive) {
                    final musicNodes =
                        _musicBarFocusNode.descendants
                            .where(
                              (n) =>
                                  !n.skipTraversal && _isLaidOutFocusNode(n),
                            )
                            .map((n) {
                              final box =
                                  n.context!.findRenderObject() as RenderBox?;
                              final pos = box?.localToGlobal(Offset.zero);
                              return (node: n, x: pos?.dx ?? -1.0);
                            })
                            .where((item) => item.x > 0)
                            .toList()
                          ..sort((a, b) => a.x.compareTo(b.x));

                    if (musicNodes.isNotEmpty) {
                      musicNodes.first.node.requestFocus();
                      return KeyEventResult.handled;
                    }
                  }

                  if (widget.activeRoute != Destinations.home &&
                      NavigationLayout.focusDetailsPlayButtonNotifier.value ==
                          null) {
                    final success = primary.focusInDirection(
                      TraversalDirection.down,
                    );
                    if (success) {
                      final newFocus = FocusManager.instance.primaryFocus;
                      if (newFocus != null && _isInsideToolbar(newFocus)) {
                        return KeyEventResult.handled;
                      }
                    }
                  }
                }
                _restoreFocusBelowToolbar();
                return KeyEventResult.handled;
              }
              if (event is KeyDownEvent &&
                  event.logicalKey == LogicalKeyboardKey.arrowUp) {
                final primary = FocusManager.instance.primaryFocus;
                if (primary != null) {
                  final insideMusicBar = _isDescendantOf(
                    primary,
                    _musicBarFocusNode,
                  );
                  if (insideMusicBar) {
                    final openTab = _openTabNode;
                    if (openTab != null || _homeFocus.canRequestFocus) {
                      (openTab ?? _homeFocus).requestFocus();
                      return KeyEventResult.handled;
                    }
                    FocusNode? targetNode;
                    for (final n in _toolbarScopeNode.descendants) {
                      if (!n.skipTraversal &&
                          _isLaidOutFocusNode(n) &&
                          !_isDescendantOf(n, _musicBarFocusNode)) {
                        final box =
                            n.context!.findRenderObject() as RenderBox?;
                        final pos = box?.localToGlobal(Offset.zero);
                        if (pos != null && pos.dx > 0) {
                          targetNode = n;
                          break;
                        }
                      }
                    }
                    if (targetNode != null) {
                      targetNode.requestFocus();
                      return KeyEventResult.handled;
                    }
                  }
                }
              }
              if ((PlatformDetection.isTV ||
                      PlatformDetection.isDesktop ||
                      PlatformDetection.isWeb) &&
                  event is KeyDownEvent &&
                  (event.logicalKey == LogicalKeyboardKey.arrowLeft ||
                      event.logicalKey == LogicalKeyboardKey.arrowRight)) {
                final direction =
                    event.logicalKey == LogicalKeyboardKey.arrowLeft
                    ? TraversalDirection.left
                    : TraversalDirection.right;
                _moveWithinToolbar(direction);
                // Always consume so the key can't escape sideways into content.
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                FocusTraversalGroup(
                  policy: WidgetOrderTraversalPolicy(),
                  child: _vjod
                      ? SizedBox(
                          height: toolbarHeight - (vPad * 2),
                          child: _buildVjodBar(),
                        )
                      : isLandscape
                      ? SizedBox(
                          height: toolbarHeight - (vPad * 2),
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              Align(
                                alignment: Alignment.center,
                                child: Padding(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: centerSidePadding,
                                  ),
                                  child: _buildCenter(),
                                ),
                              ),
                              Align(
                                alignment: AlignmentDirectional.centerStart,
                                child: _buildStart(),
                              ),
                              if (!isMobile)
                                Align(
                                  alignment: AlignmentDirectional.centerEnd,
                                  child: _buildEnd(),
                                ),
                            ],
                          ),
                        )
                      : SizedBox(
                          height: toolbarHeight - (vPad * 2),
                          child: Row(
                            children: [
                              _buildStart(),
                              const SizedBox(width: 12),
                              Expanded(child: _buildCenter()),
                              if (!isMobile) ...[
                                const SizedBox(width: 12),
                                _buildEnd(),
                              ],
                            ],
                          ),
                        ),
                ),
                if (isMusicActive) ...[
                  const SizedBox(height: 8),
                  Directionality(
                    textDirection: TextDirection.ltr,
                    child: TopMusicBar(focusNode: _musicBarFocusNode),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// VJOD and Écrin draw the mock-up's bar instead of the icon pill.
  bool get _vjod =>
      ThemeRegistry.active.id == ThemeRegistry.vjodId ||
      ThemeRegistry.active.id == ThemeRegistry.ecrinId;

  double get _vjodScale {
    if (PlatformDetection.useMobileUi) return 0.72;
    final width = MediaQuery.sizeOf(context).width;
    return (width / 1280).clamp(0.6, 1.2);
  }

  /// The main library of this type: the first one that isn't a Russian
  /// version, or the only one there is. The others are a chip away on the
  /// library page.
  AggregatedLibrary? _libraryOfType(String type) {
    AggregatedLibrary? fallback;
    for (final lib in _navLibraries) {
      if (lib.collectionType.toLowerCase() != type) continue;
      if (!isSecondaryLibraryName(lib.name)) return lib;
      fallback ??= lib;
    }
    return fallback;
  }

  /// VJOD 5.31 : la bibliothèque de jeux (serveur, RomM, appareil, PC de
  /// jeu), pour l'onglet « Jeux ». Null s'il n'y a aucun jeu à montrer.
  AggregatedLibrary? get _gamesLibrary {
    for (final lib in _navLibraries) {
      if (isGameLibrary(lib.id, lib.collectionType, lib.name)) return lib;
    }
    return null;
  }

  /// VJOD 5.33 : l'onglet « Sport » se montre dès qu'il a quelque chose à
  /// dire (matchs du jour de Ma TV ou Sportarr relié), jamais en mode enfant.
  bool get _sportConfigured => !_kidsMode && sportTabVisible();

  bool get _seerrOn =>
      !_kidsMode && GetIt.instance<PluginSyncService>().seerrAvailable;

  bool get _isGamesActive {
    final route = widget.activeRoute ?? '';
    return route.startsWith('/games') ||
        route == Destinations.gameRequests;
  }

  /// VJOD: Films and Séries open the whole catalogue (server, IPTV, to
  /// request), the library one press away inside; without Seerr (or in kids
  /// mode) they open the library as before.
  void _openCatalogue(AggregatedLibrary? lib, {required bool tv, required bool seerr}) {
    if (!seerr) {
      _openLibrary(lib);
      return;
    }
    if (_isCatalogueActive(tv: tv)) return;
    context.navigateTopLevel(
      Destinations.catalogueFor(
        tv: tv,
        library: lib == null
            ? null
            : libraryRoute(lib.id, lib.collectionType, lib.name, serverId: lib.serverId),
      ),
    );
  }

  bool _isCatalogueActive({required bool tv}) {
    // VJOD 5.38 : l'adresse du routeur, qui suit aussi la page ouverte par
    // la barre du bas (GoRouterState n'est pas toujours là pour la barre).
    Uri? uri;
    try {
      uri = appRouter.routerDelegate.currentConfiguration.uri;
    } catch (_) {}
    if (uri == null || uri.path != Destinations.catalogue) {
      try {
        uri = GoRouterState.of(context).uri;
      } catch (_) {
        return false;
      }
    }
    return uri.path == Destinations.catalogue &&
        (uri.queryParameters['kind'] == 'tv') == tv;
  }

  void _openLibrary(AggregatedLibrary? lib) {
    if (lib == null) {
      context.navigateTopLevel(Destinations.home);
      return;
    }
    context.navigateTopLevel(
      libraryRoute(lib.id, lib.collectionType, lib.name, serverId: lib.serverId),
    );
  }

  /// The mock-up's bar: logo, Accueil, Films, Séries, Explorer, Bientôt, En route, search, and the avatar that opens everything else.
  Widget _buildVjodBar() {
    final l10n = AppLocalizations.of(context);
    final s = _vjodScale;
    final user = _userRepo.currentUser;
    final initial = (user?.name.isNotEmpty == true)
        ? user!.name[0].toUpperCase()
        : '?';
    final movies = _libraryOfType('movies');
    final series = _libraryOfType('tvshows');
    final games = _gamesLibrary;
    final sport = _sportConfigured;
    final seerr = _seerrOn;
    final narrow = TopToolbar.vjodNarrow(context);
    final tabs = <VjodNavItem>[
      VjodNavItem(
        label: l10n.home,
        icon: Icons.home_rounded,
        selected: _isActive(Destinations.home),
        focusNode: narrow ? null : _homeFocus,
        section: VjodSection.accueil,
        onTap: () {
          if (_isActive(Destinations.home)) {
            homeRefreshBus.request(newMediaBar: true);
            return;
          }
          homeRefreshBus.requestAfterNavigation();
          context.go(Destinations.home);
        },
      ),
      if (movies != null || seerr)
        VjodNavItem(
          label: l10n.vjodTabMovies,
          icon: Icons.movie_outlined,
          section: VjodSection.films,
          selected: _isCatalogueActive(tv: false) || widget.activeRoute == vjodFilmsLibraryRoute,
          // Lu à l'appui : la barre du bas garde ces onglets tant que leur nom
          // ne change pas, et les bibliothèques arrivent souvent après.
          onTap: () => _openCatalogue(
            _libraryOfType('movies'),
            tv: false,
            seerr: _seerrOn,
          ),
        ),
      if (series != null || seerr)
        VjodNavItem(
          label: l10n.vjodTabSeries,
          icon: Icons.tv_rounded,
          section: VjodSection.series,
          selected: _isCatalogueActive(tv: true) || widget.activeRoute == vjodSeriesLibraryRoute,
          onTap: () => _openCatalogue(
            _libraryOfType('tvshows'),
            tv: true,
            seerr: _seerrOn,
          ),
        ),
      // VJOD 5.33 : avec Ma TV, un seul onglet « Direct » réunit la TV et le
      // Replay ; le guide, la liste des chaînes et tout le replay s'ouvrent
      // depuis ses boutons.
      if (_directOn)
        VjodNavItem(
          label: 'Direct',
          icon: Icons.live_tv_rounded,
          selected: _isDirectActive,
          section: VjodSection.direct,
          onTap: () {
            if (_isActive(Destinations.direct)) return;
            context.navigateTopLevel(Destinations.direct);
          },
        ),
      // Live TV: Jellyfin's own channels and guide when the server has them
      // (a tuner or the Xtream plugin), played inside the app; otherwise the
      // viewer's own IPTV lists, opened in an external player.
      if (!_directOn)
      VjodNavItem(
        label: l10n.vjodTvTab,
        icon: Icons.live_tv_rounded,
        selected: _isTvActive,
        section: VjodSection.direct,
        onTap: () {
          if (_isTvActive) return;
          context.navigateTopLevel(_tvRoute);
        },
      ),
      // VJOD 4.30: the channels' replay, a page of its own as in the France
      // TV app (on a phone, in the avatar menu with TV).
      if (!_directOn)
      VjodNavItem(
        label: 'Replay',
        icon: Icons.replay_rounded,
        selected: _isActive(Destinations.replay),
        section: VjodSection.direct,
        onTap: () {
          if (_isActive(Destinations.replay)) return;
          context.navigateTopLevel(Destinations.replay);
        },
      ),
      // VJOD 5.31 : « Jeux » dès que des jeux sont joignables (RomM,
      // SeerrNG, l'appareil ou une bibliothèque du serveur).
      // VJOD 5.43 : Jon veut toutes les catégories partout ; sans jeux
      // joignables depuis cet appareil (la TV), « Jeux » ouvre la page des
      // jeux de l'appareil, d'où l'on relie RomM ou demande un jeu.
      if (games != null || !_kidsMode)
        VjodNavItem(
          label: 'Jeux',
          icon: Icons.sports_esports_outlined,
          selected: _isGamesActive,
          section: VjodSection.jeux,
          onTap: () {
            if (_isGamesActive) return;
            final games = _gamesLibrary;
            if (games != null) {
              _openLibrary(games);
            } else {
              context.navigateTopLevel(Destinations.gamesLibrary(localGamesLibraryId));
            }
          },
        ),
      // VJOD 5.32 : « Sport » dès que Sportarr est relié.
      if (sport)
        VjodNavItem(
          label: 'Sport',
          icon: Icons.sports_soccer_outlined,
          selected: _isActive(Destinations.sport),
          section: VjodSection.sport,
          onTap: () {
            if (_isActive(Destinations.sport)) return;
            context.navigateTopLevel(Destinations.sport);
          },
        ),
      // Simple mode keeps Accueil, Films, Séries and TV; what Explorer,
      // Bientôt and En route hold is in Films, Séries and the avatar menu.
      if (seerr && !_simple) ...[
        // Explorer: every collection, what the server holds and what can be
        // asked for. On a phone Bientôt lives inside it, to keep five tabs.
        VjodNavItem(
          label: vjodText(context, fr: 'Explorer', en: 'Explore', ru: 'Обзор', zh: '探索'),
          icon: Icons.explore_outlined,
          section: VjodSection.explorer,
          selected: _isActive(Destinations.explorer) || _isActive(vjodExplorerShelfRoute),
          onTap: () {
            if (_isActive(Destinations.explorer)) return;
            context.navigateTopLevel(Destinations.explorer);
          },
        ),
        // VJOD 5.45 : plus d'onglet « Bientôt » (Jon) : chaque onglet a son
        // filtre Bientôt, le calendrier complet s'ouvre depuis Films, Séries
        // et Explorer.
        VjodNavItem(
          label: l10n.enRouteTitle,
          badge: TopToolbar.vjodEnRouteCount.value,
          icon: Icons.shopping_cart_outlined,
          section: VjodSection.route,
          trailing: true,
          selected: _isActive(Destinations.enRoute),
          onTap: () {
            if (_isActive(Destinations.enRoute)) return;
            context.navigateTopLevel(Destinations.enRoute);
          },
        ),
      ],
    ];
    // VJOD 5.36 : sur un écran étroit, la barre du bas garde Accueil,
    // Films, Séries et Direct ; « Plus » ouvre Sport, Jeux, Explorer,
    // Bientôt et En route. Le mode simple garde ses quatre onglets.
    final List<VjodNavItem> published;
    if (!narrow) {
      published = const <VjodNavItem>[];
    } else if (_simple) {
      published = tabs;
    } else {
      final split = splitPhoneTabs(
        tabs,
        main: {
          l10n.home,
          l10n.vjodTabMovies,
          l10n.vjodTabSeries,
          'Direct',
          l10n.vjodTvTab,
        },
        dropped: const {'Replay'},
      );
      final more = _moreTabs = split.more;
      final enRoute = TopToolbar.vjodEnRouteCount.value;
      published = [
        ...split.bar,
        if (more.isNotEmpty)
          VjodNavItem(
            label: 'Plus',
            icon: Icons.more_horiz_rounded,
            selected: more.any((t) => t.selected),
            section: more.where((t) => t.selected).firstOrNull?.section,
            badge: more.any((t) => t.label == l10n.enRouteTitle) &&
                    enRoute > 0
                ? enRoute
                : null,
            onTap: () => _openMoreTabs(_moreTabs),
          ),
      ];
    }
    // VJOD 5.43 : les onglets publiés appellent la barre qui les a publiés.
    // Après Plus → Sport → recherche → Retour ×2, ceux d'une barre fermée
    // restaient (mêmes noms, même onglet allumé) : plus rien ne répondait.
    // Une barre republie donc dès qu'elle n'est pas celle qui a publié.
    if (!identical(_bottomTabsPublisher, this) ||
        !_sameTabs(TopToolbar.vjodBottomTabs.value, published)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_isCurrentRoute) return;
        _bottomTabsPublisher = this;
        TopToolbar.vjodBottomTabs.value = published;
      });
    }
    final openTab = tabs.indexWhere((t) => t.selected && t.focusNode == null);
    return VjodNavBar(
      scale: s,
      section: _isActive(Destinations.sport)
          ? VjodSection.sport
          : _isDirectActive
          ? VjodSection.direct
          : _isActive(Destinations.home)
          ? VjodSection.accueil
          : null,
      avatarInitial: initial,
      avatarFocusNode: _settingsFocus,
      leading: _showBackArrow && !_isActive(Destinations.home)
          ? VjodRoundButton(
              size: 44 * s,
              background: vjodButton,
              scale: s,
              onTap: () => context.popOrHome(),
              child: Icon(Icons.arrow_back, color: vjodInk, size: 22 * s),
            )
          : null,
      onSearch: () {
        if (_isActive(Destinations.search)) return;
        context.navigateTopLevel(Destinations.search);
      },
      onAvatar: _openVjodMenu,
      beforeAvatar: !_kidsMode && vjodAuraOn() ? AuraPopButton(scale: s) : null,
      // VJOD (20/12) : l'heure dans la barre, sauf si le profil a choisi
      // « Horloge : jamais » dans les réglages.
      clock: _prefs.get(UserPreferences.clockBehavior) == ClockBehavior.never
          ? null
          : VjodClock(
              scale: s,
              use24Hour: _prefs.get(UserPreferences.use24HourClock),
            ),
      tabs: narrow ? const [] : [
        for (final (i, t) in tabs.indexed)
          i == openTab ? t.withFocus(_openTabFocus) : t,
      ],
      hiddenTabs: narrow ? tabs : const [],
      searchHint: vjodText(
        context,
        fr: 'Film, série, acteur, chaîne…',
        en: 'Movie, series, actor, channel…',
        ru: 'Фильм, сериал, актёр, канал…',
        zh: '电影、剧集、演员、频道…',
      ),
      searchHintShort: vjodText(
        context,
        fr: 'Film, acteur, chaîne…',
        en: 'Movie, actor, channel…',
        ru: 'Фильм, актёр, канал…',
        zh: '电影、演员、频道…',
      ),
    );
  }

  /// La feuille « Plus » de la barre du bas : les onglets qui n'y tiennent
  /// pas, au même style que le reste de VJOD.
  Future<void> _openMoreTabs(List<VjodNavItem> more) async {
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      backgroundColor: vjodPage,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: Text('PLUS', style: vjodDisplay(28)),
              ),
              for (final (i, t) in more.indexed)
                VjodFocusable(
                  autofocus: i == 0,
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    t.onTap();
                  },
                  builder: (context, focused) => Container(
                    margin: const EdgeInsets.symmetric(vertical: 3),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 14,
                    ),
                    decoration: BoxDecoration(
                      color: t.selected || focused
                          ? vjodButton
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(14),
                      boxShadow: vjodFocusRing(1, on: focused),
                    ),
                    child: Row(
                      children: [
                        Icon(t.icon ?? Icons.circle_outlined,
                            color: vjodInk, size: 24),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Text(
                            t.label,
                            style: TextStyle(
                              color: vjodInk,
                              fontSize: 17,
                              fontWeight: t.selected
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                        ),
                        if ((t.badge ?? 0) > 0)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: vjodRed,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              '${t.badge}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  static bool _sameTabs(List<VjodNavItem> a, List<VjodNavItem> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].label != b[i].label ||
          a[i].selected != b[i].selected ||
          a[i].badge != b[i].badge) {
        return false;
      }
    }
    return true;
  }

  /// What sits behind the avatar: the profile, everything that isn't a tab,
  /// and settings.
  Future<void> _openVjodMenu() async {
    final l10n = AppLocalizations.of(context);
    final s = _vjodScale;
    final user = _userRepo.currentUser;
    final name = user?.name ?? '';
    final initial = name.isNotEmpty ? name[0].toUpperCase() : '?';
    final kids = _kidsMode;
    final simple = _simple;
    final seerr = !kids && GetIt.instance<PluginSyncService>().seerrAvailable;
    final host = context;

    void go(String route) {
      if (_isActive(route)) return;
      host.navigateTopLevel(route);
    }

    final action = await showGeneralDialog<VoidCallback>(
      context: context,
      barrierDismissible: true,
      barrierLabel: l10n.close,
      barrierColor: const Color(0xB80B0B0D),
      pageBuilder: (dialogContext, _, _) {
        VjodMenuEntry entry(
          IconData icon,
          String label,
          VoidCallback run, {
          String? subtitle,
        }) => VjodMenuEntry(
          icon: icon,
          label: label,
          subtitle: subtitle,
          onTap: () => Navigator.of(dialogContext).pop(run),
        );
        final panel = VjodMenuPanel(
          scale: s,
          name: name,
          initial: initial,
          changeLabel: l10n.vjodMenuChange,
          onChange: () => Navigator.of(dialogContext).pop(() => showUserMenu(host)),
          sectionLabel: l10n.vjodMenuAlso,
          entries: simple
              ? [
                  // Simple mode: the few things worth having, and what the
                  // hidden tabs held (the requests on their way, what comes).
                  entry(vjodPagesDrawn ? Icons.checklist_rounded : Icons.favorite_border_rounded, vjodFavoritesName(context),
                      () => go(Destinations.allFavorites)),
                  if (seerr)
                    entry(Icons.downloading_rounded, l10n.enRouteTitle,
                        () => go(Destinations.enRoute)),
                  if (seerr)
                    entry(Icons.calendar_month_outlined, l10n.vjodTabSoon,
                        () => go(Destinations.bientot)),
                  if (vjodOffersQuickConnect())
                    entry(
                      Icons.devices_rounded,
                      vjodText(context,
                          fr: 'Connecter un appareil',
                          en: 'Connect a device',
                          ru: 'Подключить устройство',
                          zh: '连接设备'),
                      () => unawaited(showQuickConnectCodeDialog(host)),
                    ),
                ]
              : [
            entry(
              Icons.shuffle_rounded,
              l10n.shuffle,
              () => showShuffleOverlay(host),
              subtitle: l10n.vjodMenuShuffleHint,
            ),
            if (!kids)
              entry(Icons.theater_comedy_outlined, l10n.genres,
                  () => go(Destinations.allGenres)),
            entry(vjodPagesDrawn ? Icons.checklist_rounded : Icons.favorite_border_rounded, vjodFavoritesName(context),
                () => go(Destinations.allFavorites)),
            // « Découvrir » is gone: Films, Séries and Explorer show the
            // whole catalogue now.
            // With live TV on the server, the TV tab opens it; the viewer's
            // own lists for an external player stay one tap away here.
            if (_jellyfinLiveTv)
              entry(
                Icons.playlist_play_rounded,
                vjodText(context,
                    fr: 'Listes IPTV (TiviMate…)',
                    en: 'IPTV lists (TiviMate…)',
                    ru: 'Списки IPTV (TiviMate…)',
                    zh: 'IPTV 列表（TiviMate…）'),
                () => go(Destinations.tv),
              ),
            // Requests to approve: the administrator's. A housemate follows
            // their own in En route.
            if (seerr && (user?.isAdministrator ?? false))
              entry(Icons.rule_rounded, l10n.vjodMenuRequests,
                  () => go(Destinations.seerrRequests)),
            // The TV tab sits here on a phone, where it is kept out of the
            // bottom bar; on a wide screen it stays a tab and this is a
            // harmless shortcut.
            if (TopToolbar.vjodNarrow(host) && _directOn)
              entry(Icons.live_tv_rounded, 'Direct',
                  () => go(Destinations.direct)),
            if (TopToolbar.vjodNarrow(host) && !_directOn)
              entry(Icons.live_tv_rounded, l10n.vjodTvTab,
                  () => go(_tvRoute)),
            if (TopToolbar.vjodNarrow(host) && !_directOn)
              entry(Icons.replay_rounded, 'Replay',
                  () => go(Destinations.replay)),
            // VJOD 5.31 : sur un téléphone, « Jeux » est ici, la barre du
            // bas gardant ses cinq onglets.
            if (TopToolbar.vjodNarrow(host) && _gamesLibrary != null)
              entry(Icons.sports_esports_outlined, 'Jeux',
                  () => _openLibrary(_gamesLibrary)),
            if (TopToolbar.vjodNarrow(host) && _sportConfigured)
              entry(Icons.sports_soccer_outlined, 'Sport',
                  () => go(Destinations.sport)),
            // VJOD 5.7: let another screen in with this account (Aura on the
            // TV, a friend's browser) by typing the code it shows.
            if (!kids && vjodOffersQuickConnect())
              entry(
                Icons.devices_rounded,
                vjodText(context,
                    fr: 'Connecter un appareil',
                    en: 'Connect a device',
                    ru: 'Подключить устройство',
                    zh: '连接设备'),
                () => unawaited(showQuickConnectCodeDialog(host)),
                subtitle: vjodText(context,
                    fr: 'Quick Connect : tape le code qu\u2019il affiche',
                    en: 'Quick Connect: type the code it shows',
                    ru: 'Quick Connect: введи показанный код',
                    zh: 'Quick Connect：输入它显示的代码'),
              ),
          ],
          settings: entry(
            Icons.settings_outlined,
            l10n.settings,
            simple
                ? () => unawaited(_openSettingsWithPin(host))
                : () => SettingsPanel.open(host, const SettingsSidePanel(), roomy: true),
          ),
        );
        final media = MediaQuery.of(dialogContext);
        return SafeArea(
          child: Align(
            alignment: PlatformDetection.useMobileUi
                ? Alignment.bottomCenter
                : Alignment.topRight,
            child: Padding(
              padding: PlatformDetection.useMobileUi
                  ? EdgeInsets.only(bottom: media.padding.bottom + 12)
                  : EdgeInsets.only(right: 64 * s, top: 104 * s),
              child: Material(type: MaterialType.transparency, child: panel),
            ),
          ),
        );
      },
    );
    if (!mounted) return;
    if (action != null) {
      action();
    } else {
      _settingsFocus.requestFocus();
    }
  }

  /// In simple mode the settings ask for the profile's code when it has one,
  /// so nothing gets changed by mistake.
  Future<void> _openSettingsWithPin(BuildContext host) async {
    final userId = GetIt.instance<SessionRepository>().activeUserId ?? '';
    final pin = PinCodeUtil(GetIt.instance<PreferenceStore>(), userId);
    if (pin.isPinEnabled) {
      final ok = await PinEntryDialog.show(
        host,
        mode: PinEntryMode.verify,
        onVerify: pin.verifyPin,
        onFailedAttempt: pin.registerFailedAttempt,
        lockoutRemaining: () => pin.lockoutRemaining,
      );
      if (!ok || !host.mounted) return;
    }
    SettingsPanel.open(host, const SettingsSidePanel(), roomy: true);
  }

  Widget _buildStart() {
    return FocusTraversalOrder(
      order: const NumericFocusOrder(0),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_showAvatar) _buildAvatar(),
          if (_showBackArrow) ...[
            if (_showAvatar) const SizedBox(width: 8),
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => context.popOrHome(),
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: _toolbarSurfaceColor(),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.arrow_back,
                    size: 20,
                    color: Colors.white.withValues(alpha: 0.9),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAvatar() {
    const avatarSize = _kAvatarSize;
    final avatarFocusVisible = InputModeTracker.showFocusVisuals(
      context,
      _avatarFocus.hasFocus,
    );

    return Focus(
      focusNode: _avatarFocus,
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        if (event.logicalKey == LogicalKeyboardKey.select ||
            event.logicalKey == LogicalKeyboardKey.enter) {
          _showUserMenu();
          return KeyEventResult.handled;
        }
        if ((PlatformDetection.isTV || PlatformDetection.isDesktop) &&
            event.logicalKey == LogicalKeyboardKey.arrowDown) {
          _restoreFocusBelowToolbar();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: _showUserMenu,
        child: AnimatedScale(
          scale: avatarFocusVisible ? 1.08 : 1.0,
          duration: const Duration(milliseconds: 200),
          child: Container(
            width: avatarSize,
            height: avatarSize,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: (avatarFocusVisible && !PlatformDetection.isTV)
                  ? Border.fromBorderSide(
                      ThemeRegistry.active.borders.focusBorder,
                    )
                  : null,
              color: (avatarFocusVisible && PlatformDetection.isTV)
                  ? Colors.white
                  : null,
            ),
            child: ClipOval(
              child: _userImageUrl != null
                  ? Image(
                      image: ResizeImage.resizeIfNeeded(
                        ArtworkDecode.widthFor(
                          avatarSize,
                          MediaQuery.devicePixelRatioOf(context),
                        ),
                        null,
                        PacedNetworkImage(
                          _userImageUrl!,
                          headers: serverImageHeaders,
                        ),
                      ),
                      fit: BoxFit.cover,
                      width: avatarSize,
                      height: avatarSize,
                      errorBuilder: (_, _, _) => _avatarFallback(),
                    )
                  : _avatarFallback(),
            ),
          ),
        ),
      ),
    );
  }

  Widget _avatarFallback() {
    final user = _userRepo.currentUser;
    final initial = (user?.name.isNotEmpty == true)
        ? user!.name[0].toUpperCase()
        : '?';
    final isMobile = PlatformDetection.useMobileUi;
    return Container(
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        color: _kNavbarBackdrop,
      ),
      alignment: Alignment.center,
      child: Text(
        initial,
        style: TextStyle(
          color: Colors.white,
          fontSize: isMobile ? 18 : 22,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  void _showUserMenu() {
    showUserMenu(context);
  }

  Widget _buildCenter() {
    final isNeon = ThemeRegistry.active.id == ThemeRegistry.neonPulseId;
    final showShuffle = _prefs.get(UserPreferences.showShuffleButton);
    final showGenres = _prefs.get(UserPreferences.showGenresButton);
    final showFavorites = _prefs.get(UserPreferences.showFavoritesButton);
    // Checked alongside the show* preferences, never written into them, since
    // those sync and would follow the account to the parent's other devices.
    final kidsMode = _kidsMode;
    final showLiveTv = _showLiveTvButton;
    final navLibraries = _navLibraries;
    final showLibraries =
        !kidsMode && _prefs.get(UserPreferences.showLibrariesInToolbar);
    final alwaysExpanded = _prefs.get(UserPreferences.navbarAlwaysExpanded);
    final showFolders = _prefs.get(UserPreferences.enableFolderView);
    final showSyncPlay =
        !kidsMode &&
        _prefs.get(UserPreferences.syncPlayEnabled) &&
        _prefs.get(UserPreferences.showSyncPlayButton);
    final seerrPrefs = GetIt.instance<SeerrPreferences>();
    final showSeerr =
        !kidsMode &&
        _prefs.get(UserPreferences.showSeerrButton) &&
        GetIt.instance<PluginSyncService>().seerrAvailable;
    final l10n = AppLocalizations.of(context);
    final seerrNavLabel = seerrPrefs.labelOrDefault(l10n.seerr);
    // Desktop/macOS keeps the dropdown; inline fan-out is only used where
    // horizontal scroll is natural (TV d-pad or touch).
    final useInlineLibraries =
        _prefs.get(UserPreferences.navbarPosition) == NavbarPosition.top &&
        ((alwaysExpanded &&
                (PlatformDetection.isTV || PlatformDetection.useMobileUi)) ||
            ((PlatformDetection.isAndroid || PlatformDetection.isAppleTV) &&
                PlatformDetection.isTV));

    int order = 1;
    var navSlot = 0;
    Color? nextNavColor() {
      final c = AppColorScheme.navColorForSlot(navSlot);
      if (c != null) navSlot += 1;
      return c;
    }

    return Center(
      child: _wrapPill(
        isNeon: isNeon,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _orderButton(
                order: (order++).toDouble(),
                child: ExpandableIconButton(
                  key: const ValueKey('toolbar_home'),
                  forceExpanded: alwaysExpanded,
                  icon: Icons.home_rounded,
                  label: l10n.home,
                  baseColor: nextNavColor(),
                  focusNode: _homeFocus,
                  onPressed: () {
                    if (_isActive(Destinations.home)) {
                      homeRefreshBus.request(newMediaBar: true);
                      return;
                    }
                    homeRefreshBus.requestAfterNavigation();
                    context.go(Destinations.home);
                  },
                ),
              ),
              _gap(),
              _orderButton(
                order: (order++).toDouble(),
                child: ExpandableIconButton(
                  key: const ValueKey('toolbar_search'),
                  forceExpanded: alwaysExpanded,
                  icon: Icons.search_rounded,
                  label: l10n.search,
                  baseColor: nextNavColor(),
                  onPressed: () {
                    if (_isActive(Destinations.search)) return;
                    context.navigateTopLevel(Destinations.search);
                  },
                ),
              ),
              _gap(),
              _orderButton(
                order: (order++).toDouble(),
                child: ExpandableIconButton(
                  key: const ValueKey('toolbar_tonight'),
                  forceExpanded: alwaysExpanded,
                  icon: Icons.nights_stay_rounded,
                  label: l10n.tonightButton,
                  baseColor: nextNavColor(),
                  onPressed: () => showTonight(context),
                ),
              ),
              if (showSeerr) ...[
                _gap(),
                _orderButton(
                  order: (order++).toDouble(),
                  child: ExpandableIconButton(
                    key: const ValueKey('toolbar_en_route'),
                    forceExpanded: alwaysExpanded,
                    icon: Icons.downloading_rounded,
                    label: l10n.enRouteTitle,
                    baseColor: nextNavColor(),
                    onPressed: () {
                      if (_isActive(Destinations.enRoute)) return;
                      context.navigateTopLevel(Destinations.enRoute);
                    },
                  ),
                ),
              ],
              if (showShuffle) ...[
                _gap(),
                _orderButton(
                  order: (order++).toDouble(),
                  child: ExpandableIconButton(
                    key: const ValueKey('toolbar_shuffle'),
                    forceExpanded: alwaysExpanded,
                    icon: Icons.shuffle_rounded,
                    label: l10n.shuffle,
                    baseColor: nextNavColor(),
                    onPressed: () => showShuffleOverlay(context),
                  ),
                ),
              ],
              if (showGenres) ...[
                _gap(),
                _orderButton(
                  order: (order++).toDouble(),
                  child: ExpandableIconButton(
                    key: const ValueKey('toolbar_genres'),
                    forceExpanded: alwaysExpanded,
                    baseColor: nextNavColor(),
                    iconBuilder: (size, color) => Image.asset(
                      'assets/icons/genres.png',
                      width: size,
                      height: size,
                      color: color,
                      fit: BoxFit.contain,
                    ),
                    label: l10n.genres,
                    onPressed: () {
                      if (_isActive(Destinations.allGenres)) return;
                      context.navigateTopLevel(Destinations.allGenres);
                    },
                  ),
                ),
              ],
              if (showFavorites) ...[
                _gap(),
                _orderButton(
                  order: (order++).toDouble(),
                  child: ExpandableIconButton(
                    key: const ValueKey('toolbar_favorites'),
                    forceExpanded: alwaysExpanded,
                    icon: Icons.favorite_rounded,
                    label: vjodFavoritesName(context),
                    baseColor: nextNavColor(),
                    onPressed: () {
                      if (_isActive(Destinations.allFavorites)) return;
                      context.navigateTopLevel(Destinations.allFavorites);
                    },
                  ),
                ),
              ],
              if (showLiveTv) ...[
                _gap(),
                _orderButton(
                  order: (order++).toDouble(),
                  child: ExpandableIconButton(
                    key: const ValueKey('toolbar_livetv'),
                    forceExpanded: alwaysExpanded,
                    icon: Icons.live_tv_rounded,
                    label: l10n.liveTv,
                    baseColor: nextNavColor(),
                    onPressed: () {
                      if (_isActive(Destinations.liveTvGuide)) return;
                      context.navigateTopLevel(Destinations.liveTvGuide);
                    },
                  ),
                ),
              ],
              if (showFolders) ...[
                _gap(),
                _orderButton(
                  order: (order++).toDouble(),
                  child: ExpandableIconButton(
                    key: const ValueKey('toolbar_folders'),
                    forceExpanded: alwaysExpanded,
                    icon: Icons.folder_rounded,
                    label: l10n.folders,
                    baseColor: nextNavColor(),
                    onPressed: () {
                      if (_isActive(Destinations.folderView)) return;
                      context.navigateTopLevel(Destinations.folderView);
                    },
                  ),
                ),
              ],
              if (showSyncPlay) ...[
                _gap(),
                _orderButton(
                  order: (order++).toDouble(),
                  child: ExpandableIconButton(
                    key: const ValueKey('toolbar_syncplay'),
                    forceExpanded: alwaysExpanded,
                    icon: Icons.groups_rounded,
                    label: l10n.syncPlay,
                    baseColor: nextNavColor(),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const SyncPlayScreen(),
                      ),
                    ),
                  ),
                ),
              ],
              if (showSeerr) ...[
                _gap(),
                _orderButton(
                  order: (order++).toDouble(),
                  child: ExpandableIconButton(
                    key: const ValueKey('toolbar_seerr'),
                    forceExpanded: alwaysExpanded,
                    baseColor: nextNavColor(),
                    iconBuilder: (size, color) => seerrPrefs.isSeerrVariant
                        ? SeerrIcon(size: size, color: color)
                        : SeerrIcon(size: size, color: color),
                    label: seerrNavLabel,
                    onPressed: () {
                      if (_isActive(Destinations.seerrDiscover)) return;
                      context.navigateTopLevel(Destinations.seerrDiscover);
                    },
                  ),
                ),
              ],
              if (showLibraries && navLibraries.isNotEmpty) ...[
                _gap(),
                _orderButton(
                  order: (order++).toDouble(),
                  child: useInlineLibraries
                      ? _buildInlineLibrariesButton(
                          l10n,
                          iconColor: nextNavColor(),
                          alwaysExpanded: alwaysExpanded,
                        )
                      : _buildLibrariesButton(
                          iconColor: nextNavColor(),
                          alwaysExpanded: alwaysExpanded,
                        ),
                ),
              ],
              _gap(),
              if (DownloadsNavSlot.isOffered())
                _orderButton(
                  order: 97,
                  // The slot is taken here rather than inside the builder, so
                  // the icons after it keep their colour whether or not
                  // anything is saved to show.
                  child: _buildDownloadsButton(
                    navColor: nextNavColor(),
                    alwaysExpanded: alwaysExpanded,
                    label: l10n.savedMedia,
                  ),
                ),
              if (FriendsNavSlot.isOffered() && _friendsAvailable)
                _orderButton(
                  order: 97.5,
                  // Only taken where the plugin has friends on, so on every
                  // other server the icons after it keep their color.
                  child: _buildFriendsButton(
                    navColor: nextNavColor(),
                    alwaysExpanded: alwaysExpanded,
                    label: l10n.friends,
                  ),
                ),
              if (_prefs.get(UserPreferences.showServerMessagesButton))
                _orderButton(
                  order: 98,
                  // The slot is taken here rather than inside the builder, so the
                  // settings icon keeps its colour whether or not there are any
                  // messages to show.
                  child: _buildServerMessagesButton(
                    navColor: nextNavColor(),
                    alwaysExpanded: alwaysExpanded,
                    label: l10n.serverMessages,
                  ),
                ),
              // The Fold8 never reports standing half folded, so the viewer
              // says so. The bottom half of the screen takes over from here.
              if (PlatformDetection.useMobileUi &&
                  Tabletop.canForce(MediaQuery.sizeOf(context))) ...[
                _gap(),
                _orderButton(
                  order: 98,
                  child: ExpandableIconButton(
                    key: const ValueKey('toolbar_tabletop'),
                    forceExpanded: alwaysExpanded,
                    icon: Icons.laptop_rounded,
                    label: l10n.foldTabletopShort,
                    baseColor: nextNavColor(),
                    onPressed: () => Tabletop.forced.value = true,
                  ),
                ),
              ],
              _orderButton(
                order: 99,
                child: ExpandableIconButton(
                  key: const ValueKey('toolbar_settings'),
                  forceExpanded: alwaysExpanded,
                  icon: Icons.settings_rounded,
                  label: l10n.settings,
                  baseColor: nextNavColor(),
                  focusNode: _settingsFocus,
                  onKeyEvent: (_, event) {
                    final isRtl =
                        Directionality.of(context) == TextDirection.rtl;
                    final outwardKey = isRtl
                        ? LogicalKeyboardKey.arrowLeft
                        : LogicalKeyboardKey.arrowRight;
                    final inwardKey = isRtl
                        ? LogicalKeyboardKey.arrowRight
                        : LogicalKeyboardKey.arrowLeft;
                    if ((event is KeyDownEvent || event is KeyRepeatEvent) &&
                        PlatformDetection.isTV &&
                        event.logicalKey == outwardKey) {
                      return KeyEventResult.handled;
                    }
                    if (event is KeyDownEvent &&
                        event.logicalKey == inwardKey &&
                        useInlineLibraries &&
                        showLibraries &&
                        navLibraries.isNotEmpty) {
                      // Step onto whatever is actually alongside first, since
                      // downloads and server messages both sit between the
                      // libraries and here. Jumping to the trigger is the
                      // fallback for when nothing does, which is what keeps
                      // the inline libraries reachable from the end of the row.
                      if (!_moveWithinToolbar(TraversalDirection.left)) {
                        _inlineLibrariesTriggerFocus.requestFocus();
                      }
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                  onPressed: () async {
                    await SettingsPanel.open(
                      context,
                      const SettingsSidePanel(),
                      roomy: true,
                    );
                    if (mounted) _settingsFocus.requestFocus();
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _wrapPill({required bool isNeon, required Widget child}) {
    if (AppColorScheme.isGlass) {
      return GlassSurface(
        cornerRadius: _kPillRadius,
        fallbackColor: Colors.transparent,
        child: child,
      );
    }
    return ClipRRect(
      borderRadius: AppRadius.circular(_kPillRadius),
      child: Container(
        padding: EdgeInsets.zero,
        decoration: BoxDecoration(
          color: _toolbarSurfaceColor(),
          borderRadius: AppRadius.circular(_kPillRadius),
          border: isNeon
              ? Border.fromBorderSide(
                  ThemeRegistry.active.borders.chipBorder.copyWith(
                    color: AppColorScheme.accent,
                    width: 1.0,
                  ),
                )
              : null,
          boxShadow: isNeon
              ? const [BoxShadow(color: Color(0x33FF2E92), blurRadius: 6)]
              : null,
        ),
        child: child,
      ),
    );
  }

  Widget _buildLibrariesButton({
    Color? iconColor,
    bool alwaysExpanded = false,
  }) {
    return _LibrariesDropdown(
      key: const ValueKey('toolbar_libraries'),
      activeRoute: widget.activeRoute,
      libraries: _navLibraries,
      surfaceColor: _toolbarSurfaceColor(),
      iconColor: iconColor,
      alwaysExpanded: alwaysExpanded,
      onLibraryTap: (lib) {
        context.navigateTopLevel(
          libraryRoute(
            lib.id,
            lib.collectionType,
            lib.name,
            serverId: lib.serverId,
          ),
        );
      },
    );
  }

  Widget _buildInlineLibrariesButton(
    AppLocalizations l10n, {
    Color? iconColor,
    bool alwaysExpanded = false,
  }) {
    return _AndroidTvExpandableLibrariesButton(
      key: const ValueKey('toolbar_libraries_inline_tv'),
      activeRoute: widget.activeRoute,
      libraries: _navLibraries,
      label: l10n.libraries,
      iconColor: iconColor,
      alwaysExpanded: alwaysExpanded,
      triggerFocusNode: _inlineLibrariesTriggerFocus,
      onExitForward: _focusAfterInlineLibraries,
      onLibraryTap: (lib) {
        context.navigateTopLevel(
          libraryRoute(
            lib.id,
            lib.collectionType,
            lib.name,
            serverId: lib.serverId,
          ),
        );
      },
    );
  }

  /// The messages button, or nothing when there is nothing to show. The nav
  /// colour is passed in so the caller decides which palette slot it takes.
  /// The gap to the next button travels with it, so it only takes up room when
  /// the button is there.
  Widget _buildServerMessagesButton({
    required Color? navColor,
    required bool alwaysExpanded,
    required String label,
  }) {
    return ServerMessagesNavSlot(
      builder: (context, unread) => Row(
        mainAxisSize: MainAxisSize.min,
        // Stretch like the bare buttons, or the hover pill stops short of the
        // bar's height.
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExpandableIconButton(
            key: const ValueKey('toolbar_server_messages'),
            forceExpanded: alwaysExpanded,
            icon: Icons.info_outline_rounded,
            label: label,
            baseColor: navColor,
            badgeCount: unread,
            focusNode: _serverMessagesFocus,
            onPressed: () async {
              await showServerMessagesDialog(context);
              if (mounted) _serverMessagesFocus.requestFocus();
            },
          ),
          _gap(),
        ],
      ),
    );
  }

  /// The friends button, or nothing when the server has no friends feature.
  /// The gap to the next button travels with it, like the messages button.
  Widget _buildFriendsButton({
    required Color? navColor,
    required bool alwaysExpanded,
    required String label,
  }) {
    return FriendsNavSlot(
      builder: (context, badge) => Row(
        mainAxisSize: MainAxisSize.min,
        // Stretch like the bare buttons, or the hover pill stops short of the
        // bar's height.
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExpandableIconButton(
            key: const ValueKey('toolbar_friends'),
            forceExpanded: alwaysExpanded,
            icon: Icons.people_alt_rounded,
            label: label,
            baseColor: navColor,
            badgeCount: badge,
            focusNode: _friendsFocus,
            onPressed: () async {
              await FriendsNavSlot.open(context);
              if (mounted) _friendsFocus.requestFocus();
            },
          ),
          _gap(),
        ],
      ),
    );
  }

  Widget _buildEnd() {
    final clockBehavior = _prefs.get(UserPreferences.clockBehavior);
    final showClock =
        clockBehavior == ClockBehavior.always ||
        clockBehavior == ClockBehavior.inMenus;
    final isNeon = ThemeRegistry.active.id == ThemeRegistry.neonPulseId;

    if (!showClock) return const SizedBox.shrink();

    return ValueListenableBuilder<String>(
      valueListenable: _currentTime,
      builder: (context, time, _) {
        return Text(
          time,
          textDirection: TextDirection.ltr,
          style: TextStyle(
            color: isNeon
                ? AppColorScheme.onSurface
                : Colors.white.withValues(alpha: 0.9),
            fontSize: 22,
            fontWeight: FontWeight.w500,
            shadows: isNeon
                ? const [Shadow(color: Color(0x6600E5FF), blurRadius: 8)]
                : null,
          ),
        );
      },
    );
  }

  Widget _gap() => SizedBox(
    width: PlatformDetection.useLeanbackUi
        ? _kButtonSpacingTV
        : PlatformDetection.useMobileUi
        ? _kButtonSpacingMobile
        : _kButtonSpacing,
  );

  Widget _orderButton({required double order, required Widget child}) {
    return FocusTraversalOrder(order: NumericFocusOrder(order), child: child);
  }
}

class _LibrariesDropdown extends StatefulWidget {
  final String? activeRoute;
  final List<AggregatedLibrary> libraries;
  final Color surfaceColor;
  final Color? iconColor;
  final bool alwaysExpanded;
  final ValueChanged<AggregatedLibrary> onLibraryTap;

  const _LibrariesDropdown({
    super.key,
    this.activeRoute,
    required this.libraries,
    required this.surfaceColor,
    this.iconColor,
    this.alwaysExpanded = false,
    required this.onLibraryTap,
  });

  @override
  State<_LibrariesDropdown> createState() => _LibrariesDropdownState();
}

class _AndroidTvExpandableLibrariesButton extends StatefulWidget {
  final String? activeRoute;
  final List<AggregatedLibrary> libraries;
  final String label;
  final Color? iconColor;
  final bool alwaysExpanded;
  final FocusNode? triggerFocusNode;

  /// Called when focus leaves the far end of the row, once it has collapsed.
  final VoidCallback? onExitForward;
  final ValueChanged<AggregatedLibrary> onLibraryTap;

  const _AndroidTvExpandableLibrariesButton({
    super.key,
    this.activeRoute,
    required this.libraries,
    required this.label,
    this.iconColor,
    this.alwaysExpanded = false,
    this.triggerFocusNode,
    this.onExitForward,
    required this.onLibraryTap,
  });

  @override
  State<_AndroidTvExpandableLibrariesButton> createState() =>
      _AndroidTvExpandableLibrariesButtonState();
}

class _AndroidTvExpandableLibrariesButtonState
    extends State<_AndroidTvExpandableLibrariesButton> {
  bool _expanded = false;
  final FocusNode _ownedTriggerFocusNode = FocusNode(
    debugLabel: 'TopToolbarLibrariesTriggerInline',
  );
  final List<FocusNode> _libraryFocusNodes = [];
  final List<GlobalKey> _libraryItemKeys = [];

  FocusNode get _triggerFocusNode =>
      widget.triggerFocusNode ?? _ownedTriggerFocusNode;

  @override
  void initState() {
    super.initState();
    _syncLibraryFocusNodes();
  }

  @override
  void didUpdateWidget(
    covariant _AndroidTvExpandableLibrariesButton oldWidget,
  ) {
    super.didUpdateWidget(oldWidget);
    _syncLibraryFocusNodes();
  }

  @override
  void dispose() {
    _ownedTriggerFocusNode.dispose();
    for (final node in _libraryFocusNodes) {
      node.dispose();
    }
    super.dispose();
  }

  void _syncLibraryFocusNodes() {
    while (_libraryFocusNodes.length < widget.libraries.length) {
      _libraryFocusNodes.add(
        FocusNode(
          debugLabel: 'TopToolbarInlineLibrary_${_libraryFocusNodes.length}',
        ),
      );
    }
    while (_libraryFocusNodes.length > widget.libraries.length) {
      _libraryFocusNodes.removeLast().dispose();
    }
    while (_libraryItemKeys.length < widget.libraries.length) {
      _libraryItemKeys.add(GlobalKey());
    }
    while (_libraryItemKeys.length > widget.libraries.length) {
      _libraryItemKeys.removeLast();
    }
  }

  void _focusLibraryAt(int index) {
    if (index < 0 || index >= _libraryFocusNodes.length) return;
    _libraryFocusNodes[index].requestFocus();
  }

  void _ensureLibraryVisible(int index) {
    if (index < 0 || index >= _libraryItemKeys.length) return;
    final ctx = _libraryItemKeys[index].currentContext;
    if (ctx == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        alignment: 0.5,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  void _moveFocusToNextAfterLibraries() {
    if (!mounted) return;
    if (_expanded) {
      setState(() => _expanded = false);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final exit = widget.onExitForward;
      if (exit != null) {
        exit();
        return;
      }
      FocusScope.of(context).nextFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final inlineLibrariesWidth = (MediaQuery.sizeOf(context).width * 0.36)
        .clamp(280.0, 560.0);

    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (hasFocus) {
        if (!hasFocus && _expanded && mounted) {
          setState(() => _expanded = false);
        }
      },
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _ToolbarLibrariesTriggerButton(
            key: const ValueKey('toolbar_libraries_trigger'),
            focusNode: _triggerFocusNode,
            label: widget.label,
            expanded: _expanded,
            iconColor: widget.iconColor,
            alwaysExpanded: widget.alwaysExpanded,
            onMoveRight: () {
              if (!_expanded || _libraryFocusNodes.isEmpty) return;
              _focusLibraryAt(0);
            },
            onPressed: () {
              if (!mounted) return;
              setState(() => _expanded = !_expanded);
            },
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
            child: _expanded
                ? Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: SizedBox(
                      width: inlineLibrariesWidth,
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final entry in widget.libraries.indexed)
                              Padding(
                                key: _libraryItemKeys[entry.$1],
                                padding: const EdgeInsets.only(right: 4),
                                child: _ToolbarLibraryLabelButton(
                                  key: ValueKey(
                                    'toolbar_library_${entry.$2.id}',
                                  ),
                                  focusNode: _libraryFocusNodes[entry.$1],
                                  label: entry.$2.name,
                                  onFocusChanged: (focused) {
                                    if (focused) {
                                      _ensureLibraryVisible(entry.$1);
                                    }
                                  },
                                  onMoveLeft: () {
                                    final i = entry.$1;
                                    if (i <= 0) {
                                      _triggerFocusNode.requestFocus();
                                      return;
                                    }
                                    _focusLibraryAt(i - 1);
                                  },
                                  onMoveRight: () {
                                    final i = entry.$1;
                                    if (i >= _libraryFocusNodes.length - 1) {
                                      _moveFocusToNextAfterLibraries();
                                      return;
                                    }
                                    _focusLibraryAt(i + 1);
                                  },
                                  onPressed: () {
                                    widget.onLibraryTap(entry.$2);
                                    if (!mounted) return;
                                    setState(() => _expanded = false);
                                  },
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}

class _ToolbarLibrariesTriggerButton extends StatefulWidget {
  final String label;
  final bool expanded;
  final bool alwaysExpanded;
  final FocusNode? focusNode;
  final Color? iconColor;
  final VoidCallback? onMoveRight;
  final VoidCallback onPressed;

  const _ToolbarLibrariesTriggerButton({
    super.key,
    required this.label,
    required this.expanded,
    this.alwaysExpanded = false,
    this.focusNode,
    this.iconColor,
    this.onMoveRight,
    required this.onPressed,
  });

  @override
  State<_ToolbarLibrariesTriggerButton> createState() =>
      _ToolbarLibrariesTriggerButtonState();
}

class _ToolbarLibrariesTriggerButtonState
    extends State<_ToolbarLibrariesTriggerButton> {
  final _prefs = GetIt.instance<UserPreferences>();
  bool _focused = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final isLeanback = PlatformDetection.useLeanbackUi;
    final showLabel = _focused || _hovered || widget.alwaysExpanded;

    final Color bgColor;
    final Color fgColor;
    if (isLeanback) {
      final isNeon = ThemeRegistry.active.id == ThemeRegistry.neonPulseId;
      final highlighted = _focused || widget.expanded;
      bgColor = highlighted ? Colors.white : Colors.transparent;
      fgColor = highlighted
          ? Colors.black
          : (widget.iconColor ??
                (isNeon
                    ? AppColorScheme.accent
                    : Colors.white.withValues(alpha: 0.6)));
    } else {
      final focusColor = Color(
        _prefs.get(UserPreferences.focusColor).colorValue,
      );
      final base =
          widget.iconColor ?? AppColorScheme.onSurface.withValues(alpha: 0.6);
      final active = _focused || _hovered || widget.expanded;
      bgColor = active
          ? focusColor.withValues(alpha: 0.18)
          : Colors.transparent;
      fgColor = active ? focusColor : base;
    }

    final hoverEnabled = !isLeanback;
    return MouseRegion(
      onEnter: hoverEnabled
          ? (_) {
              if (mounted && !_hovered) setState(() => _hovered = true);
            }
          : null,
      onExit: hoverEnabled
          ? (_) {
              if (mounted && _hovered) setState(() => _hovered = false);
            }
          : null,
      child: Focus(
        focusNode: widget.focusNode,
        onFocusChange: (focused) {
          if (_focused != focused && mounted) {
            setState(() => _focused = focused);
          }
        },
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent &&
              (event.logicalKey == LogicalKeyboardKey.select ||
                  event.logicalKey == LogicalKeyboardKey.enter)) {
            widget.onPressed();
            return KeyEventResult.handled;
          }
          if (event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.arrowRight &&
              widget.expanded &&
              widget.onMoveRight != null) {
            widget.onMoveRight!.call();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: GestureDetector(
          onTap: widget.onPressed,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOut,
            constraints: const BoxConstraints(minHeight: 44),
            padding: EdgeInsets.symmetric(
              horizontal: showLabel ? 18 : 10,
              vertical: 10,
            ),
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: AppRadius.circular(36),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Image.asset(
                  'assets/icons/clapperboard.png',
                  width: 24,
                  height: 24,
                  color: fgColor,
                  fit: BoxFit.contain,
                ),
                if (showLabel) ...[
                  const SizedBox(width: 10),
                  Text(
                    widget.label,
                    style: TextStyle(
                      color: fgColor,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ToolbarLibraryLabelButton extends StatefulWidget {
  final FocusNode? focusNode;
  final String label;
  final ValueChanged<bool>? onFocusChanged;
  final VoidCallback? onMoveLeft;
  final VoidCallback? onMoveRight;
  final VoidCallback onPressed;

  const _ToolbarLibraryLabelButton({
    super.key,
    this.focusNode,
    required this.label,
    this.onFocusChanged,
    this.onMoveLeft,
    this.onMoveRight,
    required this.onPressed,
  });

  @override
  State<_ToolbarLibraryLabelButton> createState() =>
      _ToolbarLibraryLabelButtonState();
}

class _ToolbarLibraryLabelButtonState
    extends State<_ToolbarLibraryLabelButton> {
  final _prefs = GetIt.instance<UserPreferences>();
  bool _focused = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final isLeanback = PlatformDetection.useLeanbackUi;
    final active = _focused || _hovered;
    final Color bgColor;
    final Color fgColor;
    if (isLeanback) {
      bgColor = _focused ? Colors.white : Colors.transparent;
      fgColor = _focused ? Colors.black : Colors.white;
    } else {
      final focusColor = Color(
        _prefs.get(UserPreferences.focusColor).colorValue,
      );
      bgColor = active
          ? focusColor.withValues(alpha: 0.18)
          : Colors.transparent;
      fgColor = active
          ? focusColor
          : AppColorScheme.onSurface.withValues(alpha: 0.85);
    }

    final hoverEnabled = !isLeanback;
    return MouseRegion(
      onEnter: hoverEnabled
          ? (_) {
              if (mounted && !_hovered) setState(() => _hovered = true);
            }
          : null,
      onExit: hoverEnabled
          ? (_) {
              if (mounted && _hovered) setState(() => _hovered = false);
            }
          : null,
      child: Focus(
        focusNode: widget.focusNode,
        onFocusChange: (focused) {
          if (_focused != focused && mounted) {
            setState(() => _focused = focused);
          }
          widget.onFocusChanged?.call(focused);
        },
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.arrowLeft &&
              widget.onMoveLeft != null) {
            widget.onMoveLeft!.call();
            return KeyEventResult.handled;
          }
          if (event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.arrowRight &&
              widget.onMoveRight != null) {
            widget.onMoveRight!.call();
            return KeyEventResult.handled;
          }
          if (event is KeyDownEvent &&
              (event.logicalKey == LogicalKeyboardKey.select ||
                  event.logicalKey == LogicalKeyboardKey.enter)) {
            widget.onPressed();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: GestureDetector(
          onTap: widget.onPressed,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            curve: Curves.easeOut,
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: active
                ? BoxDecoration(
                    color: bgColor,
                    borderRadius: AppRadius.circular(22),
                  )
                : null,
            child: Text(
              widget.label,
              style: TextStyle(
                color: fgColor,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LibrariesDropdownState extends State<_LibrariesDropdown> {
  final _targetKey = GlobalKey();
  final _layerLink = LayerLink();
  final _buttonFocusNode = FocusNode(debugLabel: 'TopToolbarLibraries');
  final List<FocusNode> _itemFocusNodes = [];
  OverlayEntry? _overlayEntry;
  bool _buttonHovered = false;
  bool _dropdownHovered = false;
  Timer? _hideTimer;
  bool _openToLeft = false;
  double _menuWidth = 220;

  @override
  void initState() {
    super.initState();
    _syncItemFocusNodes();
  }

  @override
  void didUpdateWidget(covariant _LibrariesDropdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncItemFocusNodes();
    if (oldWidget.activeRoute != widget.activeRoute && _overlayEntry != null) {
      _hideDropdown();
    }
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _removeOverlay();
    _buttonFocusNode.dispose();
    for (final node in _itemFocusNodes) {
      node.dispose();
    }
    super.dispose();
  }

  void _syncItemFocusNodes() {
    while (_itemFocusNodes.length < widget.libraries.length) {
      _itemFocusNodes.add(
        FocusNode(
          debugLabel: 'TopToolbarLibraryItem_${_itemFocusNodes.length}',
        ),
      );
    }
    while (_itemFocusNodes.length > widget.libraries.length) {
      _itemFocusNodes.removeLast().dispose();
    }
  }

  bool _hasManagedFocus(FocusNode? node) {
    if (node == null) return false;
    if (identical(node, _buttonFocusNode)) return true;
    return _itemFocusNodes.any((candidate) => identical(candidate, node));
  }

  void _handleManagedFocusChange() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _overlayEntry == null) return;
      final current = FocusManager.instance.primaryFocus;
      if (!_hasManagedFocus(current) && !_buttonHovered && !_dropdownHovered) {
        _hideDropdown();
      }
    });
  }

  void _removeOverlay() {
    InlineBackInterceptor.remove(_closeFromBack);
    _overlayEntry?.remove();
    _overlayEntry = null;
  }

  // The dropdown is an overlay entry rather than a route, so nothing pops it on
  // back. Registering it lets the key close it instead of leaving the page.
  bool _closeFromBack() {
    _hideDropdown(focusButton: true);
    return true;
  }

  double _calculateMenuWidth(BuildContext context, double screenWidth) {
    final baseStyle = (Theme.of(context).textTheme.bodyMedium ??
            const TextStyle())
        .copyWith(
          fontSize: 15,
          fontWeight: FontWeight.w500,
        );
    final textPainter = TextPainter(
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    );
    double maxTextWidth = 0.0;
    for (final lib in widget.libraries) {
      textPainter.text = TextSpan(
        text: lib.name,
        style: baseStyle,
      );
      textPainter.layout();
      if (textPainter.width > maxTextWidth) {
        maxTextWidth = textPainter.width;
      }
    }
    textPainter.dispose();

    const horizontalPadding = 44.0;
    final contentWidth = maxTextWidth + horizontalPadding;
    final maxAllowed = (screenWidth - 24).clamp(140.0, 320.0);
    return contentWidth.clamp(140.0, maxAllowed);
  }

  void _showDropdown({bool focusFirstItem = false}) {
    _hideTimer?.cancel();
    if (_overlayEntry != null) return;

    final screenWidth = MediaQuery.of(context).size.width;
    _menuWidth = _calculateMenuWidth(context, screenWidth);

    final targetBox =
        _targetKey.currentContext?.findRenderObject() as RenderBox?;
    if (targetBox != null) {
      final targetLeft = targetBox.localToGlobal(Offset.zero).dx;
      final wouldOverflowRight = targetLeft + _menuWidth > screenWidth - 8;
      _openToLeft = wouldOverflowRight;
    } else {
      _openToLeft = false;
    }

    _overlayEntry = OverlayEntry(builder: _buildOverlay);
    Overlay.of(context).insert(_overlayEntry!);
    InlineBackInterceptor.push(_closeFromBack);
    setState(() {});

    if (focusFirstItem && _itemFocusNodes.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _overlayEntry != null) {
          _itemFocusNodes.first.requestFocus();
        }
      });
    }
  }

  void _hideDropdown({bool focusButton = false}) {
    _removeOverlay();
    setState(() {});

    if (focusButton) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _buttonFocusNode.requestFocus();
        }
      });
    }
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(milliseconds: 200), () {
      if (!_buttonHovered &&
          !_dropdownHovered &&
          !_hasManagedFocus(FocusManager.instance.primaryFocus)) {
        _hideDropdown();
      }
    });
  }

  Widget _buildOverlay(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;
    final maxMenuHeight = (screenHeight - 120).clamp(220.0, 520.0);

    final content = Align(
      alignment: _openToLeft ? Alignment.topRight : Alignment.topLeft,
      child: MouseRegion(
        onEnter: (_) {
          _dropdownHovered = true;
          _hideTimer?.cancel();
        },
        onExit: (_) {
          _dropdownHovered = false;
          _scheduleHide();
        },
        child: Material(
          color: Colors.transparent,
          child: ClipRRect(
            borderRadius: AppRadius.circular(12),
            child: GlassSettings.blursBackdrop
                ? BackdropFilter(
                    filter: ImageFilter.blur(
                      sigmaX: GlassSettings.capSigma(20),
                      sigmaY: GlassSettings.capSigma(20),
                    ),
                    child: _dropdownContent(maxMenuHeight),
                  )
                : _dropdownContent(maxMenuHeight),
          ),
        ),
      ),
    );

    final follower = CompositedTransformFollower(
      link: _layerLink,
      targetAnchor: _openToLeft ? Alignment.bottomRight : Alignment.bottomLeft,
      followerAnchor: _openToLeft ? Alignment.topRight : Alignment.topLeft,
      offset: const Offset(0, 4),
      child: content,
    );

    if (!PlatformDetection.isMobile) return follower;

    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _hideDropdown(),
          ),
        ),
        follower,
      ],
    );
  }

  Widget _dropdownContent(double maxMenuHeight) {
    final isNeon = ThemeRegistry.active.id == ThemeRegistry.neonPulseId;
    final borderColor = isNeon
        ? AppColorScheme.accent
        : ThemeRegistry.active.borders.chipBorder.color;

    return Container(
      width: _menuWidth,
      constraints: BoxConstraints(
        maxHeight: maxMenuHeight,
      ),
      decoration: BoxDecoration(
        color: widget.surfaceColor,
        borderRadius: AppRadius.circular(12),
        border: Border.all(
          color: borderColor,
          width: 1.2,
        ),
        boxShadow: [
          if (isNeon)
            BoxShadow(
              color: AppColorScheme.accent.withValues(alpha: 0.25),
              blurRadius: 16,
              spreadRadius: 1,
            ),
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.5),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: ScrollConfiguration(
        behavior: const MaterialScrollBehavior().copyWith(scrollbars: false),
        child: ListView(
          shrinkWrap: true,
          padding: EdgeInsets.zero,
          children: widget.libraries.indexed
              .map(
                (entry) => _LibraryDropdownItem(
                  focusNode: _itemFocusNodes[entry.$1],
                  isFirst: entry.$1 == 0,
                  isLast: entry.$1 == widget.libraries.length - 1,
                  name: entry.$2.name,
                  onFocusChanged: (_) => _handleManagedFocusChange(),
                  onMoveUpFromFirst: () => _hideDropdown(focusButton: true),
                  onMoveDown: entry.$1 < widget.libraries.length - 1
                      ? () => _itemFocusNodes[entry.$1 + 1].requestFocus()
                      : null,
                  onMoveUp: entry.$1 > 0
                      ? () => _itemFocusNodes[entry.$1 - 1].requestFocus()
                      : null,
                  onTap: () {
                    _hideDropdown();
                    widget.onLibraryTap(entry.$2);
                  },
                ),
              )
              .toList(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return CompositedTransformTarget(
      key: _targetKey,
      link: _layerLink,
      child: MouseRegion(
        onEnter: (_) {
          _buttonHovered = true;
        },
        onExit: (_) {
          _buttonHovered = false;
          _scheduleHide();
        },
        child: ExpandableIconButton(
          baseColor: widget.iconColor,
          forceExpanded: widget.alwaysExpanded,
          focusNode: _buttonFocusNode,
          onFocusChanged: (_) => _handleManagedFocusChange(),
          onKeyEvent: (_, event) {
            if (event is! KeyDownEvent) return KeyEventResult.ignored;
            if (event.logicalKey == LogicalKeyboardKey.select ||
                event.logicalKey == LogicalKeyboardKey.enter) {
              if (_overlayEntry != null) {
                _hideDropdown();
              } else {
                _showDropdown(focusFirstItem: true);
              }
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          iconBuilder: (size, color) => Image.asset(
            'assets/icons/clapperboard.png',
            width: size,
            height: size,
            color: color,
            fit: BoxFit.contain,
          ),
          label: AppLocalizations.of(context).libraries,
          onPressed: () {
            if (_overlayEntry != null) {
              _hideDropdown();
            } else {
              _showDropdown();
            }
          },
        ),
      ),
    );
  }
}

class _LibraryDropdownItem extends StatefulWidget {
  final FocusNode focusNode;
  final bool isFirst;
  final bool isLast;
  final String name;
  final ValueChanged<bool>? onFocusChanged;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final VoidCallback? onMoveUpFromFirst;
  final VoidCallback onTap;

  const _LibraryDropdownItem({
    required this.focusNode,
    required this.isFirst,
    required this.isLast,
    required this.name,
    this.onFocusChanged,
    this.onMoveUp,
    this.onMoveDown,
    this.onMoveUpFromFirst,
    required this.onTap,
  });

  @override
  State<_LibraryDropdownItem> createState() => _LibraryDropdownItemState();
}

class _LibraryDropdownItemState extends State<_LibraryDropdownItem> {
  final _prefs = GetIt.instance<UserPreferences>();
  bool _isFocused = false;
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final focusColor = Color(_prefs.get(UserPreferences.focusColor).colorValue);
    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: Focus(
        focusNode: widget.focusNode,
        onFocusChange: (focused) {
          setState(() => _isFocused = focused);
          widget.onFocusChanged?.call(focused);
        },
        onKeyEvent: (_, event) {
          if (event is! KeyDownEvent) return KeyEventResult.ignored;
          if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
            if (widget.isFirst) {
              widget.onMoveUpFromFirst?.call();
            } else {
              widget.onMoveUp?.call();
            }
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowDown &&
              !widget.isLast) {
            widget.onMoveDown?.call();
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.select ||
              event.logicalKey == LogicalKeyboardKey.enter) {
            widget.onTap();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: GestureDetector(
          onTap: widget.onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            color: (_isHovered || _isFocused)
                ? focusColor.withValues(alpha: 0.12)
                : Colors.transparent,
            child: Text(
              widget.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: (Theme.of(context).textTheme.bodyMedium ??
                      const TextStyle())
                  .copyWith(
                    color:
                        (_isHovered || _isFocused) ? focusColor : Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                  ),
            ),
          ),
        ),
      ),
    );
  }
}

class TopMusicBar extends StatefulWidget {
  final FocusNode? focusNode;
  const TopMusicBar({super.key, this.focusNode});

  @override
  State<TopMusicBar> createState() => _TopMusicBarState();
}

class _TopMusicBarState extends State<TopMusicBar> {
  final _manager = GetIt.instance<PlaybackManager>();
  final _clientFactory = GetIt.instance<MediaServerClientFactory>();
  StreamSubscription? _playSub;
  StreamSubscription? _queueSub;

  @override
  void initState() {
    super.initState();
    _playSub = _manager.state.playingStream.listen((_) {
      if (mounted) setState(() {});
    });
    _queueSub = _manager.queueService.queueChangedStream.listen((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _playSub?.cancel();
    _queueSub?.cancel();
    super.dispose();
  }

  AggregatedItem? get _currentItem {
    final raw = _manager.queueService.currentItem;
    return raw is AggregatedItem ? raw : null;
  }

  String? _artUrl(AggregatedItem item) =>
      audioArtUrl(item, clientFactory: _clientFactory, maxHeight: 120);

  Widget _buildBarButton({
    required IconData icon,
    required VoidCallback onPressed,
  }) {
    return Focus(
      onKeyEvent: (node, event) {
        if (isActivateKey(event)) {
          onPressed();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Builder(
        builder: (context) {
          final focused = InputModeTracker.showFocusVisuals(
            context,
            Focus.of(context).hasFocus,
          );
          return GestureDetector(
            onTap: onPressed,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 90),
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: focused ? AppColorScheme.onSurface : Colors.transparent,
              ),
              child: AdaptiveIcon(
                icon,
                size: 20,
                color: focused
                    ? AppColorScheme.surface
                    : AppColorScheme.onSurface,
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _wrapPill({required bool isNeon, required Widget child}) {
    final border = isNeon
        ? Border.all(
            color: const Color(0xFF00F0FF), // cyan outline for Neon Pulse!
            width: 1.5,
          )
        : Border.all(
            color: AppColorScheme.onSurface.withValues(alpha: 0.15),
            width: 1.0,
          );
    if (AppColorScheme.isGlass) {
      return Container(
        decoration: BoxDecoration(
          borderRadius: AppRadius.circular(24),
          border: border,
        ),
        child: GlassSurface(
          cornerRadius: 24,
          reinforced: true,
          fallbackColor: Colors.transparent,
          child: child,
        ),
      );
    }
    return Container(
      decoration: BoxDecoration(
        color:
            OverlayColorPalette.resolveColor(
              GetIt.instance<UserPreferences>().get(
                UserPreferences.navbarColor,
              ),
            ).withValues(
              alpha:
                  GetIt.instance<UserPreferences>().get(
                    UserPreferences.navbarOpacity,
                  ) /
                  100.0,
            ),
        borderRadius: AppRadius.circular(24),
        border: border,
      ),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final item = _currentItem;
    if (item == null || !item.isAudioLike) {
      return const SizedBox.shrink();
    }

    final isPlaying = _manager.state.isPlaying;
    final artUrl = _artUrl(item);
    final artist = item.artists.isNotEmpty
        ? item.artists.join(', ')
        : item.albumArtist ?? '';
    final displayText = artist.isNotEmpty
        ? '${item.name} - $artist'
        : item.name;
    final titleStyle = TextStyle(
      color: AppColorScheme.onSurface,
      fontSize: 13,
      fontWeight: FontWeight.w600,
    );
    // The text already grows with the UI scale, so the cap on it does too.
    final titleMaxWidth =
        _kMusicBarTitleMaxWidth *
        GetIt.instance<UserPreferences>()
            .get(UserPreferences.desktopUiScale)
            .scaleFactor;
    final isNeon = ThemeRegistry.active.id == ThemeRegistry.neonPulseId;

    return Center(
      child: _wrapPill(
        isNeon: isNeon,
        child: Focus(
          focusNode: widget.focusNode,
          canRequestFocus: false,
          child: FocusTraversalGroup(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ClipRRect(
                    borderRadius: AppRadius.circular(6),
                    child: SizedBox(
                      width: 32,
                      height: 32,
                      child: artUrl != null
                          ? OfflineAwareImage(
                              imageUrl: artUrl,
                              fit: BoxFit.cover,
                            )
                          : Container(
                              color: AppColorScheme.onSurface.withValues(
                                alpha: 0.1,
                              ),
                              child: Icon(
                                Icons.music_note,
                                size: 16,
                                color: AppColorScheme.onSurface.withValues(
                                  alpha: 0.6,
                                ),
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  // Focusable, not just tappable: a remote cannot tap, and
                  // this title is the only way back to the player. Same focus
                  // treatment as the transport buttons beside it.
                  Flexible(
                    child: Focus(
                      onKeyEvent: (node, event) {
                        if (isActivateKey(event)) {
                          appRouter.push(Destinations.audioPlayer);
                          return KeyEventResult.handled;
                        }
                        return KeyEventResult.ignored;
                      },
                      child: Builder(
                        builder: (context) {
                          final focused = InputModeTracker.showFocusVisuals(
                            context,
                            Focus.of(context).hasFocus,
                          );
                          return MouseRegion(
                            cursor: SystemMouseCursors.click,
                            child: GestureDetector(
                              onTap: () =>
                                  appRouter.push(Destinations.audioPlayer),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 90),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  borderRadius: AppRadius.circular(12),
                                  color: focused
                                      ? AppColorScheme.onSurface.withValues(
                                          alpha: 0.22,
                                        )
                                      : Colors.transparent,
                                ),
                                child: PlatformDetection.useMobileUi
                                    ? Text(
                                        displayText,
                                        style: titleStyle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      )
                                    : ConstrainedBox(
                                        constraints: BoxConstraints(
                                          maxWidth: titleMaxWidth,
                                        ),
                                        child: MarqueeText(
                                          text: displayText,
                                          style: titleStyle,
                                        ),
                                      ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  const SizedBox(width: 20),
                  _buildBarButton(
                    icon: Icons.skip_previous,
                    onPressed: _manager.previous,
                  ),
                  const SizedBox(width: 4),
                  _buildBarButton(
                    icon: isPlaying ? Icons.pause : Icons.play_arrow,
                    onPressed: isPlaying ? _manager.pause : _manager.resume,
                  ),
                  const SizedBox(width: 4),
                  _buildBarButton(
                    icon: Icons.skip_next,
                    onPressed: _manager.next,
                  ),
                  const SizedBox(width: 4),
                  _buildBarButton(
                    icon: Icons.stop,
                    onPressed: () =>
                        unawaited(_manager.stop(userInitiated: true)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// VJOD 5.7: Quick Connect is offered in the avatar menu on every screen,
/// the TV included, as soon as the server is a Jellyfin.
bool vjodOffersQuickConnect() {
  try {
    return GetIt.instance<MediaServerClient>().serverType == ServerType.jellyfin;
  } catch (_) {
    return false;
  }
}
