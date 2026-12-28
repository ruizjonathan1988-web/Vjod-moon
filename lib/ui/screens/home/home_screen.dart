import 'dart:async';
import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:flutter/gestures.dart';

import 'package:flutter/foundation.dart'
    show kIsWeb, listEquals, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:moonfin/util/language_matching.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:moonfin_native_video/moonfin_native_video.dart';
import 'package:playback_core/playback_core.dart';
import 'package:server_core/server_core.dart' hide ImageType;
import 'package:window_manager/window_manager.dart';

import '../../widgets/vjod/vjod_section.dart';
import '../../../data/services/vjod/ma_tv_alerts.dart';
import '../../../data/services/vjod/vjod_alerts.dart';
import '../../../data/services/vjod/item_prefetch.dart';
import '../../../data/services/vjod/replay_alerts.dart';
import '../../../data/services/vjod/provider_catalog_refresher.dart';
import '../../../data/services/vjod/web_iptv.dart';
import '../../../data/models/aggregated_item.dart';
import '../../../data/models/home_row.dart';
import '../../../data/repositories/mdblist_repository.dart';
import '../../../data/repositories/seerr_repository.dart';
import '../../widgets/seerr/seerr_shortcuts.dart';
import '../../widgets/vjod/vjod_widgets.dart';
import '../../widgets/vjod/provider_play.dart' show openProviderFiche;
import '../../widgets/seerr/seerr_for_you_sheet.dart';
import '../../widgets/card_highlights.dart';
import '../../widgets/floating_notification.dart';
import '../taste/taste_questionnaire_screen.dart';
import '../taste/taste_check_in_screen.dart';
import '../tonight/tonight_screen.dart';
import '../../../data/services/seerr/my_requests.dart';
import '../../../data/services/home_highlights.dart';
import '../../../data/services/background_service.dart';
import '../../widgets/modern_row.dart';
import '../../../data/services/theme_music_service.dart';
import '../../../data/services/media_server_client_factory.dart';
import '../../../data/services/plugin_sync_service.dart';
import '../../../data/services/user_data_sync.dart';
import '../../../data/services/connectivity_service.dart';
import '../../../data/services/log_service.dart';
import '../../../data/utils/media_type_badges.dart';
import '../../../l10n/app_localizations.dart';
import '../../../playback/appletv_preview_player.dart';
import '../../../playback/inline_preview_engine.dart';
import '../../../playback/media3_player_backend.dart';
import '../../../playback/mpv_client_certificate.dart';
import '../../../preference/home_section_config.dart';
import '../../../data/services/vjod/vjod_collections.dart';
import '../../widgets/offline_aware_image.dart';
import '../../../data/services/seerr/seerr_api_models.dart';
import '../../../data/services/vjod/vjod_collection_service.dart';
import '../../../preference/preference_constants.dart';
import '../../../preference/user_preferences.dart';
import '../../widgets/exit_confirmation_dialog.dart';
import '../../widgets/overlay_sheet.dart';
import '../../navigation/tab_scroll_memory.dart';
import '../../widgets/quick_return_wrapper.dart';
import '../../../util/games/recent_games.dart';
import '../../../util/app_exit.dart';
import '../../../util/global_shortcut_focus.dart';
import '../../widgets/focus/context_menu_sheet.dart';
import '../../widgets/focus/locked_focus_row.dart';
import '../../../util/focus/dpad_keys.dart';
import '../../../util/focus/input_mode_tracker.dart';
import '../../../util/focus/scroll_utils.dart';
import '../../../util/artwork_request_size.dart';
import '../../../util/device_performance.dart';
import '../../../util/platform_detection.dart';
import '../../../util/server_url.dart';
import '../../../util/tmdb_thumb.dart';
import '../../navigation/app_router.dart';
import '../../navigation/destinations.dart';
import '../../../data/models/media_bar_slide_item.dart';
import '../../../data/models/media_bar_state.dart';
import '../../../data/viewmodels/media_bar_view_model.dart';
import '../../widgets/grid_button_card.dart';
import '../../widgets/info_area.dart';
import '../../widgets/left_sidebar.dart';
import '../../widgets/library_row.dart';
import '../../widgets/media_bar.dart';
import '../../widgets/mediabar/banner_media_bar.dart';
import '../../widgets/mediabar/media_bar_shelf.dart';
import '../../widgets/image_source.dart';
import '../../widgets/media_card.dart';
import '../../widgets/selector_builder.dart';
import '../../widgets/bottom_nav/bottom_navbar.dart';
import '../../widgets/navigation_layout.dart';
import '../../layout/screen_form.dart';
import '../../widgets/responsive_layout.dart';
import '../../widgets/seasonal/seasonal_effects.dart';
import '../../widgets/settings/settings_panel.dart';
import '../../widgets/top_toolbar.dart';
import '../../navigation/home_refresh_bus.dart';
import '../../widgets/bounded_network_image.dart';
import '../../widgets/fullscreen_backdrop_switcher.dart';
import '../../navigation/route_lifecycle_observer.dart';
import '../../util/home_row_title_localizer.dart';
import '../../../util/game_library.dart';
import 'home_row_prefetch.dart';
import 'home_list_moved.dart';
import 'home_row_shift.dart';
import 'home_view_model.dart';
import '../../widgets/seerr/seerr_genre_label.dart';
import '../../widgets/skeleton/skeleton_home_row.dart';
import '../../widgets/skeleton/skeleton_shimmer.dart';
import '../../../data/services/vjod/iptv_progress.dart';
import '../../../util/startup_timeline.dart';
import '../../../data/services/vjod/provider_catalog_access.dart' show currentProviderCatalog;
import '../../widgets/vjod/vjod_whats_new.dart';
import '../../widgets/vjod/vjod_wide_card.dart';
import '../vjod/noel_screen.dart' show maybeShowNoel;
import '../vjod/vjod_year_screen.dart' show maybeShowVjodYear;
import '../vjod_tv/ma_tv_recordings_screen.dart' show recordingRoute, resumeRecording;
import '../vjod_tv/ma_tv_replay_screen.dart' show openReplayCard, resumeReplay;
import '../vjod_tv/ma_tv_open.dart';
import '../vjod_tv/ma_tv_widgets.dart' show MaTvColors;
import '../../../data/services/vjod/ma_tv_replay.dart' show ReplayOrder;
import '../../../util/vjod_light.dart';
import '../../../util/vjod_text.dart';
import '../../../util/while_seen.dart';
import '../../widgets/games/vjod_game_art.dart';
import '../../widgets/vjod/vjod_plank.dart';
import '../../widgets/vjod/vjod_shelf.dart' show vjodPlankScale;
import '../../widgets/vjod/vjod_title_kind.dart';
import 'home_arrange.dart';

Color get _homeBackground => AppColorScheme.background;

/// How far the rows have to scroll before the return is worth offering.
const _kHomeStartThreshold = 20.0;

/// Room for the title, subtitle and gaps that sit under classic card artwork.
const _classicCardMetadataHeight = 50.0;

/// How far a focused card grows past the top of its row. The scale is anchored
/// at the bottom of the artwork, so all of the growth goes upward.
double _focusHeadroom(double imageHeight, bool cardExpansion) =>
    cardExpansion && !PlatformDetection.useMobileUi
    ? imageHeight * (MediaCard.focusScale - 1)
    : 0.0;

/// Clips inactive Classic rows where they pass behind the pinned info area.
///
/// The focused row must remain complete: it is the user's active navigation
/// target, and clipping its artwork can leave only the card metadata visible.
/// [isFocused] means the row holds focus. A mouse scroll makes the row nearest
/// the top the active one without focusing it, so that row still passes
/// behind the info area like the rest.
@visibleForTesting
double classicHomeRowOverlayClipTop({
  required bool isFocused,
  required double rowViewportTop,
  required double rowExtent,
  required double overlayBottom,
}) {
  if (isFocused) return 0.0;
  return (overlayBottom - rowViewportTop).clamp(0.0, rowExtent);
}

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @visibleForTesting
  static bool isRowModern(HomeRow row, UserPreferences prefs) =>
      _ContentRowsState._isRowModern(row, prefs);

  @visibleForTesting
  static bool isModernMyMediaStatic(HomeRow row, UserPreferences prefs) =>
      _ContentRowsState._isModernMyMediaStatic(row, prefs);

  @visibleForTesting
  static ImageType homeRowImageTypeForRow(HomeRow row, UserPreferences prefs) =>
      _ContentRowsState._homeRowImageTypeForRow(row, prefs);

  @override
  Widget build(BuildContext context) {
    return const ResponsiveLayout(
      mobileBody: _HomeShell(),
      tvBody: _HomeShell(),
    );
  }
}

class _HomeShell extends StatefulWidget {
  const _HomeShell();

  @override
  State<_HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<_HomeShell>
    with WidgetsBindingObserver, RouteAware {
  final _backgroundService = GetIt.instance<BackgroundService>();
  final _userPrefs = GetIt.instance<UserPreferences>();
  final _themeMusicService = GetIt.instance<ThemeMusicService>();
  final _pluginSyncService = GetIt.instance<PluginSyncService>();
  final _connectivity = GetIt.instance.isRegistered<ConnectivityService>()
      ? GetIt.instance<ConnectivityService>()
      : null;
  bool _lastCanReachServer = true;
  late final HomeViewModel _viewModel;

  final ValueNotifier<AggregatedItem?> _selectedItemNotifier = ValueNotifier(null);
  final GlobalKey<_ContentRowsState> _contentRowsKey =
      GlobalKey<_ContentRowsState>();
  final ValueNotifier<String?> _backdropUrlNotifier = ValueNotifier(null);
  Timer? _selectionDebounce;
  Timer? _backdropDebounce;
  Timer? _hoverPauseTimer;
  StreamSubscription<String?>? _backgroundSub;
  final ValueNotifier<bool> _isHoverPausedNotifier = ValueNotifier(false);
  final ValueNotifier<bool> _isScrolledToTopNotifier = ValueNotifier(true);
  String _lastSectionsJson = '';
  bool _lastMultiServer = false;
  bool _lastMergeContinueWatchingNextUp = false;
  String _lastHiddenCW = '{}';
  String _lastHiddenNU = '{}';
  String _lastBlockedParentalRatings = '';
  bool _themeMusicRegistered = false;
  String? _lastObservedPath;
  ModalRoute<dynamic>? _observedRoute;

  bool _lastEnableRadarrCalendar = false;
  bool _lastEnableSonarrCalendar = false;
  bool _lastKidsMode = false;
  bool _lastMergeRadarrSonarrCalendars = false;
  bool _lastRadarrCalendarShowCinema = true;
  bool _lastRadarrCalendarShowDigital = true;
  bool _lastRadarrCalendarShowPhysical = true;
  bool _lastRadarrCalendarShowDate = true;
  bool _lastSonarrCalendarShowEpisodeInfo = true;
  bool _lastSonarrCalendarShowDate = true;

  static const _selectionDelay = Duration(milliseconds: 150);
  static const _backdropDelay = Duration(milliseconds: 200);

  final _whileSeen = WhileSeen();

  /// What is on television and the match under way change while Home stays
  /// open, or while the viewer is elsewhere.
  void _refreshLiveRows() {
    unawaited(
      _viewModel.refreshLiveRows(olderThan: const Duration(minutes: 2)),
    );
    // Asks nothing unless the banner's last answer never came.
    unawaited(_viewModel.mediaBarViewModel.load());
  }

  @override
  void initState() {
    super.initState();
    InlineBackInterceptor.push(_backToTabs);
    _viewModel = GetIt.instance<HomeViewModel>();
    _whileSeen.every(const Duration(minutes: 4), _refreshLiveRows);
    _whileSeen.every(const Duration(minutes: 2), _askPluginAgain);
    _viewModel.whenSeen = _whileSeen.run;
    // The IPTV provider's catalogue loads only once home and its artwork are
    // up, then refreshes daily.
    ProviderCatalogRefresher.start(homeReady: () => !_viewModel.isLoading);
    // Web only: says once why the IPTV catalogue is missing (Ma TV in http://).
    if (kIsWeb) {
      ProviderCatalogRefresher.webMaTvAddress.addListener(_onWebMaTvAddress);
    }
    // Alertes de Ma TV (nuit ratée, compte qui expire…), pour l'administrateur.
    MaTvAlerts.start();
    VjodAlerts.start();
    // « Nouvel épisode » des émissions suivies, sur le téléphone (VJOD 4.28).
    ReplayAlerts.start();
    // Once after an update: what the new VJOD version brings.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(() async {
          await maybeShowVjodWhatsNew(context);
          // De mi-décembre à mi-janvier : « Ton année VJOD est prête ! ».
          if (mounted) await maybeShowVjodYear(context);
          // Pendant les fêtes, une fois par jour : « Joyeux Noël ».
          if (mounted) await maybeShowNoel(context);
        }());
      }
    });
    WidgetsBinding.instance.addObserver(this);
    appRouter.routerDelegate.addListener(_onRouteChanged);
    _lastObservedPath = appRouter.routerDelegate.currentConfiguration.uri.path;
    homeRefreshBus.addListener(_onHomeRefreshRequested);
    userDataSync.addListener(_onUserDataChanged);
    _backgroundSub = _backgroundService.backgroundStream.listen((url) {
      if (mounted) _backdropUrlNotifier.value = url;
    });
    _backdropUrlNotifier.value = _backgroundService.currentUrl;

    _lastSectionsJson = _userPrefs.get(UserPreferences.homeSectionsJson);
    _lastMultiServer = _userPrefs.get(
      UserPreferences.enableMultiServerLibraries,
    );
    _lastMergeContinueWatchingNextUp = _userPrefs.get(
      UserPreferences.mergeContinueWatchingNextUp,
    );
    _lastHiddenCW = _userPrefs.get(UserPreferences.hiddenContinueWatchingItems);
    _lastHiddenNU = _userPrefs.get(UserPreferences.hiddenNextUpSeries);
    _lastBlockedParentalRatings = _userPrefs.get(
      UserPreferences.blockedParentalRatings,
    );
    _lastKidsMode = _userPrefs.get(UserPreferences.kidsModeEnabled);
    _lastEnableRadarrCalendar = _userPrefs.get(UserPreferences.enableRadarrCalendar);
    _lastEnableSonarrCalendar = _userPrefs.get(UserPreferences.enableSonarrCalendar);
    _lastMergeRadarrSonarrCalendars = _userPrefs.get(UserPreferences.mergeRadarrSonarrCalendars);
    _lastRadarrCalendarShowCinema = _userPrefs.get(UserPreferences.radarrCalendarShowCinema);
    _lastRadarrCalendarShowDigital = _userPrefs.get(UserPreferences.radarrCalendarShowDigital);
    _lastRadarrCalendarShowPhysical = _userPrefs.get(UserPreferences.radarrCalendarShowPhysical);
    _lastRadarrCalendarShowDate = _userPrefs.get(UserPreferences.radarrCalendarShowDate);
    _lastSonarrCalendarShowEpisodeInfo = _userPrefs.get(UserPreferences.sonarrCalendarShowEpisodeInfo);
    _lastSonarrCalendarShowDate = _userPrefs.get(UserPreferences.sonarrCalendarShowDate);

    _userPrefs.addListener(_onPrefsChanged);
    _lastCanReachServer = _connectivity?.canReachServer ?? true;
    _connectivity?.addListener(_onServerReachabilityChanged);
    _maybeRegisterThemeMusic();
    StartupTimeline.mark('Accueil affiché');
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => StartupTimeline.mark(
        "Accueil dessiné (${_viewModel.rows.where((r) => r.items.isNotEmpty).length} rangées pleines)",
      ),
    );
    unawaited(
      _viewModel.loadForScreen(asked: homeRefreshBus.consumePending()),
    );
  }

  /// The rows on screen were built before the watched state changed, so patch
  /// them rather than refetch.
  void _onUserDataChanged() {
    if (!mounted) return;
    _viewModel.applyUserDataChanges();
  }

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

  /// Shown once per visit, in a browser only.
  static bool _webCatalogWarned = false;

  void _onWebMaTvAddress() {
    final url = ProviderCatalogRefresher.webMaTvAddress.value;
    if (_webCatalogWarned || !mounted || !webCatalogShouldWarn(url)) return;
    final getIt = GetIt.instance;
    if (getIt.isRegistered<UserPreferences>() &&
        getIt<UserPreferences>().get(UserPreferences.kidsModeEnabled)) {
      return;
    }
    _webCatalogWarned = true;
    FloatingNotification.show(
      context,
      'Catalogue IPTV',
      webCatalogHttpMessage,
      null,
      icon: Icons.lock_open_rounded,
    );
  }

  @override
  void dispose() {
    if (_viewModel.whenSeen == _whileSeen.run) _viewModel.whenSeen = null;
    _whileSeen.dispose();
    InlineBackInterceptor.remove(_backToTabs);
    ProviderCatalogRefresher.webMaTvAddress.removeListener(_onWebMaTvAddress);
    if (_observedRoute != null) {
      routeLifecycleObserver.unsubscribe(this);
      _observedRoute = null;
    }
    appRouter.routerDelegate.removeListener(_onRouteChanged);
    homeRefreshBus.removeListener(_onHomeRefreshRequested);
    userDataSync.removeListener(_onUserDataChanged);
    WidgetsBinding.instance.removeObserver(this);
    _selectionDebounce?.cancel();
    _backdropDebounce?.cancel();
    _hoverPauseTimer?.cancel();
    _backgroundSub?.cancel();
    _selectedItemNotifier.dispose();
    _backdropUrlNotifier.dispose();
    _isHoverPausedNotifier.dispose();
    _isScrolledToTopNotifier.dispose();
    _userPrefs.removeListener(_onPrefsChanged);
    _connectivity?.removeListener(_onServerReachabilityChanged);
    if (_themeMusicRegistered) {
      _themeMusicService.unregisterDetailScreen(this);
      _themeMusicRegistered = false;
    }
    super.dispose();
  }


  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _viewModel.appShown();
      if (HomeViewModel.resumeNeedsFullRefresh(
        lastFullLoad: _viewModel.lastFullLoadAt,
        now: DateTime.now(),
      )) {
        _viewModel.refresh(preserveExisting: true, lazily: true);
      } else {
        unawaited(_viewModel.refreshResumeAndNextUp());
        _refreshLiveRows();
      }
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        (state == AppLifecycleState.inactive &&
            !PlatformDetection.isDesktop &&
            !PlatformDetection.isWeb)) {
      if (state != AppLifecycleState.inactive) _viewModel.appHidden();
      _themeMusicService.fadeOutAndStop();
    }
  }

  void _onHomeRefreshRequested() {
    if (!mounted) return;
    _viewModel.refresh(
      newMediaBar: homeRefreshBus.consumeNewMediaBar(),
      newSectionsOnly: homeRefreshBus.consumeNewSectionsOnly(),
    );
  }

  void _onServerReachabilityChanged() {
    final canReach = _connectivity?.canReachServer ?? true;
    final reloads = HomeViewModel.reloadsOnReachability(
      canReachServer: canReach,
      couldReachServer: _lastCanReachServer,
    );
    _lastCanReachServer = canReach;
    // The app itself asks Home to reload, either way the server goes.
    if (!reloads || !mounted) return;
    _askPluginAgain();
  }

  /// The few tries made at sign-in may all have missed: without others,
  /// nothing of Seerr shows until the next launch. Asks nothing once the
  /// server has answered.
  void _askPluginAgain() {
    if (!(_connectivity?.canReachServer ?? true) ||
        !GetIt.instance.isRegistered<MediaServerClient>()) {
      return;
    }
    unawaited(() async {
      final seerrCameUp = await _pluginSyncService.askAgain(
        GetIt.instance<MediaServerClient>(),
      );
      if (seerrCameUp && mounted) {
        await _viewModel.refresh(newSectionsOnly: true);
      }
    }());
  }

  void _onPrefsChanged() {
    if (!mounted) return;
    final currentJson = _userPrefs.get(UserPreferences.homeSectionsJson);
    final currentMultiServer = _userPrefs.get(
      UserPreferences.enableMultiServerLibraries,
    );
    final currentMergeContinueWatchingNextUp = _userPrefs.get(
      UserPreferences.mergeContinueWatchingNextUp,
    );
    final currentBlocked = _userPrefs.get(
      UserPreferences.blockedParentalRatings,
    );
    final currentHiddenCW = _userPrefs.get(UserPreferences.hiddenContinueWatchingItems);
    final currentHiddenNU = _userPrefs.get(UserPreferences.hiddenNextUpSeries);
    final currentEnableRadarr = _userPrefs.get(UserPreferences.enableRadarrCalendar);
    final currentEnableSonarr = _userPrefs.get(UserPreferences.enableSonarrCalendar);
    final currentMerge = _userPrefs.get(UserPreferences.mergeRadarrSonarrCalendars);
    final currentShowCinema = _userPrefs.get(UserPreferences.radarrCalendarShowCinema);
    final currentShowDigital = _userPrefs.get(UserPreferences.radarrCalendarShowDigital);
    final currentShowPhysical = _userPrefs.get(UserPreferences.radarrCalendarShowPhysical);
    final currentShowDate = _userPrefs.get(UserPreferences.radarrCalendarShowDate);
    final currentShowEpisodeInfo = _userPrefs.get(UserPreferences.sonarrCalendarShowEpisodeInfo);
    final currentShowSonarrDate = _userPrefs.get(UserPreferences.sonarrCalendarShowDate);

    if (currentJson != _lastSectionsJson ||
        currentMultiServer != _lastMultiServer ||
        currentMergeContinueWatchingNextUp != _lastMergeContinueWatchingNextUp ||
        currentBlocked != _lastBlockedParentalRatings ||
        currentHiddenCW != _lastHiddenCW ||
        currentHiddenNU != _lastHiddenNU ||
        currentEnableRadarr != _lastEnableRadarrCalendar ||
        currentEnableSonarr != _lastEnableSonarrCalendar ||
        currentMerge != _lastMergeRadarrSonarrCalendars ||
        currentShowCinema != _lastRadarrCalendarShowCinema ||
        currentShowDigital != _lastRadarrCalendarShowDigital ||
        currentShowPhysical != _lastRadarrCalendarShowPhysical ||
        currentShowDate != _lastRadarrCalendarShowDate ||
        currentShowEpisodeInfo != _lastSonarrCalendarShowEpisodeInfo ||
        currentShowSonarrDate != _lastSonarrCalendarShowDate) {
      _lastSectionsJson = currentJson;
      _lastMultiServer = currentMultiServer;
      _lastMergeContinueWatchingNextUp = currentMergeContinueWatchingNextUp;
      _lastBlockedParentalRatings = currentBlocked;
      _lastHiddenCW = currentHiddenCW;
      _lastHiddenNU = currentHiddenNU;
      _lastEnableRadarrCalendar = currentEnableRadarr;
      _lastEnableSonarrCalendar = currentEnableSonarr;
      _lastMergeRadarrSonarrCalendars = currentMerge;
      _lastRadarrCalendarShowCinema = currentShowCinema;
      _lastRadarrCalendarShowDigital = currentShowDigital;
      _lastRadarrCalendarShowPhysical = currentShowPhysical;
      _lastRadarrCalendarShowDate = currentShowDate;
      _lastSonarrCalendarShowEpisodeInfo = currentShowEpisodeInfo;
      _lastSonarrCalendarShowDate = currentShowSonarrDate;

      _viewModel.refresh();
    }
    final kidsMode = _userPrefs.get(UserPreferences.kidsModeEnabled);
    if (kidsMode != _lastKidsMode) {
      _lastKidsMode = kidsMode;
      // Kids Mode lets few rows through: none of the others may stay on screen
      // while the new ones load.
      _viewModel.refresh(preserveExisting: false);
    }
    _maybeRegisterThemeMusic();
    // Under another page, one redraw on the way back does for them all.
    _whileSeen.run(_redraw);
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  void onItemSelected(
      AggregatedItem? item, {
        bool preserveBackground = false,
      }) {
    _selectionDebounce?.cancel();
    _selectionDebounce = Timer(_selectionDelay, () {
      if (!mounted) return;
      _selectedItemNotifier.value = item;
      _isHoverPausedNotifier.value = true;

      _hoverPauseTimer?.cancel();
      _hoverPauseTimer = Timer(const Duration(seconds: 15), () {
        if (mounted) _isHoverPausedNotifier.value = false;
      });

      _backdropDebounce?.cancel();

      if (!preserveBackground) {
        _backdropDebounce = Timer(_backdropDelay, () {
          _backgroundService.setBackground(
            item,
            context: BlurContext.browsing,
          );
        });
      }

      _maybePlayThemeMusic(item);
    });
  }

  void _maybeRegisterThemeMusic() {
    final shouldRegister =
        !PlatformDetection.isMobile &&
        _userPrefs.get(UserPreferences.themeMusicEnabled) &&
        _userPrefs.get(UserPreferences.themeMusicOnHomeRows);
    if (shouldRegister && !_themeMusicRegistered) {
      _themeMusicService.registerDetailScreen(this);
      _themeMusicRegistered = true;
    } else if (!shouldRegister && _themeMusicRegistered) {
      _themeMusicService.unregisterDetailScreen(this);
      _themeMusicRegistered = false;
    }
  }

  void _maybePlayThemeMusic(AggregatedItem? item) {
    _maybeRegisterThemeMusic();
    if (!_isHomeRouteActive()) {
      _themeMusicService.fadeOutAndStop();
      return;
    }
    if (!_themeMusicRegistered) {
      _themeMusicService.fadeOutAndStop();
      return;
    }
    if (item == null) {
      _themeMusicService.fadeOutAndStop();
      return;
    }
    _themeMusicService.playForItem(item);
  }

  bool _isHomeRouteActive() {
    final path = appRouter.routerDelegate.currentConfiguration.uri.path;
    return path == Destinations.home ||
        path.startsWith('${Destinations.home}/');
  }

  void _onRouteChanged() {
    if (!mounted) return;
    final path = appRouter.routerDelegate.currentConfiguration.uri.path;
    if (path == _lastObservedPath) return;
    _lastObservedPath = path;

    final onHome = _isHomeRouteActive();
    if (!onHome) {
      if (_themeMusicRegistered) {
        _themeMusicService.unregisterDetailScreen(this);
        _themeMusicRegistered = false;
      }
      _themeMusicService.fadeOutAndStop();
      return;
    }

    _maybeRegisterThemeMusic();
    if (_selectedItemNotifier.value != null) {
      _maybePlayThemeMusic(_selectedItemNotifier.value);
    }
  }

  @override
  void didPushNext() {
    _contentRowsKey.currentState?.noteLeavingHome();
    if (_themeMusicRegistered) {
      _themeMusicService.unregisterDetailScreen(this);
      _themeMusicRegistered = false;
    }
    _themeMusicService.fadeOutAndStop();
    _contentRowsKey.currentState?._finishSharedPreview(releaseResources: true);
  }

  @override
  void didPopNext() {
    if (!_isHomeRouteActive()) {
      _themeMusicService.fadeOutAndStop();
      return;
    }
    // Only the resume / next-up rows can change from viewing an item, so a
    // lightweight in-place refresh keeps every other row (its paginated items,
    // scroll offset, and focus) intact. A full refresh still runs on the Home
    // button and pull-to-refresh. The refresh can remove a row that refetched
    // empty, so once it lands, re-assert focus in case it held the focused row.
    Future.delayed(const Duration(milliseconds: 300), () async {
      if (!mounted) return;
      _refreshLiveRows();
      await _viewModel.refreshResumeAndNextUp();
      if (!mounted) return;
      _contentRowsKey.currentState?.ensureFocusAfterReturnRefresh();
    });
    _contentRowsKey.currentState?.reassertNavigationCallbacks();
    _contentRowsKey.currentState?.restoreReturnFocus();
    _maybeRegisterThemeMusic();
    if (_selectedItemNotifier.value != null) {
      _maybePlayThemeMusic(_selectedItemNotifier.value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final backdropEnabled = _userPrefs.get(UserPreferences.backdropEnabled);
    final blurAmount = _userPrefs
        .get(UserPreferences.browsingBackgroundBlurAmount)
        .toDouble();
    final seasonalEffect = UserPreferences.normalizeSeasonalSurprise(
      _userPrefs.get(UserPreferences.seasonalSurprise),
    );
    final mediaBarMode = UserPreferences.normalizeMediaBarMode(
      _userPrefs.get(UserPreferences.mediaBarMode),
    );
    final useMakdBackdropFx =
        PlatformDetection.useMobileUi &&
        mediaBarMode == UserPreferences.mediaBarModeMakd;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_backToTabs()) return;
        _showExitConfirmation(context);
      },
      child: Scaffold(
        backgroundColor: _homeBackground,
        body: NavigationLayout(
          activeRoute: Destinations.home,
          child: QuickReturnWrapper(
            isAtStart: _isScrolledToTopNotifier,
            onReturn: () => _contentRowsKey.currentState?.returnToTop(),
            child: Stack(
              fit: StackFit.expand,
              children: [
                // VJOD keeps the rows on the page's own near-black, like the
                // mock-up; a blurred backdrop would tint them violet or brown.
                if (backdropEnabled &&
                    mediaBarMode != UserPreferences.mediaBarModeVjod)
                  ValueListenableBuilder<String?>(
                    valueListenable: _backdropUrlNotifier,
                    builder: (context, url, _) {
                      return _Backdrop(
                        url: url,
                        blurAmount: blurAmount,
                        useMakdBackdropFx: useMakdBackdropFx,
                      );
                    },
                  ),
                const _GradientScrim(),
                // La couleur de l'onglet, comme dans le menu.
                if (mediaBarMode == UserPreferences.mediaBarModeVjod)
                  const VjodSectionGlow(VjodSection.accueil),
                Positioned.fill(
                  child: _ContentRows(
                    key: _contentRowsKey,
                    viewModel: _viewModel,
                    mediaBarViewModel: _viewModel.mediaBarViewModel,
                    prefs: _userPrefs,
                    selectedItemNotifier: _selectedItemNotifier,
                    onItemSelected: onItemSelected,
                    isHoverPausedNotifier: _isHoverPausedNotifier,
                    isScrolledToTopNotifier: _isScrolledToTopNotifier,
                    onScrolledToTopChanged: (atTop) {
                      if (atTop != _isScrolledToTopNotifier.value) {
                        _isScrolledToTopNotifier.value = atTop;
                      }
                    },
                  ),
                ),
                if (seasonalEffect != UserPreferences.seasonalNone)
                  Positioned.fill(
                    child: SeasonalEffectsHost(
                      effect: seasonalEffect,
                      density: _userPrefs.get(UserPreferences.seasonalDensity),
                      reducedFrameRate:
                          _userPrefs.resolveInterfaceTier() ==
                          DevicePerformanceTier.reduced,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Back on the Accueil climbs before it leaves: first to the top of the
  /// page, then (with a remote or keyboard) to the tabs, and only then to
  /// « Quitter VJOD ? ».
  bool _backToTabs() {
    if (!mounted || !_isHomeRouteActive()) return false;
    if (ModalRoute.of(context)?.isCurrent == false) return false;
    if (!_isScrolledToTopNotifier.value) {
      _contentRowsKey.currentState?.returnToTop();
      return true;
    }
    if (PlatformDetection.useMobileUi) return false;
    final inTabs = NavigationLayout.chromeFocusRoots.any((n) => n.hasFocus);
    if (inTabs) return false;
    return NavigationLayout.focusNavbar();
  }

  Future<void> _showExitConfirmation(BuildContext context) async {
    if (!_userPrefs.get(UserPreferences.confirmExit)) {
      await AppExit.closeApp();
      return;
    }
    final navContext = appRouter.routerDelegate.navigatorKey.currentContext;
    await showExitConfirmationDialog(navContext ?? context);
  }
}

class _GradientScrim extends StatelessWidget {
  const _GradientScrim();

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              AppColorScheme.scrim.withValues(alpha: 0.8),
              AppColorScheme.scrim.withValues(alpha: 0.4),
              AppColorScheme.scrim.withValues(alpha: 0.8),
            ],
            stops: [0.0, 0.3, 1.0],
          ),
        ),
        child: SizedBox.expand(),
      ),
    );
  }
}

class _Backdrop extends StatelessWidget {
  final String? url;
  final double blurAmount;
  final bool useMakdBackdropFx;

  const _Backdrop({
    this.url,
    required this.blurAmount,
    this.useMakdBackdropFx = false,
  });

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: FullscreenBackdropSwitcher(
        imageUrl: url,
        duration: BackgroundService.transitionDuration,
        imageBuilder: (imageUrl) {
          final image = _blurredImage(context, imageUrl, blurAmount);
          if (!useMakdBackdropFx) {
            return image;
          }

          return ClipRect(
            child: TweenAnimationBuilder<double>(
              key: ValueKey('makd_home_backdrop_$imageUrl'),
              tween: Tween(begin: 1.0, end: 1.08),
              duration: const Duration(seconds: 10),
              curve: Curves.easeOut,
              builder: (context, scale, child) {
                return Transform.scale(
                  scale: scale,
                  alignment: Alignment.center,
                  child: child,
                );
              },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  image,
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: AppColorScheme.scrim.withValues(alpha: 0.26),
                    ),
                    child: const SizedBox.expand(),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _blurredImage(BuildContext context, String imageUrl, double blur) {
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final pixelRatio = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0);
    final targetPxWidth =
        (blur > 0
                ? viewportWidth * pixelRatio * 0.6
                : viewportWidth * pixelRatio)
            .round();
    final maxWidth = targetPxWidth < 480
        ? 480
        : (targetPxWidth > 1280 ? 1280 : targetPxWidth);
    return BoundedNetworkImage(
      imageUrl: imageUrl,
      scale: blur > 0 ? 0.3 : 1.0,
      minWidth: 320,
      maxWidth: maxWidth,
      blurSigma: blur > 0 ? GlassSettings.decorativeSigma(blur) : 0,
      priority: ImageFetchPriority.high,
      errorBuilder: (_, _, _) => const SizedBox.shrink(),
    );
  }
}

class _ContentRows extends StatefulWidget {
  final HomeViewModel viewModel;
  final MediaBarViewModel mediaBarViewModel;
  final UserPreferences prefs;
  final ValueNotifier<AggregatedItem?> selectedItemNotifier;
  final void Function(
      AggregatedItem? item, {
      bool preserveBackground,
      }) onItemSelected;
  final ValueNotifier<bool> isHoverPausedNotifier;
  final ValueNotifier<bool> isScrolledToTopNotifier;
  final ValueChanged<bool>? onScrolledToTopChanged;

  const _ContentRows({
    super.key,
    required this.viewModel,
    required this.mediaBarViewModel,
    required this.prefs,
    required this.selectedItemNotifier,
    required this.onItemSelected,
    required this.isHoverPausedNotifier,
    required this.isScrolledToTopNotifier,
    this.onScrolledToTopChanged,
  });

  @override
  State<_ContentRows> createState() => _ContentRowsState();
}

class _ContentRowsState extends State<_ContentRows>
    with WidgetsBindingObserver, WindowListener
    implements AudioOwnable {
  /// The TMDB id of a Seerr card for a title the library doesn't hold, the
  /// ones a provider copy can stand in for; null otherwise.
  /// VJOD 5.33 : a card of « En ce moment à la télé » or « Sport en
  /// direct » plays its channel, with the row's other channels to zap to.
  Future<void> _openTvNow(BuildContext context, AggregatedItem item) async {
    final r = item.rawData[HomeViewModel.tvNowKey];
    if (r is! Map) return;
    // VJOD 5.37 : une carte de « Mes enregistrements » lit l'enregistrement.
    final rec = '${r['rec'] ?? ''}';
    if (rec.isNotEmpty) {
      unawaited(context.push(recordingRoute(rec, '${r['title'] ?? item.name}')));
      return;
    }
    await openMaTvChannels(
      context,
      [for (final x in (r['ids'] as List? ?? const [])) '$x'],
      index: (r['index'] as num?)?.toInt() ?? 0,
      anyOf: r['same'] == true,
    );
  }

  /// A card of the « Reprendre (IPTV) » row: the film picks up where it was
  /// left, the series opens on the episode to go on with.
  void _openIptvResume(BuildContext context, AggregatedItem item) {
    final r = item.rawData[HomeViewModel.iptvResumeKey];
    if (r is Map && r['kind'] == 'game') {
      // VJOD 5.50 : une partie de jeu rouvre sa fiche (Jouer en un appui).
      context.push('${r['route']}');
      return;
    }
    if (r is Map && r['kind'] == 'replay') {
      final recording = IptvWatch.recordingOf('replay', '${r['id']}');
      if (recording != null) {
        unawaited(resumeRecording(context, recording));
        return;
      }
      // A channel's replay picks up where it was left, from its source again.
      unawaited(resumeReplay(context, '${r['id']}'));
      return;
    }
    if (r is! Map) return;
    final catalog = currentProviderCatalog();
    if (catalog == null) {
      sayMaTvSilent(context);
      return;
    }
    String v(String k) => '${r[k] ?? ''}';
    // Comme les titres du serveur : la fiche, où « Reprendre » attend.
    if (openProviderFiche(context, series: v('kind') == 'series', tmdbId: v('tmdb'), title: v('name'))) {
      return;
    }
    if (v('kind') == 'series') {
      context.push(
        Destinations.providerSeries(
          id: v('id'),
          name: v('name'),
          poster: v('poster'),
          tmdb: v('tmdb'),
        ),
      );
      return;
    }
    final watch = IptvWatch(
      kind: 'movie',
      id: v('id'),
      name: v('name'),
      tmdb: v('tmdb'),
      poster: v('poster'),
      ext: v('ext'),
    );
    context.push(
      Destinations.providerPlayer(
        url: catalog.movieUrlById(watch.id, extension: watch.ext),
        title: watch.name,
        watch: watch,
      ),
    );
  }

  /// A card of the Replay row: « Mes émissions » or a channel's page; the
  /// badges follow on the way back.
  void _openReplay(BuildContext context, AggregatedItem item) {
    final r = item.rawData[HomeViewModel.replayKey];
    if (r is! Map) return;
    if (r['kind'] == 'chan') unawaited(ReplayOrder.noteOpen('${r['chan']}'));
    openReplayCard(context, r, onClosed: () => unawaited(widget.viewModel.refreshReplay()));
  }

  /// Long press on a channel tile: pin it first in the row, or unpin it.
  Future<void> _replayLongPress(BuildContext context, AggregatedItem item) async {
    final r = item.rawData[HomeViewModel.replayKey];
    if (r is! Map || r['kind'] != 'chan') return;
    final chan = '${r['chan']}';
    final pinned = await ReplayOrder.isPinned(chan);
    if (!context.mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${r['name']}'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Annuler')),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(pinned ? 'Ne plus épingler' : 'Épingler en premier'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ReplayOrder.togglePin(chan);
    await widget.viewModel.refreshReplay();
  }

  String? _iptvTmdb(AggregatedItem item) {
    if (item.serverId != 'seerr') return null;
    if (item.rawData[HomeViewModel.replayKey] != null) return null;
    if (item.rawData[HomeViewModel.iptvResumeKey] != null) return null;
    final status = item.seerrStatus;
    if (status == SeerrMediaStatus.available || status == SeerrMediaStatus.partiallyAvailable) return null;
    final type = item.seerrMediaType;
    if (type != 'movie' && type != 'tv') return null;
    return item.id;
  }

  /// One focus per family chip of the "Explorer les collections" band at the
  /// end of Home.
  final List<FocusNode> _vjodExploreFocus = [
    for (final f in VjodFamily.values)
      FocusNode(debugLabel: 'vjodExplore_${f.name}'),
  ];

  /// Three posters per Explorer family, from its first collection, for the
  /// band's tiles. Asked once, from the collections' own half-hour cache.
  final Map<VjodFamily, List<String>> _vjodBandPosters = {};
  bool _vjodBandPostersAsked = false;

  Future<void> _loadVjodBandPosters() async {
    if (_vjodBandPostersAsked) return;
    _vjodBandPostersAsked = true;
    try {
      final repo = await GetIt.instance.getAsync<SeerrRepository>();
      await repo.ensureInitialized();
      if (!repo.isAvailable) return;
      final now = DateTime.now();
      await Future.wait([
        for (final family in VjodFamily.values)
          () async {
            final collection = vjodCollections.firstWhereOrNull(
              (c) => c.family == family && c.inSeason(now),
            );
            if (collection == null) return;
            final page = await VjodCollectionService.fetchPage(
              repo,
              collection,
            );
            final posters = [
              for (final item in page?.results ?? const <SeerrDiscoverItem>[])
                if (item.posterPath case final path? when path.isNotEmpty)
                  'https://image.tmdb.org/t/p/w185$path',
            ].take(3).toList();
            if (posters.isEmpty || !mounted) return;
            setState(() => _vjodBandPosters[family] = posters);
          }(),
      ]);
    } catch (e) {
      debugPrint('[Home] Explorer band posters failed: $e');
    }
  }

  /// The mock-up closes Home with a band that leads to Explorer.
  bool get _showVjodExploreBand =>
      _vjodTheme &&
      GetIt.instance<PluginSyncService>().seerrAvailable &&
      !GetIt.instance<UserPreferences>().get(UserPreferences.kidsModeEnabled);

  /// Down from the last row: scroll to the band and focus its first chip.
  Future<void> _focusVjodExploreBand() async {
    if (_scrollController.hasClients) {
      await _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOutCubic,
      );
    }
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final node = _vjodExploreFocus.first;
      if (mounted && node.context != null) node.requestFocus();
    });
  }

  Widget _buildVjodExploreBand(List<HomeRow> rows) {
    final french = AppLocalizations.of(context).localeName.startsWith('fr');
    final scale = _vjodRowScale;
    final families = VjodFamily.values;
    void openExplorer() => context.navigateTopLevel(Destinations.explorer);
    KeyEventResult onKey(int index, KeyEvent event) {
      if (event is! KeyDownEvent) return KeyEventResult.ignored;
      final key = event.logicalKey;
      if (key.isUpKey) {
        unawaited(_focusAdjacentRowItem(rows, rows.length, -1));
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowLeft && index > 0) {
        _vjodExploreFocus[index - 1].requestFocus();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowRight &&
          index < families.length - 1) {
        _vjodExploreFocus[index + 1].requestFocus();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowDown ||
          key == LogicalKeyboardKey.arrowLeft ||
          key == LogicalKeyboardKey.arrowRight) {
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    unawaited(_loadVjodBandPosters());
    final width = MediaQuery.sizeOf(context).width;
    final narrow = width < 900;
    // Two tiles a line on a phone, a fixed size on bigger screens.
    final tileW = narrow
        ? ((width - 2 * (_kHomeRowLabelInset + 16) - 60 * scale - 12) / 2)
              .clamp(120.0, 400.0)
        : 230 * scale;
    final tileH = tileW * 0.62;
    final tiles = [
      for (var i = 0; i < families.length; i++)
        VjodFocusable(
          focusNode: _vjodExploreFocus[i],
          onTap: openExplorer,
          onKeyEvent: (_, event) => onKey(i, event),
          builder: (context, focused) => _VjodFamilyTile(
            title: vjodFamilyTitle(families[i], french),
            posters: _vjodBandPosters[families[i]] ?? const [],
            width: tileW,
            height: tileH,
            scale: scale,
            focused: focused,
          ),
        ),
    ];

    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          french ? 'EXPLORER LES COLLECTIONS' : 'EXPLORE THE COLLECTIONS',
          style: vjodDisplay(34 * scale),
        ),
        SizedBox(height: 4 * scale),
        Text(
          french
              ? 'Ambiances, thèmes, palmarès, séries, studios, tour du monde'
              : 'Moods, themes, awards, series, studios, world cinema',
          style: TextStyle(
            color: vjodInk.withValues(alpha: 0.65),
            fontSize: 16 * scale,
          ),
        ),
      ],
    );

    return Padding(
      padding: EdgeInsets.fromLTRB(
        _kHomeRowLabelInset + (PlatformDetection.useMobileUi ? 0 : 16),
        40,
        _kHomeRowLabelInset + 16,
        24,
      ),
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: 30 * scale,
          vertical: 26 * scale,
        ),
        decoration: BoxDecoration(
          color: const Color(0xFF16171B),
          borderRadius: BorderRadius.circular(6),
        ),
        child: narrow
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  heading,
                  SizedBox(height: 18 * scale),
                  Wrap(spacing: 12, runSpacing: 12, children: tiles),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  heading,
                  SizedBox(height: 22 * scale),
                  Wrap(spacing: 16, runSpacing: 16, children: tiles),
                ],
              ),
      ),
    );
  }

  /// The Films and Series halves of the Top 10's switch, in its head.
  final _top10SwitchFocus = [
    FocusNode(debugLabel: 'Top10Films'),
    FocusNode(debugLabel: 'Top10Series'),
  ];

  static bool get _vjodTheme =>
      ThemeRegistry.active.id == ThemeRegistry.vjodId ||
      ThemeRegistry.active.id == ThemeRegistry.ecrinId;

  double get _vjodRowScale => PlatformDetection.useMobileUi
      ? 0.72
      : (MediaQuery.sizeOf(context).width / 1280).clamp(0.6, 1.2);

  bool _isTop10WithSwitch(HomeRow? row) =>
      _vjodTheme &&
      row != null &&
      row.id == HomeViewModel.top10MoviesRowId &&
      widget.viewModel.top10Switches;
  /// A wide artwork row has no modern variant, so beside rows drawing at twice
  /// the poster height it reads as a band of undersized cards. This brings the
  /// two back to roughly the same height.
  static const double _wideArtworkModernScale = 2.5;

  static const double _kHomeRowLabelInset = 16.0;
  static const _vjodRowHeaderPadding = EdgeInsets.fromLTRB(
    _kHomeRowLabelInset,
    22,
    8,
    6,
  );
  static const double _kHomeRowTrailingInset = 20.0;
  static const double _focusedRowExtraSpacing = 20.0;
  static const Duration _focusedRowSpacingDuration = Duration(
    milliseconds: 200,
  );
  final _scrollController = WheelTargetScrollController();
  final _mediaBarFocusNode = FocusNode(debugLabel: 'home_media_bar_focus');
  final _playbackManager = GetIt.instance<PlaybackManager>();
  final _audioArbiter = GetIt.instance<PlaybackArbiter>();
  // The playback module only registers a Media3 backend on some platforms, so
  // ask the container instead of repeating its platform list here.
  final Media3PlayerBackend? _media3PreviewBackend =
      GetIt.instance.isRegistered<Media3PlayerBackend>()
      ? GetIt.instance<Media3PlayerBackend>()
      : null;
  final _themeMusicService = GetIt.instance<ThemeMusicService>();
  // Row keys, scroll controllers, and their last offsets are keyed by row.id
  // so a row keeps its own state even when a refresh reorders or shrinks the
  // list. Index-keyed state would bind to the wrong row and dispose the
  // trailing row's state, killing focus if it lived there.
  final Map<String, GlobalKey> _rowKeys = {};
  final Map<String, GlobalKey> _rowContainerKeys = {};
  final Map<String, ScrollController> _rowHorizontalControllers = {};
  final Map<String, double> _rowHorizontalOffsetsById = {};
  List<HomeRow>? _cachedExtentRows;
  double? _cachedExtentHeaderHeight;
  PosterSize? _cachedExtentPosterSize;
  double? _cachedExtentDesktopScale;
  bool? _cachedExtentFullScreenRows;
  HomeRowsStyle? _cachedExtentHomeRowsStyle;
  bool? _cachedExtentShowInfoOverlay;
  NavbarPosition? _cachedExtentNavbarPosition;
  double? _cachedExtentViewportHeight;
  int _cachedExtentPrefsVersion = -1;
  List<double>? _cachedRowExtents;
  int _layoutPrefsVersion = 0;
  Type? _lastMediaBarStateRuntime;
  List<MediaBarSlideItem>? _lastMediaBarItems;
  int _lastMediaBarItemCount = 0;
  bool _wasEmpty = false;
  // Cache for non-focused row image URLs (independent of focus state). Cleared
  // with the extent cache on data/pref/scale change, and size-capped.
  final Map<String, String?> _rowImageUrlCache = {};
  final Map<String, String> _dynamicBackdrops = {};
  final Set<String> _fetchingBackdrops = {};
  final Map<int, double> _staticRowHeightCache = {};
  final Map<int, double> _rowNeedsCache = {};
  final ValueNotifier<int?> _activeFocusedRowNotifier = ValueNotifier(null);
  // Id of the row that last held focus. Unlike _activeFocusedRowIndex (which is
  // nulled when focus leaves for a pushed route), this survives navigation so
  // focus can be restored to the same row+item on return.
  String? _lastFocusedRowId;
  bool _returnFocusToMediaBar = false;
  // Row the viewport was anchored to when a details route covered home. An id
  // rather than an index, since the return refresh can delete a row above it.
  // Separate from _lastFocusedRowId because desktop never writes that one, as
  // its active row comes from the scroll offset instead of row focus. Cleared
  // as soon as the user navigates or scrolls so the delayed realign on return
  // can never drag them back.
  String? _returnScrollRowId;
  // How far the viewport sat from that row's top when home was left. The
  // return puts it back there, since the row's resting band isn't always
  // where a d-pad scroll left it.
  double? _returnScrollRowShift;
  int? get _activeFocusedRowIndex => _activeFocusedRowNotifier.value;
  set _activeFocusedRowIndex(int? value) {
    if (_activeFocusedRowNotifier.value != value) {
      _activeFocusedRowNotifier.value = value;
    }
  }
  Timer? _previewDelayTimer;
  Timer? _previewStopTimer;
  StreamSubscription<bool>? _mainPlaybackSub;
  Player? _previewPlayer;
  VideoController? _previewController;
  AppleTvPreviewPlayer? _appleTvPreviewPlayer;
  StreamSubscription<void>? _appleTvPreviewCompletedSub;
  MediaServerClient? _previewEncodingClient;
  String? _previewPlaySessionId;
  int _previewRequestId = 0;
  bool _mainPlaybackActive = false;
  bool _previewUsingMedia3 = false;
  bool _previewUsingAppleTv = false;
  final ValueNotifier<double> _scrollOffsetNotifier = ValueNotifier<double>(0);
  double _previewStartScrollOffset = 0;
  bool get _isScrolledToTop => widget.isScrolledToTopNotifier.value;
  final ValueNotifier<bool> _isActivelyScrollingNotifier = ValueNotifier(false);
  bool get _isActivelyScrolling => _isActivelyScrollingNotifier.value;
  set _isActivelyScrolling(bool value) {
    if (_isActivelyScrollingNotifier.value != value) {
      _isActivelyScrollingNotifier.value = value;
    }
  }

  final ValueNotifier<bool> _infoRevealedNotifier = ValueNotifier(false);
  bool get _infoRevealed => _infoRevealedNotifier.value;
  set _infoRevealed(bool value) {
    if (_infoRevealedNotifier.value != value) {
      _infoRevealedNotifier.value = value;
      _updateOffsets();
      if (mounted) {
        setState(() {});
      }
    }
  }

  Timer? _scrollIdleTimer;
  double _lastActiveRowOffsetUpdate = 0;
  bool _initialFocusResolved = false;
  bool _hasEverFocusedHomeContent = false;
  String? _lastObservedPath;
  bool _forceRevealOnNextRowFocusFromMediaBar = false;
  DateTime? _lastScrollTime;
  DateTime? _lastMouseWheelTime;
  bool _verticalNavInFlight = false;
  // Each vertical step bumps this, and only the latest step clears
  // _verticalNavInFlight or finishes a media bar handoff. That way a press
  // during a scroll takes over instead of being dropped.
  int _verticalNavGeneration = 0;
  bool _windowHasFocus = true;
  bool _holdMediaBarWhileSidebarFocused = false;

  String? _pendingPreviewKey;

  final ValueNotifier<String?> _activePreviewKeyNotifier = ValueNotifier(null);
  String? get _activePreviewKey => _activePreviewKeyNotifier.value;
  set _activePreviewKey(String? value) {
    if (_activePreviewKeyNotifier.value != value) {
      _activePreviewKeyNotifier.value = value;
    }
  }

  final ValueNotifier<bool> _previewReadyNotifier = ValueNotifier(false);
  bool get _previewReady => _previewReadyNotifier.value;
  set _previewReady(bool value) {
    if (_previewReadyNotifier.value != value) {
      _previewReadyNotifier.value = value;
    }
  }

  final ValueNotifier<bool> _mediaBarVisibleNotifier = ValueNotifier(true);
  bool get _mediaBarVisible => _mediaBarVisibleNotifier.value;
  set _mediaBarVisible(bool value) {
    if (_mediaBarVisibleNotifier.value != value) {
      _mediaBarVisibleNotifier.value = value;
    }
  }

  final ValueNotifier<bool> _chromeFocusActiveNotifier = ValueNotifier(false);
  bool get _chromeFocusActive => _chromeFocusActiveNotifier.value;
  set _chromeFocusActive(bool value) {
    if (_chromeFocusActiveNotifier.value != value) {
      _chromeFocusActiveNotifier.value = value;
    }
  }

  final ValueNotifier<bool> _chromeAudioActiveNotifier = ValueNotifier(false);
  set _chromeAudioActive(bool value) {
    if (_chromeAudioActiveNotifier.value != value) {
      _chromeAudioActiveNotifier.value = value;
    }
  }

  double get _scrollOffset => _scrollOffsetNotifier.value;
  set _scrollOffset(double value) {
    if (_scrollOffsetNotifier.value != value) {
      _scrollOffsetNotifier.value = value;
      _scheduleRowPrefetch();
    }
  }
  bool get _isSidebarFocus => LeftSidebar.isFocusedNotifier.value;
  bool _wasSidebarFocused = false;
  VoidCallback? _previousFocusContentFromNavbarCallback;
  FocusNode? _lastGlobalPrimaryFocus;
  final _v2Expansion = ModernCardExpansion();
  final Set<String> _v2FocusPrefetchedUrls = <String>{};
  Timer? _neighborPrefetchTimer;
  static const _neighborPrefetchDelay = Duration(milliseconds: 100);

  /// The Modern card focused last, to know which way the remote is heading.
  (String rowId, int index)? _lastModernFocus;

  // Warming the next rows' posters. Debounced like the backdrop, because a
  // held D-pad passes rows the user never settles on. Capped in flight so the
  // low lane stays fed without a queue of dozens behind the visible batch.
  Timer? _rowPrefetchDebounce;
  final Set<String> _rowPrefetchedUrls = <String>{};
  int _rowPrefetchInFlight = 0;
  bool _isBackgrounded = false;
  static const _rowPrefetchDelay = Duration(milliseconds: 250);
  static const _rowPrefetchMaxInFlight = 8;
  static const _rowPrefetchCardSpacing = 16.0;
  final ValueNotifier<Map<String, Map<String, double>>> _v2AdditionalRatingsNotifier = ValueNotifier({});
  Map<String, Map<String, double>> get _v2AdditionalRatingsByKey => _v2AdditionalRatingsNotifier.value;
  final Map<String, Future<void>> _v2RatingsRequests = {};
  late bool _lastMedia3PreviewPreference;
  List<double> _rowTopOffsets = [];

  /// The ids of the rows [_rowTopOffsets] was worked out for.
  List<String> _rowOffsetIds = const [];
  List<double> _rowExtents = [];
  List<double> _cachedRowTargetOffsets = [];
  double _cachedRowTargetMaxScrollExtent = -1.0;
  bool _cachedRowTargetFullScreenRows = false;
  double _cachedRowTargetFocusTop = -1.0;
  double _overlayBottom = 0;
  static const _previewScrollThreshold = 150.0;
  static const _previewOpenTimeout = Duration(seconds: 10);
  static const _pinTransitionDistance = 96.0;
  static const _previewStartDelay = Duration(milliseconds: 1200);
  static Duration get _focusHandoffDuration => navigationAnimationDuration;
  // Ease out so the scroll starts moving as soon as the key is pressed.
  static const _focusHandoffCurve = Curves.easeOutCubic;
  static const _mediaBarFadeDuration = Duration(milliseconds: 220);
  static const double _activeRowRecalcDistance = 48.0;

  void _markUserGesture() {
    if (!kIsWeb) return;
    if (!widget.prefs.get(UserPreferences.previewAudioEnabled)) return;
    final player = _previewPlayer;
    if (player == null || _activePreviewKey == null) return;
    unawaited(player.setVolume(100.0));
  }

  @override
  void didUpdateWidget(covariant _ContentRows oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.viewModel != widget.viewModel) {
      if (oldWidget.viewModel.onRequestsReady == _announceReadyRequests) {
        oldWidget.viewModel.onRequestsReady = null;
      }
      widget.viewModel.onRequestsReady = _announceReadyRequests;
      if (oldWidget.viewModel.onTastePrompt == _promptTaste) {
        oldWidget.viewModel.onTastePrompt = null;
      }
      widget.viewModel.onTastePrompt = _promptTaste;
      if (oldWidget.viewModel.rowInUse == _rowInUse) {
        oldWidget.viewModel.rowInUse = null;
      }
      if (oldWidget.viewModel.bannerTakesRow == _bannerTakesRow) {
        oldWidget.viewModel.bannerTakesRow = null;
      }
      widget.viewModel.rowInUse = _rowInUse;
      widget.viewModel.bannerTakesRow = _bannerTakesRow;
    }
    final rowsChanged = !listEquals(oldWidget.viewModel.rows, widget.viewModel.homeRows);
    if (rowsChanged || oldWidget.prefs != widget.prefs) {
      _invalidateStaticRowHeightCache();
    }
  }

  void _invalidateStaticRowHeightCache() {
    _staticRowHeightCache.clear();
  }

  void _invalidateRowTargetOffsetCache() {
    _cachedRowTargetOffsets = [];
    _cachedRowTargetMaxScrollExtent = -1.0;
    _cachedRowTargetFullScreenRows = false;
    _cachedRowTargetFocusTop = -1.0;
  }

  double _desktopRowFocusTargetTop() {
    if (!_scrollController.hasClients) return 0.0;
    final viewportHeight = _scrollController.position.viewportDimension;
    if (viewportHeight <= 0.0) return 0.0;
    if (_showHomeRowInfoOverlay()) {
      return _overlayBottom.clamp(0.0, viewportHeight * 0.85);
    }
    final safeTop = MediaQuery.of(context).padding.top;
    final navbarIsTop =
        widget.prefs.get(UserPreferences.navbarPosition) == NavbarPosition.top;
    final navbarHeight = navbarIsTop
        ? (PlatformDetection.isTV
            ? 45.0
            : (PlatformDetection.useMobileUi ? 60.0 : 80.0))
        : 0.0;
    final desktopScale = _desktopUiScaleFactor();
    final topPeekSpacing = PlatformDetection.isTV ? (32.0 * desktopScale) : 8.0;
    return (safeTop + navbarHeight + topPeekSpacing).clamp(0.0, viewportHeight * 0.85);
  }

  /// Height of the navbar the rows scroll behind, or zero when it is not
  /// along the bottom.
  double _bottomNavbarInset() => BottomNavInsetScope.maybeOf(context) ?? 0.0;

  List<double> _rowTargetOffsetsForScroll({required bool fullScreenRows}) {
    final maxScrollExtent = _scrollController.hasClients
        ? _scrollController.position.maxScrollExtent
        : double.infinity;
    final focusTargetTop = fullScreenRows ? 0.0 : _desktopRowFocusTargetTop();
    if (_cachedRowTargetOffsets.length == _rowTopOffsets.length &&
        _cachedRowTargetFullScreenRows == fullScreenRows &&
        _cachedRowTargetMaxScrollExtent == maxScrollExtent &&
        _cachedRowTargetFocusTop == focusTargetTop) {
      return _cachedRowTargetOffsets;
    }

    final targets = <double>[];
    for (var i = 0; i < _rowTopOffsets.length; i++) {
      targets.add(
        fullScreenRows
            ? (_rowTopOffsets[i] - _tvTargetTopForRow(i)).clamp(
                0.0,
                maxScrollExtent,
              )
            : (_rowTopOffsets[i] - focusTargetTop).clamp(0.0, maxScrollExtent),
      );
    }

    _cachedRowTargetOffsets = targets;
    _cachedRowTargetMaxScrollExtent = maxScrollExtent;
    _cachedRowTargetFullScreenRows = fullScreenRows;
    _cachedRowTargetFocusTop = focusTargetTop;
    return targets;
  }

  int? _focusedRowIndex(FocusNode? node) {
    if (OverlaySheetController.hasOpenSheet || SettingsPanel.isOpenNotifier.value) {
      return _activeFocusedRowIndex;
    }
    if (node == null) return null;
    if (identical(node, _mediaBarFocusNode)) return null;
    return _activeFocusedRowIndex;
  }

  void _onGlobalFocusChanged() {
    if (!mounted) return;
    final isMobileUi = PlatformDetection.useMobileUi;
    final primary = FocusManager.instance.primaryFocus;
    final onMediaBar = identical(primary, _mediaBarFocusNode);
    final onSidebar = _isSidebarFocus;
    final wasOnSidebar = _wasSidebarFocused;
    if (onSidebar && !wasOnSidebar) {
      _holdMediaBarWhileSidebarFocused = identical(
        _lastGlobalPrimaryFocus,
        _mediaBarFocusNode,
      );
    } else if (!onSidebar) {
      _holdMediaBarWhileSidebarFocused = false;
    }
    final hasRowContext = _activeFocusedRowIndex != null || onSidebar;
    final desktopUnfocused = PlatformDetection.isDesktop && !_windowHasFocus;
    final onIdleFocus =
        primary == null ||
        primary is FocusScopeNode ||
        identical(primary, globalShortcutFocusNode);
    final onToolbar = TopToolbar.isFocusedNotifier.value;
    final chromeFocusActive =
        SettingsPanel.isOpenNotifier.value ||
        (!onIdleFocus && !desktopUnfocused && !onMediaBar && !hasRowContext);
    // Ending a row preview and pausing the bar part company at the toolbar.
    // Focus rests there after launch and after a mouse scroll, so pausing for
    // it left the bar silent and still with no way back, while a preview the
    // user has just navigated away from should still end.
    final chromePreviewActive = chromeFocusActive || onSidebar;
    final chromeAudioActive = (chromeFocusActive && !onToolbar) || onSidebar;

    final nextMediaBarVisible = isMobileUi
        ? true
        : (_isMediaBarIncluded() && _isBannerMode()) ||
              onMediaBar ||
              _holdMediaBarWhileSidebarFocused ||
              (_verticalNavInFlight && _mediaBarVisible) ||
              (!onSidebar && _activeFocusedRowIndex == null);
    final chromeChanged =
        _chromeFocusActiveNotifier.value != chromeFocusActive ||
        _chromeAudioActiveNotifier.value != chromeAudioActive;

    if (_mediaBarVisibleNotifier.value != nextMediaBarVisible || chromeChanged) {
      _mediaBarVisible = nextMediaBarVisible;
      _chromeFocusActive = chromeFocusActive;
      _chromeAudioActive = chromeAudioActive;
    }

    if (wasOnSidebar && !onSidebar && _activeFocusedRowIndex != null) {
      final rowIndex = _activeFocusedRowIndex!;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_mayRestoreHomeFocus()) return;
        _requestRowFocusFromMemory(rowIndex);
      });
    }

    _wasSidebarFocused = onSidebar;
    _lastGlobalPrimaryFocus = primary;

    if (chromePreviewActive && (chromeChanged || _activePreviewKey != null)) {
      _finishSharedPreview(releaseResources: true);
    }

    if (_infoRevealed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _collapsePinnedInfoIfMediaBarOwnsHero();
      });
    }
  }

  /// The pinned info band belongs to the rows, so collapse it once focus has
  /// left them and the media bar owns the hero again. Otherwise a row item
  /// revealed during start-up stays drawn over the bar's own slide.
  void _collapsePinnedInfoIfMediaBarOwnsHero() {
    if (!_infoRevealed) return;
    if (!_showHomeRowInfoOverlay()) return;
    if (!_isMediaBarIncluded() || _isBannerMode()) return;
    if (_activeFocusedRowIndex != null || _isSidebarFocus) return;
    if (_verticalNavInFlight) return;
    if (OverlaySheetController.hasOpenSheet ||
        SettingsPanel.isOpenNotifier.value) {
      return;
    }
    if (_scrollController.hasClients &&
        _scrollController.offset >= _pinnedInfoCollapseOffset()) {
      return;
    }
    _infoRevealed = false;
  }

  void _onSettingsPanelOpenChanged() {
    final isOpen = SettingsPanel.isOpenNotifier.value;
    _onGlobalFocusChanged();
    if (isOpen) return;
    if (!_isHomeRouteActive()) return;
    if (_activeFocusedRowIndex != null) return;
    if (!_initialFocusResolved) return;
    _initialFocusResolved = false;
    if (mounted) {
      setState(() {});
    }
  }

  bool _isMediaBarEnabledByMode() {
    final mode = widget.prefs.get(UserPreferences.mediaBarMode);
    return UserPreferences.isMediaBarModeEnabled(mode);
  }

  bool _useMedia3InlinePreview() {
    return usesMedia3ForInlinePreview();
  }

  void _onPreviewPrefsChanged() {
    if (!mounted) return;

    _layoutPrefsVersion++;
    _invalidateStaticRowHeightCache();
    _invalidateRowTargetOffsetCache();

    final useMedia3 = _useMedia3InlinePreview();
    if (useMedia3 != _lastMedia3PreviewPreference) {
      _lastMedia3PreviewPreference = useMedia3;
      _finishSharedPreview(releaseResources: true);
      return;
    }

    if (_activePreviewKey == null) {
      return;
    }

    final previewAudioEnabled = widget.prefs.get(
      UserPreferences.previewAudioEnabled,
    );
    final previewVolume = kIsWeb ? 0.0 : (previewAudioEnabled ? 100.0 : 0.0);

    if (_previewUsingMedia3) {
      unawaited(_media3PreviewBackend!.setVolume(previewVolume));
      return;
    }

    final player = _previewPlayer;
    if (player != null) {
      unawaited(player.setVolume(previewVolume));
    }
  }

  void _onMainPlaybackChanged(bool isPlaying) {
    if (isPlaying &&
        _previewUsingMedia3 &&
        _activePreviewKey != null &&
        _isHomeRouteActive()) {
      return;
    }
    if (_mainPlaybackActive == isPlaying) {
      return;
    }
    _mainPlaybackActive = isPlaying;
    if (isPlaying) {
      _finishSharedPreview(releaseResources: true);
    }
  }

  @override
  void initState() {
    super.initState();
    widget.viewModel.onRequestsReady = _announceReadyRequests;
    widget.viewModel.onTastePrompt = _promptTaste;
    widget.viewModel.rowInUse = _rowInUse;
    widget.viewModel.bannerTakesRow = _bannerTakesRow;
    HardwareKeyboard.instance.addHandler(_handleGlobalHardwareKey);
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addObserver(this);
    if (PlatformDetection.isDesktop) {
      windowManager.addListener(this);
    }
    appRouter.routerDelegate.addListener(_onRouteChanged);
    _lastObservedPath = appRouter.routerDelegate.currentConfiguration.uri.path;
    FocusManager.instance.addListener(_onGlobalFocusChanged);
    SettingsPanel.isOpenNotifier.addListener(_onSettingsPanelOpenChanged);
    LeftSidebar.isFocusedNotifier.addListener(_onGlobalFocusChanged);
    TopToolbar.isFocusedNotifier.addListener(_onGlobalFocusChanged);
    _lastMedia3PreviewPreference = _useMedia3InlinePreview();
    widget.prefs.addListener(_onPreviewPrefsChanged);
    _previousFocusContentFromNavbarCallback =
        NavigationLayout.focusContentFromNavbarNotifier.value;
    NavigationLayout.focusContentFromNavbarNotifier.value =
        _focusContentFromNavbar;
    _mainPlaybackActive = _playbackManager.state.isPlaying;
    _mainPlaybackSub = _playbackManager.state.playingStream.listen(
      _onMainPlaybackChanged,
    );
    _audioArbiter.register(this);
    _activeFocusedRowNotifier.addListener(_updateOffsets);
    _activeFocusedRowNotifier.addListener(_updateIsScrolledToTop);
    _mediaBarFocusNode.addListener(_updateIsScrolledToTop);
    // Settle the initial reading once the rows have laid out.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _updateIsScrolledToTop(),
    );
    widget.viewModel.addListener(_onViewModelChanged);
    widget.mediaBarViewModel.addListener(_onMediaBarStateChanged);
    _lastMediaBarStateRuntime = widget.mediaBarViewModel.state.runtimeType;
    _lastMediaBarItemCount = widget.mediaBarViewModel.state is MediaBarReady
        ? (widget.mediaBarViewModel.state as MediaBarReady).items.length
        : 0;
    if (!_isMediaBarEnabledByMode()) {
      // Seed the revealed state directly. The setter recomputes offsets, which
      // reads MediaQuery, and that is not available yet during initState.
      _infoRevealedNotifier.value = true;
    }
  }

  /// The backdrop and theme music belong to the last focused item, and would
  /// stay up behind the empty message once every row is gone, as when the
  /// libraries they came from were deleted.
  void _clearSelectionOnceEmpty() {
    final empty =
        !widget.viewModel.isLoading &&
        widget.viewModel.homeRows.isEmpty &&
        !_isMediaBarIncluded();
    if (empty && !_wasEmpty) widget.onItemSelected(null);
    _wasEmpty = empty;
  }

  /// Measures the rows again, and keeps the one in use under the remote
  /// wherever it stands now.
  void _updateOffsetsKeepingRow() {
    final held = _activeFocusedRowIndex;
    final before = _rowOffsetIds;
    final topsBefore = _rowTopOffsets;
    _invalidateStaticRowHeightCache();
    _updateOffsets();
    final index = homeRowInUse(
      before: before,
      after: _rowOffsetIds,
      inUse: held,
      opened: _openingIdeas,
    );
    if (index != null) _followRow(index, topsBefore[held!]);
  }

  void _onViewModelChanged() {
    _updateOffsetsKeepingRow();
    _clearSelectionOnceEmpty();
    if (mounted) setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _checkAllRowsFillViewport();
      _scheduleRowPrefetch();
    });
  }

  /// The id of the row in use. A finger doesn't rest on any.
  String? _rowInUse() {
    if (PlatformDetection.useMobileUi) return null;
    final at = _activeFocusedRowIndex;
    return at != null && at >= 0 && at < _rowOffsetIds.length
        ? _rowOffsetIds[at]
        : null;
  }

  /// Rows land one after another, and one landing or leaving above the row in
  /// use slid it away with the remote's focus still on it. Its index and the
  /// view follow, so nothing moves under the viewer. The row is at [index]
  /// now; [topBefore] is where it stood in the list until then.
  void _followRow(int index, double topBefore) {
    if (!mounted) return;
    // Its fade, its spacing and the next step all go by this index.
    _activeFocusedRowIndex = index;
    if (PlatformDetection.useMobileUi || !_isHomeRouteActive()) return;
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    if (!position.hasContentDimensions) return;
    // A recent wheel tick means the viewer is moving the list themselves.
    final lastWheel = _lastMouseWheelTime;
    if (lastWheel != null &&
        DateTime.now().difference(lastWheel).inMilliseconds < 250) {
      return;
    }
    final target = homeOffsetKeepingRow(
      offset: position.pixels,
      moved: _rowTopOffsets[index] - topBefore,
      rowBottom: _rowTopOffsets[index] + _rowExtents[index],
      viewportHeight: position.viewportDimension,
      remote: PlatformDetection.isTV,
    );
    if (target == null) return;
    // Before the frame that draws the change, so the row never flickers. A
    // step under way was heading for where the row used to be.
    _scrollController.jumpTo(
      _verticalNavInFlight ? _restingOffsetForRow(index) ?? target : target,
    );
  }

  void _onMediaBarStateChanged() {
    if (!mounted) return;
    final state = widget.mediaBarViewModel.state;
    final runtime = state.runtimeType;
    final itemCount = state is MediaBarReady ? state.items.length : 0;
    final items = widget.mediaBarViewModel.items;
    if (runtime == _lastMediaBarStateRuntime &&
        itemCount == _lastMediaBarItemCount &&
        identical(items, _lastMediaBarItems)) {
      return;
    }
    _lastMediaBarItems = items;
    _lastMediaBarStateRuntime = runtime;
    _lastMediaBarItemCount = itemCount;
    // If the bar leaves the layout while holding focus, its node detaches
    // and focus dies with it, so move focus to content first.
    final barFocusDetaching =
        !_isMediaBarIncluded() && _mediaBarFocusNode.hasFocus;
    // The banner's ideas bring « Aussi pour ce soir », and a banner that
    // fails gives « Reprendre » back: rows move here too.
    _updateOffsetsKeepingRow();
    _clearSelectionOnceEmpty();
    setState(() {});
    if (barFocusDetaching) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _homeContentHasRealFocus()) return;
        _focusFirstAvailableHomeTarget();
      });
    }
  }

  void _updateOffsets() {
    if (!mounted) return;
    final rows = widget.viewModel.homeRows;
    final prefs = widget.prefs;
    final posterSize = _homePosterSize();

    final includeMediaBar = _isMediaBarIncluded();
    final bannerMode = _isBannerMode();
    final showInfoOverlay = _showHomeRowInfoOverlay();
    final safeTop = MediaQuery.of(context).padding.top;
    final navbarIsTop = prefs.get(UserPreferences.navbarPosition) == NavbarPosition.top;
    final fullScreenRows = _fullScreenRowsEnabled(prefs);

    final navbarHeight = PlatformDetection.isTV
        ? (fullScreenRows ? 95.0 : (navbarIsTop ? 45.0 : 15.0))
        : (navbarIsTop ? (PlatformDetection.useMobileUi ? 60.0 : 80.0) : (fullScreenRows ? 0.0 : 80.0));

    final listTopPadding = includeMediaBar || showInfoOverlay
        ? 0.0
        : _isHomeRowsStyleV2()
            ? (fullScreenRows ? (safeTop + navbarHeight + 8.0).clamp(56.0, double.infinity) : safeTop + navbarHeight + 8)
            : safeTop + 56;

    final infoTopBasePadding = (!PlatformDetection.useMobileUi && navbarHeight == 0) ? 14.0 : 8.0;
    final infoTopPadding = safeTop + navbarHeight + infoTopBasePadding;
    final desktopScale = _desktopUiScaleFactor();
    final infoAreaHeight = InfoArea.fixedHeight(isMobile: PlatformDetection.useMobileUi, desktopScale: desktopScale);
    final overlayBottom = _isHomeRowsStyleV2()
        ? (fullScreenRows ? (navbarHeight > 48.0 ? navbarHeight : 48.0) : navbarHeight)
        : showInfoOverlay
            ? infoTopPadding + infoAreaHeight
            : (fullScreenRows ? safeTop + 48.0 : 0.0);
    // Read by [_keepsInfoRoom] below.
    _overlayBottom = overlayBottom;

    final infoBottomPadding = includeMediaBar ? 20.0 : 8.0;
    final infoOverlayPlaceholder = showInfoOverlay && _keepsInfoRoom()
        ? infoTopPadding + infoAreaHeight + infoBottomPadding
        : 0.0;

    final rowExtents = _computeRowExtents(rows, posterSize, prefs);
    final rowTopOffsets = <double>[];
    var currentTop =
        listTopPadding +
        (bannerMode
            ? (_infoRevealed ? infoOverlayPlaceholder : 0.0)
            : infoOverlayPlaceholder);
    if (includeMediaBar) {
      currentTop += _mediaBarHeight();
    }
    final focusedRowSpacing =
        PlatformDetection.isTV && !fullScreenRows && !showInfoOverlay
        ? _focusedRowExtraSpacing * 2
        : 0.0;

    for (var i = 0; i < rowExtents.length; i++) {
      rowTopOffsets.add(currentTop);
      currentTop += rowExtents[i];
      if (i == _activeFocusedRowIndex) {
        currentTop += focusedRowSpacing;
      }
    }

    _invalidateRowTargetOffsetCache();
    _rowTopOffsets = rowTopOffsets;
    _rowOffsetIds = [for (final row in rows) row.id];
    _rowExtents = rowExtents;
  }

  @override
  AudioProducer get audioProducerId => AudioProducer.inlinePreview;

  @override
  Future<void> onAudioRevoked(RevokeReason reason) async {
    _finishSharedPreview(releaseResources: true);
    try {
      await _media3PreviewBackend?.release();
    } catch (_) {}
  }

  @override
  void dispose() {
    for (final node in _top10SwitchFocus) {
      node.dispose();
    }
    for (final node in _vjodExploreFocus) {
      node.dispose();
    }
    if (widget.viewModel.onRequestsReady == _announceReadyRequests) {
      widget.viewModel.onRequestsReady = null;
    }
    if (widget.viewModel.onTastePrompt == _promptTaste) {
      widget.viewModel.onTastePrompt = null;
    }
    if (widget.viewModel.rowInUse == _rowInUse) {
      widget.viewModel.rowInUse = null;
    }
    if (widget.viewModel.bannerTakesRow == _bannerTakesRow) {
      widget.viewModel.bannerTakesRow = null;
    }
    HardwareKeyboard.instance.removeHandler(_handleGlobalHardwareKey);
    _rowPrefetchDebounce?.cancel();
    _neighborPrefetchTimer?.cancel();
    _v2Expansion.dispose();
    _audioArbiter.unregister(this);
    appRouter.routerDelegate.removeListener(_onRouteChanged);
    _resizeCheckDebounce?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    if (PlatformDetection.isDesktop) {
      windowManager.removeListener(this);
    }
    FocusManager.instance.removeListener(_onGlobalFocusChanged);
    SettingsPanel.isOpenNotifier.removeListener(_onSettingsPanelOpenChanged);
    LeftSidebar.isFocusedNotifier.removeListener(_onGlobalFocusChanged);
    TopToolbar.isFocusedNotifier.removeListener(_onGlobalFocusChanged);
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _scrollOffsetNotifier.dispose();
    _activeFocusedRowNotifier.dispose();
    _v2AdditionalRatingsNotifier.dispose();
    _mediaBarVisibleNotifier.dispose();
    _chromeFocusActiveNotifier.dispose();
    _chromeAudioActiveNotifier.dispose();
    _activePreviewKeyNotifier.dispose();
    _previewReadyNotifier.dispose();
    _isActivelyScrollingNotifier.dispose();
    _infoRevealedNotifier.dispose();
    if (identical(
      NavigationLayout.focusContentFromNavbarNotifier.value,
      _focusContentFromNavbar,
    )) {
      NavigationLayout.focusContentFromNavbarNotifier.value =
          _previousFocusContentFromNavbarCallback;
    }
    _scrollIdleTimer?.cancel();
    _activeFocusedRowNotifier.removeListener(_updateIsScrolledToTop);
    _mediaBarFocusNode.removeListener(_updateIsScrolledToTop);
    _mediaBarFocusNode.dispose();
    _activeFocusedRowNotifier.removeListener(_updateOffsets);
    widget.viewModel.removeListener(_onViewModelChanged);
    widget.mediaBarViewModel.removeListener(_onMediaBarStateChanged);
    _mainPlaybackSub?.cancel();
    widget.prefs.removeListener(_onPreviewPrefsChanged);
    _rowKeys.clear();
    for (final controller in _rowHorizontalControllers.values) {
      controller.dispose();
    }
    _rowHorizontalControllers.clear();
    _disposeSharedPreview();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final isBackground =
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached ||
        (state == AppLifecycleState.inactive &&
            !PlatformDetection.isDesktop &&
            !PlatformDetection.isWeb);
    _isBackgrounded = isBackground;
    if (isBackground) {
      _rowPrefetchDebounce?.cancel();
      _finishSharedPreview(releaseResources: true);
    }
  }

  @override
  void onWindowBlur() {
    _windowHasFocus = false;
    _onGlobalFocusChanged();
  }

  @override
  void onWindowFocus() {
    _windowHasFocus = true;
    _onGlobalFocusChanged();
    _repairFocusAfterWindowReturn();
  }

  void _repairFocusAfterWindowReturn() {
    if (!_mayRestoreHomeFocus()) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_mayRestoreHomeFocus()) return;
      if (FocusManager.instance.primaryFocus != null) return;

      final rowIndex = _activeFocusedRowIndex;
      if (rowIndex != null) {
        final rowState = _rowStateOf(rowIndex);
        if (rowState != null) {
          rowState.requestFocusFromMemory();
          if (FocusManager.instance.primaryFocus != null) {
            return;
          }
        }
      }

      if (_isMediaBarIncluded()) {
        _mediaBarFocusNode.requestFocus();
        if (_mediaBarFocusNode.hasFocus) {
          return;
        }
      }

      _requestFocusToNavbar();
    });
  }

  void _onRouteChanged() {
    final path = appRouter.routerDelegate.currentConfiguration.uri.path;
    final wasOnHome = _lastObservedPath?.startsWith(Destinations.home) ?? false;
    _lastObservedPath = path;

    _mainPlaybackActive = _playbackManager.state.isPlaying;

    if (!_isHomeRouteActive()) {
      _finishSharedPreview(releaseResources: true);
      return;
    }

    // Only reset initial focus when entering home from a non-home route
    // (e.g. login, server select). Pop-back from /item should keep the
    // user's previous focus in place.
    if (!wasOnHome) {
      _mainPlaybackActive = _playbackManager.state.isPlaying;
      final shouldRebuild = _initialFocusResolved || _hasEverFocusedHomeContent;
      _initialFocusResolved = false;
      _hasEverFocusedHomeContent = false;
      if (mounted && shouldRebuild) {
        setState(() {});
      }
    }
  }

  bool _shouldRepairInitialFocusAfterMediaBarSync() {
    if (!_initialFocusResolved) return false;
    if (_hasEverFocusedHomeContent) return false;
    if (_isMediaBarIncluded()) return false;
    if (!_isHomeRouteActive()) return false;
    if (SettingsPanel.isOpenNotifier.value) return false;
    if (_activeFocusedRowIndex != null) return false;

    final primary = FocusManager.instance.primaryFocus;
    final primaryContext = primary?.context;
    if (primary == null || primaryContext == null) {
      return true;
    }

    final box = primaryContext.findRenderObject();
    if (box is! RenderBox) {
      return true;
    }

    final global = box.localToGlobal(Offset.zero);
    final navbarPosition = widget.prefs.get(UserPreferences.navbarPosition);
    final isTopNavbarFocus =
        navbarPosition == NavbarPosition.top && global.dy < 140;
    final isLeftSidebarFocus =
        navbarPosition == NavbarPosition.left && global.dx < 240;
    return isTopNavbarFocus || isLeftSidebarFocus;
  }

  static bool _supportsEpisodePreview(AggregatedItem item) {
    return item.type == 'Series' ||
        item.type == 'Movie' ||
        item.type == 'Episode' ||
        item.type == 'Video' ||
        item.type == 'MusicVideo';
  }

  static String _previewKeyFor(AggregatedItem item, [int? rowIndex]) {
    if (rowIndex != null) {
      return '${item.serverId}:${item.id}:$rowIndex';
    }
    return '${item.serverId}:${item.id}';
  }

  MediaServerClient? _clientForItem(AggregatedItem item) {
    final factory = GetIt.instance<MediaServerClientFactory>();
    final fromFactory = factory.getClientIfExists(item.serverId);
    if (fromFactory != null) {
      return fromFactory;
    }

    final active = GetIt.instance<MediaServerClient>();
    final normalizedActive = normalizeServerBaseUrl(active.baseUrl);
    final normalizedServerId = normalizeServerBaseUrl(item.serverId);
    if (normalizedActive.isNotEmpty &&
        normalizedServerId.isNotEmpty &&
        normalizedActive == normalizedServerId) {
      return active;
    }

    return null;
  }

  void _schedulePreview(
    AggregatedItem item, {
    required Duration delay,
    int? rowIndex,
  }) {
    final previewKey = _previewKeyFor(item, rowIndex);
    if (_activePreviewKey == previewKey || _pendingPreviewKey == previewKey) {
      return;
    }

    _previewDelayTimer?.cancel();
    _previewDelayTimer = null;
    if (_activePreviewKey != null || _pendingPreviewKey != null) {
      _finishSharedPreview();
    }

    // Chrome focus is checked when the delay runs out, not here. A row reports
    // its new focus before the chrome state catches up, so the first card
    // entered from the toolbar would still see the toolbar's state.
    if (!widget.prefs.get(UserPreferences.episodePreviewEnabled) ||
        !_supportsEpisodePreview(item) ||
        _mainPlaybackActive) {
      return;
    }

    late final Timer thisTimer;
    thisTimer = Timer(delay, () async {
      if (!mounted || !_isHomeRouteActive()) {
        return;
      }
      if (!identical(_previewDelayTimer, thisTimer)) {
        return;
      }
      _previewStartScrollOffset = _scrollController.offset;
      _pendingPreviewKey = previewKey;
      await _startSharedPreview(item, previewKey);
    });
    _previewDelayTimer = thisTimer;
  }

  bool _isPreviewRequestActive(int requestId, String? previewKey) {
    return mounted &&
        requestId == _previewRequestId &&
        (previewKey == null ||
            _pendingPreviewKey == previewKey ||
            _activePreviewKey == previewKey) &&
        _isHomeRouteActive();
  }

  void _stopPreviewFor(AggregatedItem item, [int? rowIndex]) {
    final previewKey = _previewKeyFor(item, rowIndex);
    _previewDelayTimer?.cancel();
    _previewDelayTimer = null;
    if ((_activePreviewKey == previewKey || _pendingPreviewKey == previewKey) &&
        mounted) {
      _finishSharedPreview();
    }
  }

  void _finishSharedPreview({
    bool releaseResources = false,
    bool updateUi = true,
  }) {
    _previewDelayTimer?.cancel();
    _previewDelayTimer = null;
    _previewStopTimer?.cancel();
    _previewStopTimer = null;
    _previewRequestId++;
    if (!kIsWeb) {
      unawaited(_previewPlayer?.setVolume(0));
      _previewPlayer?.stop();
    }
    if (_previewUsingMedia3) {
      _previewUsingMedia3 = false;
      unawaited(_media3PreviewBackend!.release());
      _media3PreviewBackend.resetVolumeState();
    }
    Future<void>? appleTvReleased;
    if (_previewUsingAppleTv) {
      _previewUsingAppleTv = false;
      appleTvReleased = _releaseAppleTvPreviewPlayer();
    }
    if (releaseResources || kIsWeb) {
      _previewPlayer?.dispose();
      _previewPlayer = null;
      _previewController = null;
      unawaited(_releaseAppleTvPreviewPlayer());
    }

    if (_activePreviewKey != null || _previewReady || _pendingPreviewKey != null) {
      _activePreviewKey = null;
      _previewReady = false;
      _pendingPreviewKey = null;
    }
    _stopPreviewEncoding(after: appleTvReleased);
    _themeMusicService.setExternalAudioActive(false);
  }

  /// Disposes the player instead of stopping it. A stopped player keeps its
  /// stream loaded and rewinds to the start, and the requests that follow
  /// make the server start the transcode again right after it was told to stop.
  Future<void> _releaseAppleTvPreviewPlayer() {
    _appleTvPreviewCompletedSub?.cancel();
    _appleTvPreviewCompletedSub = null;
    final player = _appleTvPreviewPlayer;
    _appleTvPreviewPlayer = null;
    return player?.dispose() ?? Future<void>.value();
  }

  /// Tells the server to stop the preview's transcode. Scoped to the
  /// preview's own play session, so a running main playback transcode on the
  /// same device is left alone. Waits for [after], so a player that's still
  /// shutting down can't ask for the transcode again.
  void _stopPreviewEncoding({Future<void>? after}) {
    final client = _previewEncodingClient;
    final playSessionId = _previewPlaySessionId;
    _previewEncodingClient = null;
    _previewPlaySessionId = null;
    if (client == null || playSessionId == null) return;
    unawaited(
      (after ?? Future<void>.value())
          .then(
            (_) => client.playbackApi.stopActiveEncodings(
              deviceId: client.deviceInfo.id,
              playSessionId: playSessionId,
            ),
          )
          .catchError((_) {}),
    );
  }

  void _disposeSharedPreview() {
    _finishSharedPreview(releaseResources: true, updateUi: false);
  }

  Future<void> _startSharedPreview(
    AggregatedItem item,
    String previewKey,
  ) async {
    final mainPlaybackActive =
        _mainPlaybackActive || _playbackManager.state.isPlaying;
    if (_chromeFocusActive || mainPlaybackActive || !_isHomeRouteActive()) {
      _finishSharedPreview(releaseResources: true);
      return;
    }
    final requestId = ++_previewRequestId;

    _previewStopTimer?.cancel();
    if (kIsWeb) {
      _previewPlayer?.dispose();
      _previewPlayer = null;
      _previewController = null;
    } else {
      _previewPlayer?.stop();
    }
    if (_previewUsingMedia3) {
      await _media3PreviewBackend!.stop();
      _previewUsingMedia3 = false;
    }
    if (_previewUsingAppleTv) {
      await _releaseAppleTvPreviewPlayer();
      _previewUsingAppleTv = false;
    }
    _stopPreviewEncoding();
    _themeMusicService.setExternalAudioActive(true);

    try {
      final client = _clientForItem(item);
      if (client == null) {
        _finishSharedPreview();
        return;
      }
      final target = await _resolvePreviewTargetItem(client, item);
      if (!_isPreviewRequestActive(requestId, null) || target == null) {
        return;
      }

      final seekPosition = _previewSeekPosition(target);
      final playSessionId = '${DateTime.now().microsecondsSinceEpoch}';
      final previewUrl = _buildPreviewUrl(
        client,
        target,
        seekPosition,
        playSessionId,
      );
      final previewUri = Uri.tryParse(previewUrl);
      if (previewUri == null ||
          !previewUri.hasScheme ||
          previewUri.host.isEmpty) {
        _finishSharedPreview();
        return;
      }
      // Remembered so every finish path can tell the server to stop this
      // transcode instead of leaving the job to the idle reaper.
      _previewEncodingClient = client;
      _previewPlaySessionId = playSessionId;

      final previewAudioEnabled = widget.prefs.get(
        UserPreferences.previewAudioEnabled,
      );
      final previewVolume = kIsWeb ? 0.0 : (previewAudioEnabled ? 100.0 : 0.0);
      final useMedia3 = _useMedia3InlinePreview();
      final backend = useMedia3
          ? 'Media3'
          : PlatformDetection.useApplePreviewPlayer
          ? 'AVPlayer'
          : 'media_kit';
      final sourceProtocol = target.mediaSources.firstOrNull?['Protocol'];
      _logPreview(
        'item ${target.id}, ${sourceProtocol ?? 'unknown'} source, start at '
        '${seekPosition.inSeconds}s on $backend, $previewUrl',
      );
      await _audioArbiter.acquire(AudioProducer.inlinePreview);

      if (!_isPreviewRequestActive(requestId, previewKey)) {
        return;
      }

      // Set the key to trigger the video widget once arbiter finishes aquire.
      _activePreviewKey = previewKey;
      _pendingPreviewKey = null;
      _previewReady = false;

      if (useMedia3) {
        _previewUsingMedia3 = true;
        await _media3PreviewBackend!.setVolume(previewVolume);
        if (!_isPreviewRequestActive(requestId, previewKey)) {
          return;
        }

        await _media3PreviewBackend
            .play(<String, dynamic>{
              'url': previewUrl,
              'mediaType': 'video',
              'preview': true,
            })
            .timeout(_previewOpenTimeout);
        if (!_isPreviewRequestActive(requestId, previewKey)) {
          await _media3PreviewBackend.stop();
          return;
        }
      } else if (PlatformDetection.useApplePreviewPlayer) {
        _previewUsingMedia3 = false;
        _previewUsingAppleTv = true;
        final player = _ensureAppleTvSharedPreviewPlayer();
        await player
            .open(previewUrl, volume: previewVolume, startPosition: seekPosition)
            .timeout(_previewOpenTimeout);
        if (!_isPreviewRequestActive(requestId, previewKey)) {
          await player.stop();
          return;
        }
        await player.resume();
        if (!_isPreviewRequestActive(requestId, previewKey)) {
          await player.stop();
          return;
        }
      } else {
        _previewUsingMedia3 = false;
        final player = _ensureSharedPreviewPlayer();
        await player.setVolume(previewVolume);
        if (!_isPreviewRequestActive(requestId, previewKey)) {
          return;
        }

        await applyMpvClientCertificate(player, previewUrl);
        await player.open(Media(previewUrl)).timeout(_previewOpenTimeout);
        if (!_isPreviewRequestActive(requestId, previewKey)) {
          await player.stop();
          return;
        }

        if (previewAudioEnabled) {
          await player.setVolume(100.0);
          if (!_isPreviewRequestActive(requestId, previewKey)) {
            await player.stop();
            return;
          }
        }

        await player.setPlaylistMode(PlaylistMode.loop);
        if (!_isPreviewRequestActive(requestId, previewKey)) {
          await player.stop();
          return;
        }
      }
      _previewStopTimer = Timer(const Duration(seconds: 30), () {
        if (requestId == _previewRequestId && _activePreviewKey == previewKey) {
          _logPreview('stopping at the 30 second limit');
          _finishSharedPreview();
        }
      });

      if (_isPreviewRequestActive(requestId, previewKey)) {
        _previewReady = true;
      }
    } catch (e) {
      if (_isPreviewRequestActive(requestId, previewKey)) {
        _logPreview('could not start', error: e);
        _finishSharedPreview();
      }
    }
  }

  void _logPreview(String message, {Object? error}) {
    if (!GetIt.instance.isRegistered<LogService>()) return;
    GetIt.instance<LogService>().playback(
      'Home preview: $message',
      error: error,
    );
  }

  AppleTvPreviewPlayer _ensureAppleTvSharedPreviewPlayer() {
    final existing = _appleTvPreviewPlayer;
    if (existing != null) {
      return existing;
    }
    final player = AppleTvPreviewPlayer();
    _appleTvPreviewPlayer = player;
    _appleTvPreviewCompletedSub = player.completedStream.listen((_) {
      if (_previewUsingAppleTv) {
        _finishSharedPreview();
      }
    });
    return player;
  }

  Player _ensureSharedPreviewPlayer() {
    final existing = _previewPlayer;
    if (existing != null) {
      return existing;
    }

    final player = Player(
      configuration: const PlayerConfiguration(libass: false),
    );
    final platform = player.platform;
    if (platform is NativePlayer) {
      try {
        final dynamic native = platform;
        native.setProperty('network-timeout', '120');
      } catch (_) {}
    }
    _previewPlayer = player;
    _previewController = VideoController(
      player,
      configuration: VideoControllerConfiguration(
        hwdec: _homePreviewHwdecSetting(),
      ),
    );
    return player;
  }

  String? _homePreviewHwdecSetting() {
    final hwDecodingEnabled = widget.prefs.get(
      UserPreferences.hardwareDecoding,
    );
    if (!hwDecodingEnabled) {
      return 'no';
    }
    if (PlatformDetection.isAndroid && PlatformDetection.isTV) {
      return 'auto';
    }
    if (PlatformDetection.isLinux) {
      return 'auto-safe';
    }
    return null;
  }

  Future<AggregatedItem?> _resolvePreviewTargetItem(
    MediaServerClient client,
    AggregatedItem item,
  ) async {
    try {
      String targetId = item.id;
      Map<String, dynamic> fallbackRawData = item.rawData;

      if (item.type == 'Series') {
        // try NextUp to respect user progress, and avoid empty folder search
        final nextUpData = await client.itemsApi.getNextUp(
          seriesId: item.id,
          limit: 1,
        );
        final nextUpItems = (nextUpData['Items'] as List?)
            ?.cast<Map<String, dynamic>>()
            .toList();

        if (nextUpItems != null && nextUpItems.isNotEmpty) {
          final nextUp = nextUpItems.first;
          // Skip specials (Season 0) if they appear in Next Up
          if ((nextUp['ParentIndexNumber'] as int?) != 0) {
            targetId = nextUp['Id']?.toString() ?? '';
            fallbackRawData = nextUp;
          }
        }

        // If we still only have the Series ID, we couldn't find a valid episode
        if (targetId == item.id) return null;
      }

      try {
        final itemData = await client.itemsApi.getItem(targetId);
        return AggregatedItem(
          id: targetId,
          serverId: item.serverId,
          rawData: itemData,
        );
      } catch (_) {
        return AggregatedItem(
          id: targetId,
          serverId: item.serverId,
          rawData: fallbackRawData,
        );
      }
    } catch (_) {
      return null;
    }
  }

  Duration _previewSeekPosition(AggregatedItem item) {
    final resume = _playbackPositionFromRaw(item);
    if (resume != null && resume > Duration.zero) {
      return resume;
    }

    final duration = item.runtime;
    if (duration != null && duration > Duration.zero) {
      // If the video is shorter than 15 minutes, start at 0 instead of 3 mins
      if (duration < const Duration(minutes: 15)) {
        return Duration.zero;
      }
    }

    return const Duration(minutes: 3);
  }

  Duration? _playbackPositionFromRaw(AggregatedItem item) {
    final userData = item.rawData['UserData'];
    if (userData is! Map) {
      return item.playbackPosition;
    }

    final rawTicks = userData['PlaybackPositionTicks'];
    if (rawTicks is num && rawTicks > 0) {
      return Duration(microseconds: rawTicks.toInt() ~/ 10);
    }

    return item.playbackPosition;
  }

  String _buildPreviewUrl(
    MediaServerClient client,
    AggregatedItem item,
    Duration startPosition,
    String playSessionId,
  ) {
    if (item.id.isEmpty) return '';

    final baseUri = Uri.tryParse(client.baseUrl.trim());
    if (baseUri == null || !baseUri.hasScheme || baseUri.host.isEmpty) {
      return '';
    }

    final mediaSourceId = item.mediaSources.isNotEmpty
        ? item.mediaSources.first['Id']?.toString()
        : null;
    final audioIndex = _getPreferredAudioIndex(item);
    final startTicks = startPosition.inMicroseconds * 10;
    // AVPlayer never reaches readyToPlay on a growing progressive transcode,
    // so the preview stays blank until the open times out. HLS is the form
    // AVFoundation reads natively, so the Apple preview player asks for the
    // segmented version of the same request.
    final usesHlsPreview = !kIsWeb && PlatformDetection.useApplePreviewPlayer;
    final streamPath = kIsWeb
        ? 'stream.mp4'
        : usesHlsPreview
        ? 'master.m3u8'
        : 'stream';
    final params = <String, String>{
      'Static': 'false',
      // The transcode is registered against these two, and stopping it later
      // looks it up the same way.
      'PlaySessionId': playSessionId,
      if (client.deviceInfo.id.isNotEmpty) 'DeviceId': client.deviceInfo.id,
      'videoCodec': 'h264',
      'audioCodec': 'aac',
      'maxVideoBitDepth': '8',
      'videoBitRate': '4000000',
      'maxWidth': '1280',
      'maxHeight': '720',
      'audioBitRate': '96000',
      'audioChannels': '2',
      // No subtitle index is asked for, so leaving Drop off burns nothing in.
      if (client.serverType.supportsSubtitleDrop) 'subtitleMethod': 'Drop',
      if (kIsWeb) 'container': 'mp4',
      if (kIsWeb) 'TranscodingContainer': 'mp4',
      // The server copies this into the segment urls it writes and then refuses
      // its own segment for carrying it, so every segment fails. The Apple
      // player seeks to the same offset after it opens instead.
      if (startTicks > 0 && !usesHlsPreview) 'StartTimeTicks': '$startTicks',
      'MediaSourceId': ?mediaSourceId,
      'AudioStreamIndex': ?audioIndex?.toString(),
      if (client.accessToken != null)
        client.serverType.tokenQueryParam: client.accessToken!,
    };

    final normalizedBasePath = baseUri.path.endsWith('/')
        ? baseUri.path.substring(0, baseUri.path.length - 1)
        : baseUri.path;
    final fullPath = '$normalizedBasePath/Videos/${item.id}/$streamPath';

    return baseUri.replace(path: fullPath, queryParameters: params).toString();
  }

  int? _getPreferredAudioIndex(AggregatedItem item) {
    final allAudio = item.mediaStreams.where((s) => s['Type'] == 'Audio').toList();
    if (allAudio.isEmpty) return null;

    final preferred = widget.prefs.get(UserPreferences.defaultAudioLanguage).trim();
    List<Map<String, dynamic>> candidates = [];

    // find tracks matching the preferred language
    if (preferred.isNotEmpty) {
      final norm = normalizeLanguage(preferred);
      final iso3 = toIso3Language(norm);
      candidates = allAudio.where((s) {
        final lang = (s['Language'] as String?)?.trim();
        return languageMatchesPreferred(lang, norm, iso3);
      }).toList();
    }

    // if no language matches (or no preference set), use all audio tracks
    final finalPool = candidates.isNotEmpty ? candidates : allAudio;

    // return if only one option remains
    if (finalPool.length == 1) return finalPool.first['Index'] as int?;

    // Tie breaker selection
    // Prefer tracks not marked as Commentary or Audio Description
    // Prefer the track marked as Default
    // Prefer the lowest index
    final bestMatch = finalPool.firstWhere(
          (s) => s['IsCommentary'] != true &&
          s['IsAudioDescription'] != true &&
          s['IsDefault'] == true,
      orElse: () => finalPool.firstWhere(
            (s) => s['IsCommentary'] != true && s['IsAudioDescription'] != true,
        orElse: () => finalPool.first,
      ),
    );

    return bestMatch['Index'] as int?;
  }

  bool _isMediaBarIncluded() {
    if (!_isMediaBarEnabledByMode()) {
      return false;
    }

    final mediaBarState = widget.mediaBarViewModel.state;
    return mediaBarState is MediaBarLoading ||
        mediaBarState is MediaBarError ||
        (mediaBarState is MediaBarReady && mediaBarState.items.isNotEmpty);
  }

  bool _isHomeRouteActive() {
    final path = appRouter.routerDelegate.currentConfiguration.uri.path;
    final onHomePath =
        path == Destinations.home || path.startsWith('${Destinations.home}/');
    if (!onHomePath || !mounted) return false;
    final route = ModalRoute.of(context);
    return route?.isCurrent ?? true;
  }

  bool _mayRestoreHomeFocus() {
    return _isHomeRouteActive() &&
        !SettingsPanel.isOpenNotifier.value &&
        !OverlaySheetController.hasOpenSheet;
  }

  bool _isHomeRowsStyleV2() {
    return widget.prefs.get(UserPreferences.homeRowsStyle) == HomeRowsStyle.v2;
  }

  PosterSize _homePosterSize() {
    final prefs = widget.prefs;
    if (!_isHomeRowsStyleV2()) return prefs.get(UserPreferences.posterSize);
    return modernPosterSize(prefs);
  }

  bool _showHomeRowInfoOverlay() {
    if (PlatformDetection.useMobileUi) {
      return false;
    }
    if (_isHomeRowsStyleV2()) {
      return false;
    }
    return widget.prefs.get(UserPreferences.homeRowInfoOverlay);
  }

  void _prefetchV2FocusedImage(
    AggregatedItem item, {
    required double v2ImageHeight,
    required double v2FocusedWidth,
    required bool useSeriesThumbs,
  }) {
    if (!mounted || PlatformDetection.useMobileUi) return;

    if (_v2FocusPrefetchedUrls.length > 800) {
      _v2FocusPrefetchedUrls.clear();
    }

    final requestScale = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0);
    final imageApi = widget.viewModel.imageApiForServer(item.serverId);
    final url = _resolveV2FocusedImageUrl(
      item,
      imageApi,
      v2ImageHeight,
      useSeriesThumbs,
      requestScale,
      isPrefetch: true,
    );
    if (url == null || url.isEmpty) return;
    if (!_v2FocusPrefetchedUrls.add(url)) return;
    unawaited(
      BoundedNetworkImage.precache(
        context,
        url,
        layoutWidth: v2FocusedWidth,
        maxWidth: MediaCard.decodeMaxWidthFor(v2FocusedWidth / v2ImageHeight),
        // Never ahead of the posters on screen, still loading.
        priority: ImageFetchPriority.low,
      ).catchError((_) {
        _v2FocusPrefetchedUrls.remove(url);
      }),
    );
  }

  void _prefetchV2FocusNeighbors({
    required HomeRow row,
    required int focusedIndex,
    required double v2ImageHeight,
    required double v2FocusedWidth,
    required bool useSeriesThumbs,
  }) {
    if (_keepsUpright(row, widget.prefs)) return;
    final last = _lastModernFocus;
    _lastModernFocus = (row.id, focusedIndex);
    final light = VjodLight.on;
    final neighbors = neighborsToPrefetch(
      focused: focusedIndex,
      previous: last != null && last.$1 == row.id ? last.$2 : null,
      itemCount: row.items.length,
      light: light,
    );
    void prefetch() {
      for (final i in neighbors) {
        _prefetchV2FocusedImage(
          row.items[i],
          v2ImageHeight: v2ImageHeight,
          v2FocusedWidth: v2FocusedWidth,
          useSeriesThumbs: useSeriesThumbs,
        );
      }
    }

    _neighborPrefetchTimer?.cancel();
    if (light) {
      // A held arrow passes cards nobody stops on.
      _neighborPrefetchTimer = Timer(_neighborPrefetchDelay, prefetch);
    } else {
      prefetch();
    }
  }

  /// Rows this far from the focused one warm their lead image when built.
  /// Every row in the cache extent used to, which at a cold start put about
  /// fifteen landscape decodes in the same batch as the visible posters.
  static const _v2LeadPrefetchRowDistance = 2;

  void _prefetchV2RowLeadImage({
    required HomeRow row,
    required int rowIndex,
    required double v2ImageHeight,
    required double v2FocusedWidth,
    required bool useSeriesThumbs,
  }) {
    if (row.isAudio || row.items.isEmpty || _keepsUpright(row, widget.prefs)) return;
    final focusedRow = _activeFocusedRowIndex ?? 0;
    if ((rowIndex - focusedRow).abs() > _v2LeadPrefetchRowDistance) return;
    _prefetchV2FocusedImage(
      row.items.first,
      v2ImageHeight: v2ImageHeight,
      v2FocusedWidth: v2FocusedWidth,
      useSeriesThumbs: useSeriesThumbs,
    );
  }

  void _primeV2FocusedRatings(AggregatedItem item) {
    if (!widget.prefs.get(UserPreferences.enableAdditionalRatings)) {
      return;
    }

    final itemKey = _previewKeyFor(item);
    if (_v2AdditionalRatingsByKey.containsKey(itemKey)) {
      return;
    }
    if (_v2RatingsRequests.containsKey(itemKey)) {
      return;
    }

    final request = _loadV2FocusedRatings(item, itemKey).whenComplete(() {
      _v2RatingsRequests.remove(itemKey);
    });
    _v2RatingsRequests[itemKey] = request;
  }

  Future<void> _loadV2FocusedRatings(
    AggregatedItem item,
    String itemKey,
  ) async {
    final clientFactory = GetIt.instance<MediaServerClientFactory>();
    final resolveClient =
        clientFactory.getClientIfExists(item.serverId) ??
        clientFactory.getActiveClient();

    final result = await GetIt.instance<MdbListRepository>().getRatingsForItem(
      item,
      resolveClient: resolveClient,
      episodeRatingsEnabled: widget.prefs.canFetchEpisodeRatings,
    );
    if (!mounted || result == null || result.isEmpty) {
      return;
    }

    _v2AdditionalRatingsNotifier.value = {
      ..._v2AdditionalRatingsByKey,
      itemKey: result,
    };
  }

  double _mediaBarHeight() {
    final size = MediaQuery.sizeOf(context);
    final screenHeight = size.height;
    final screenWidth = size.width;

    if (_isBannerMode()) {
      if (PlatformDetection.isTV) return 320.0;
      if (!PlatformDetection.useMobileUi) return 240.0;
      return 200.0;
    }

    if (_isAyaMode()) {
      return screenHeight * 0.65;
    }

    // Tonight's picks leave the head of the first row in view, so the rows
    // below are never a surprise.
    final isVjod = UserPreferences.normalizeMediaBarMode(
          widget.prefs.get(UserPreferences.mediaBarMode),
        ) ==
        UserPreferences.mediaBarModeVjod;
    if (isVjod && !PlatformDetection.useMobileUi) {
      // The mock-up's banner and the row it carries, 700 of its 1280 wide.
      final scale = (screenWidth / 1280).clamp(0.6, 1.2);
      // Without a row to carry, only the picture and its buttons are left.
      final tall = widget.viewModel.bannerRow == null ? 504 : 700;
      return (tall * scale).clamp(0.0, screenHeight);
    }

    if (!PlatformDetection.useMobileUi) {
      return screenHeight;
    }

    final isLandscape = screenWidth > screenHeight;
    if (isLandscape) {
      // An opened foldable held sideways is as wide as a tablet: a banner as
      // tall as the screen would hide every row under it.
      return ScreenForm.of(context) == ScreenForm.unfolded
          ? screenHeight * 0.62
          : screenHeight;
    }

    final mediaBarMode = UserPreferences.normalizeMediaBarMode(
      widget.prefs.get(UserPreferences.mediaBarMode),
    );
    if (mediaBarMode == UserPreferences.mediaBarModeMakd) {
      return screenHeight * 0.46;
    }

    // A cover screen runs out of height first: a shorter banner leaves the
    // first row in view.
    if (ScreenForm.of(context) == ScreenForm.cover) {
      return screenHeight * 0.46;
    }

    // The pick's title, details and buttons sit on the artwork.
    if (isVjod) return screenHeight * 0.62;

    return screenHeight * 0.55;
  }

  bool _isBookshelfMode() {
    final mode = UserPreferences.normalizeMediaBarMode(
      widget.prefs.get(UserPreferences.mediaBarMode),
    );
    return mode == UserPreferences.mediaBarModeBookshelf ||
        mode == UserPreferences.mediaBarModeGallery;
  }

  bool _isBannerMode() {
    final mode = UserPreferences.normalizeMediaBarMode(
      widget.prefs.get(UserPreferences.mediaBarMode),
    );
    return mode == UserPreferences.mediaBarModeBanner;
  }

  bool _isAyaMode() {
    final mode = UserPreferences.normalizeMediaBarMode(
      widget.prefs.get(UserPreferences.mediaBarMode),
    );
    return mode == UserPreferences.mediaBarModeAya;
  }

  double _pinnedInfoCollapseOffset() => homeInfoCollapseOffset(
    barHeight: _mediaBarHeight(),
    bandBottom: _overlayBottom,
    keepsRoom: _keepsInfoRoom(),
    transition: _pinTransitionDistance,
  );

  /// Whether the rows leave the pinned info band its own room, see
  /// [homeKeepsInfoRoom].
  bool _keepsInfoRoom() => homeKeepsInfoRoom(
    underVjodBar:
        _isMediaBarIncluded() &&
        UserPreferences.normalizeMediaBarMode(
              widget.prefs.get(UserPreferences.mediaBarMode),
            ) ==
            UserPreferences.mediaBarModeVjod,
    remote: PlatformDetection.isTV,
    barHeight: _isMediaBarIncluded() ? _mediaBarHeight() : 0,
    bandBottom: _overlayBottom,
    transition: _pinTransitionDistance,
  );

  Future<void> _revealAndScrollToPinnedInfo({
    bool ignoreScrollCooldown = false,
    bool fromMouseHover = false,
  }) async {
    if (_infoRevealed) return;
    if (!_showHomeRowInfoOverlay()) return;

    final now = DateTime.now();
    if (!ignoreScrollCooldown &&
        _lastScrollTime != null &&
        now.difference(_lastScrollTime!).inMilliseconds < 350) {
      return;
    }

    // The hero belongs to the media bar until the user deliberately moves
    // down into the rows. A tile that takes focus on its own at startup must
    // not paint the info band over it.
    if ((fromMouseHover || !_verticalNavInFlight) &&
        _isMediaBarIncluded() &&
        !_isBannerMode() &&
        _scrollController.hasClients &&
        _scrollController.offset < _pinnedInfoCollapseOffset()) {
      return;
    }

    if (mounted) {
      _infoRevealed = true;
    }
  }

  void _navigateFromMediaBarToNavbar() {
    widget.onItemSelected(
      null,
      preserveBackground: _isAyaMode(),
    );
    if (_scrollController.hasClients && _scrollController.offset > 0) {
      unawaited(
        _scrollController.animateTo(
          0,
          duration: _focusHandoffDuration,
          curve: _focusHandoffCurve,
        ),
      );
    }
    _requestFocusToNavbar();
  }

  void _focusContentFromNavbar() {
    if (!_mayRestoreHomeFocus()) return;

    if (_isMediaBarIncluded()) {
      if (mounted && !_mediaBarVisible) {
        setState(() => _mediaBarVisible = true);
      }
      // Drawn over the bar, the info band would hide what takes the focus.
      if (_infoRevealed && !_keepsInfoRoom()) _infoRevealed = false;
      if (_mediaBarFocusNode.context != null) {
        _mediaBarFocusNode.requestFocus();
      } else {
        _requestMediaBarFocus(force: true);
      }
      return;
    }

    final activeRow = _activeFocusedRowIndex;
    if (activeRow != null && _requestRowFocusFromMemory(activeRow)) {
      return;
    }

    final rows = widget.viewModel.homeRows;
    for (var rowIndex = 0; rowIndex < rows.length; rowIndex++) {
      if (!_rowHasFocusableItems(rows[rowIndex])) continue;
      if (_requestRowFocusFromMemory(rowIndex, preferredIndex: 0)) {
        return;
      }
    }

    _ensureInitialHomeFocus(rows);
  }

  void _requestFocusToNavbar({int attempt = 0}) {
    if (!mounted) return;
    final focusNavbar = NavigationLayout.focusNavbarNotifier.value;
    if (focusNavbar != null) {
      focusNavbar();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final navbarPosition = widget.prefs.get(UserPreferences.navbarPosition);
        final primary = FocusManager.instance.primaryFocus;
        final ctx = primary?.context;
        if (primary != null && ctx != null) {
          final box = ctx.findRenderObject();
          if (box is RenderBox) {
            final global = box.localToGlobal(Offset.zero);
            final isTopNavbarFocus =
                navbarPosition == NavbarPosition.top && global.dy < 120;
            final isLeftSidebarFocus =
                navbarPosition == NavbarPosition.left && global.dx < 220;
            if (isTopNavbarFocus || isLeftSidebarFocus) {
              return;
            }
          }
        }
        if (attempt < 4) {
          _requestFocusToNavbar(attempt: attempt + 1);
        } else {
          // The navbar callback never landed, likely stale or disposed
          // chrome. The content wrappers are all skipTraversal, so
          // directional traversal can't reach the navbar either. Put focus
          // back on content rather than letting it evaporate.
          _focusFirstAvailableHomeTarget(allowNavbarFallback: false);
        }
      });
      return;
    }
    if (attempt < 4) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _requestFocusToNavbar(attempt: attempt + 1);
      });
    } else {
      _focusFirstAvailableHomeTarget(allowNavbarFallback: false);
    }
  }

  Future<void> _moveFocusFromMediaBarToRows() async {
    if (!_mediaBarFocusNode.hasFocus) {
      return;
    }

    if (!_isMediaBarIncluded()) {
      FocusScope.of(context).nextFocus();
      return;
    }
    _finishSharedPreview(releaseResources: true);
    _forceRevealOnNextRowFocusFromMediaBar = true;
    if (mounted &&
        _mediaBarVisible &&
        !_isBannerMode() &&
        !_isAyaMode() &&
        !_isBookshelfMode()) {
      _mediaBarVisible = false;
    }
    // Focus moves right away and the row's own scroll clears the bar, so a
    // second Down during the scroll isn't lost.
    await _focusAdjacentRowItem(widget.viewModel.homeRows, -1, 1);
  }

  void _onHomeRowTileFocused(AggregatedItem? item) {
    // VJOD 5.8: a poster that stays selected has its fiche asked for ahead.
    // Not on a small device (5.11): the extra work there costs more than it saves.
    if (PlatformDetection.isTV && !VjodLight.on) {
      final client = item == null ? null : _clientForItem(item);
      ItemPrefetch.selected(
        client == null ? null : item!.id,
        (id) => client!.itemsApi.getItem(id),
      );
    }
    final forceReveal = _forceRevealOnNextRowFocusFromMediaBar;
    _forceRevealOnNextRowFocusFromMediaBar = false;
    widget.onItemSelected(item);
    unawaited(_revealAndScrollToPinnedInfo(ignoreScrollCooldown: forceReveal));
    _finishSharedPreview();
  }

  Future<void> _moveFocusFromRowsToMediaBar() async {
    // This path scrolls to the top on its own, so drop the return anchor
    // rather than let the delayed realign pull back down.
    _returnScrollRowId = null;
    final generation = ++_verticalNavGeneration;
    _verticalNavInFlight = true;
    try {
      _finishSharedPreview(releaseResources: true);
      widget.onItemSelected(
          null,
          preserveBackground: _isAyaMode(),
      );
      if (mounted) {
        setState(() {
          _infoRevealedNotifier.value = false;
          _mediaBarVisible = true;
          _activeFocusedRowIndex = null;
          _updateOffsets();
        });
      }
      if (!_isMediaBarIncluded()) {
        _navigateFromMediaBarToNavbar();
        return;
      }

      // Focus the bar before scrolling, so a quick Down comes back to the
      // first row instead of skipping ahead from the row that still had focus.
      if (_mediaBarFocusNode.context != null) {
        _mediaBarFocusNode.requestFocus();
      }

      if (_scrollController.hasClients && _scrollController.offset > 0) {
        await _scrollController.animateTo(
          0,
          duration: _focusHandoffDuration,
          curve: _focusHandoffCurve,
        );
      }

      if (!mounted ||
          generation != _verticalNavGeneration ||
          _mediaBarFocusNode.hasFocus) {
        return;
      }

      final navComplete = Completer<void>();
      late final VoidCallback focusListener;
      focusListener = () {
        if (_mediaBarFocusNode.hasFocus && !navComplete.isCompleted) {
          navComplete.complete();
        }
      };
      _mediaBarFocusNode.addListener(focusListener);

      _requestMediaBarFocus(force: true);

      if (_mediaBarFocusNode.hasFocus && !navComplete.isCompleted) {
        navComplete.complete();
      }

      await navComplete.future.timeout(
        const Duration(milliseconds: 450),
        onTimeout: () {},
      );
      _mediaBarFocusNode.removeListener(focusListener);

      if (mounted &&
          generation == _verticalNavGeneration &&
          !_mediaBarFocusNode.hasFocus) {
        if (!_mediaBarVisible) {
          setState(() => _mediaBarVisible = true);
        }
        _requestMediaBarFocus(force: true);
      }
    } finally {
      if (generation == _verticalNavGeneration) _verticalNavInFlight = false;
    }
  }

  void _requestMediaBarFocus({int attempt = 0, bool force = false}) {
    if (!mounted ||
        (!force && _initialFocusResolved) ||
        !_isMediaBarIncluded()) {
      return;
    }
    if (!_isHomeRouteActive()) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_isMediaBarIncluded()) return;
      if (!_isHomeRouteActive()) return;

      if (_mediaBarFocusNode.context == null) {
        if (attempt < 8) {
          Future<void>.delayed(const Duration(milliseconds: 50), () {
            if (!mounted) return;
            _requestMediaBarFocus(attempt: attempt + 1, force: force);
          });
        }
        return;
      }

      _mediaBarFocusNode.requestFocus();
      if (_mediaBarFocusNode.hasFocus) {
        _initialFocusResolved = true;
        return;
      }

      if (attempt < 8) {
        Future<void>.delayed(const Duration(milliseconds: 50), () {
          if (!mounted) return;
          _requestMediaBarFocus(attempt: attempt + 1, force: force);
        });
      }
    });
  }

  GlobalKey _rowKey(int rowIndex) {
    return _rowKeys.putIfAbsent(_rowIdForIndex(rowIndex), () => GlobalKey());
  }

  GlobalKey _rowContainerKey(int rowIndex) {
    return _rowContainerKeys.putIfAbsent(
      _rowIdForIndex(rowIndex),
      () => GlobalKey(),
    );
  }

  String _rowIdForIndex(int rowIndex) {
    final rows = widget.viewModel.homeRows;
    if (rowIndex >= 0 && rowIndex < rows.length) return rows[rowIndex].id;
    return '__row_$rowIndex';
  }

  ScrollController _rowHorizontalController(int rowIndex) {
    final rowId = _rowIdForIndex(rowIndex);
    return _rowHorizontalControllers.putIfAbsent(rowId, () {
      final controller = ScrollController(
        initialScrollOffset: _rowHorizontalOffsetsById[rowId] ?? 0.0,
      );
      controller.addListener(() => _onRowScrolled(rowId, controller));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _maybeLoadMoreForRow(rowId, controller);
      });
      return controller;
    });
  }

  static const double _loadMoreTriggerDistance = 600.0;

  Timer? _resizeCheckDebounce;

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    _resizeCheckDebounce?.cancel();
    _resizeCheckDebounce = Timer(const Duration(milliseconds: 150), () {
      if (!mounted) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _checkAllRowsFillViewport();
      });
    });
  }

  void _onRowScrolled(String rowId, ScrollController controller) {
    if (!controller.hasClients) return;
    _rowHorizontalOffsetsById[rowId] = controller.offset;
    _maybeLoadMoreForRow(rowId, controller);
  }

  void _maybeLoadMoreForRow(String rowId, ScrollController controller) {
    if (!controller.hasClients) return;
    final rowIndex = widget.viewModel.homeRows.indexWhere((r) => r.id == rowId);
    if (rowIndex < 0) return;
    if (!widget.viewModel.homeRows[rowIndex].hasMore) return;
    final remaining = controller.position.maxScrollExtent - controller.offset;
    if (remaining <= _loadMoreTriggerDistance) {
      widget.viewModel.loadMoreForRow(rowId);
    }
  }

  void _checkAllRowsFillViewport() {
    for (final entry in _rowHorizontalControllers.entries) {
      _maybeLoadMoreForRow(entry.key, entry.value);
    }
  }

  void _scrollHomeRowHorizontal(int rowIndex, double delta) {
    final controller = _rowHorizontalControllers[_rowIdForIndex(rowIndex)];
    if (controller == null || !controller.hasClients) return;

    final target = (controller.offset + delta).clamp(
      0.0,
      controller.position.maxScrollExtent,
    );
    controller.animateTo(
      target,
      duration: const Duration(milliseconds: 380),
      curve: Curves.easeInOut,
    );
  }

  LockedFocusRowState? _rowStateOf(int rowIndex) {
    return _rowKeys[_rowIdForIndex(rowIndex)]?.currentState
        as LockedFocusRowState?;
  }

  BuildContext? _rowContextOf(int rowIndex) {
    return _rowKeys[_rowIdForIndex(rowIndex)]?.currentContext;
  }

  double _staticRowHeight(int rowIndex) {
    final row = rowIndex < widget.viewModel.homeRows.length ? widget.viewModel.homeRows[rowIndex] : null;
    if (row == null) return 0.0;

    final cached = _staticRowHeightCache[rowIndex];
    if (cached != null) {
      return cached;
    }

    final prefs = widget.prefs;
    final posterSize = _homePosterSize();

    final desktopScale = _desktopUiScaleFactor();
    final metadataScale = desktopScale;
    final isRowsV2 = _isRowModern(row, prefs);
    final fullScreenRows = _fullScreenRowsEnabled(prefs);
    final platformScale = _rowPlatformScale(row, desktopScale);

    double childHeight = 0.0;
    if (row.isLoading) {
      if (row.rowType == HomeRowType.liveTv ||
          row.rowType == HomeRowType.libraryTilesSmall) {
        final squarePosterSide = _squarePosterSide(posterSize);
        childHeight = squarePosterSide + (56 * metadataScale);
      } else if (isRowsV2) {
        final imageHeight = modernImageHeight(posterSize, platformScale);
        final budget = _v2MetadataBudgetFor(row, prefs);
        childHeight = imageHeight + (budget * metadataScale) + (10 * metadataScale);
      } else {
        final imageHeight = posterSize.portraitHeight.toDouble() * platformScale;
        final headroom = _focusHeadroom(
          imageHeight,
          prefs.get(UserPreferences.cardFocusExpansion),
        );
        childHeight =
            imageHeight +
            (_classicCardMetadataHeight * metadataScale) +
            (10 * metadataScale) +
            headroom;
      }
    } else if (row.id == HomeViewModel.vjodMoodRowId) {
      final chips = _vjodMoodChipRowHeight(metadataScale);
      return _staticRowHeightCache[rowIndex] = homeRowExtentFor(
        estimated: _libraryRowExtent(chips, metadataScale: metadataScale),
        needed: _noteRowNeeds(rowIndex, row, chips),
      );
    } else if (_isWideRow(row)) {
      childHeight = _wideRowHeight + 12 * metadataScale;
    } else if (row.rowType == HomeRowType.liveTv ||
        row.rowType == HomeRowType.libraryTilesSmall) {
      final squarePosterSide = _squarePosterSide(posterSize);
      final headroom = _focusHeadroom(
        squarePosterSide,
        prefs.get(UserPreferences.cardFocusExpansion),
      );
      childHeight = squarePosterSide + (56 * metadataScale) + headroom;
    } else {
      final isSeerrRowOverride = _isSeerrFilterRow(row);
      final rowImageType = isSeerrRowOverride
          ? ImageType.thumb
          : (isRowsV2 ? ImageType.poster : _homeRowImageTypeForRow(row, prefs));
      var maxCardHeight = 0.0;
      var maxImageHeight = 0.0;
      if (isRowsV2) {
        final imageHeight = modernImageHeight(posterSize, platformScale);
        maxImageHeight = imageHeight;
        final budget = _v2MetadataBudgetFor(row, prefs);
        maxCardHeight = imageHeight +
            (budget * metadataScale) +
            MediaCard.plankRoom(_plankScaleFor(row, prefs));
      } else {
        for (final item in row.items) {
          final aspectRatio = _aspectRatioForRowItem(item, row, rowImageType);
          final imageHeight = (aspectRatio > 1
              ? posterSize.landscapeHeight.toDouble()
              : posterSize.portraitHeight.toDouble()) * platformScale;
          if (imageHeight > maxImageHeight) maxImageHeight = imageHeight;
          final cardHeight = imageHeight + (_classicCardMetadataHeight * metadataScale);
          if (cardHeight > maxCardHeight) {
            maxCardHeight = cardHeight;
          }
        }
        if (maxCardHeight == 0.0) {
          maxImageHeight = posterSize.portraitHeight.toDouble() * platformScale;
          maxCardHeight = maxImageHeight + (_classicCardMetadataHeight * metadataScale);
        }
        maxCardHeight += _classicRowPadding(row, prefs) +
            MediaCard.plankRoom(_plankScaleFor(row, prefs));
      }
      final headroom = _focusHeadroom(
        maxImageHeight,
        prefs.get(UserPreferences.cardFocusExpansion),
      );
      childHeight = maxCardHeight + (10 * metadataScale) + headroom;
    }

    final subtitle = _rowSubtitle(row, AppLocalizations.of(context));
    final hasSubtitle = subtitle != null &&
        (row.rowType != HomeRowType.liveTv &&
            row.rowType != HomeRowType.libraryTilesSmall);
    final headerPaddingTop = isRowsV2 ? 6.0 : 16.0;
    final headerPaddingBottom = isRowsV2 ? 1.0 : 8.0;
    final titleHeight = 20.0 * metadataScale;
    final subtitleHeight = hasSubtitle ? (18.0 * metadataScale) : 0.0;
    final headerHeight = headerPaddingTop + headerPaddingBottom + titleHeight + subtitleHeight;

    var totalHeight = childHeight + headerHeight;
    if (!fullScreenRows) {
      if (isRowsV2) {
        final customHeight = prefs.get(UserPreferences.modernHomeRowsPadding).toDouble();
        var offset = (customHeight - 400.0).clamp(-40.0, 200.0);
        if (PlatformDetection.useMobileUi) {
          totalHeight += 20.0;
          offset = offset / 2.0;
        } else if (_isLibraryRow(row)) {
          totalHeight += 100.0;
        }
        totalHeight += offset;
      } else if (_isLibraryRow(row)) {
        final classicPadding = prefs
            .get(UserPreferences.classicHomeRowsPadding)
            .toDouble();
        totalHeight += (classicPadding - 10.0).clamp(0.0, 120.0);
      }
    }
    totalHeight = homeRowExtentFor(
      estimated: totalHeight,
      needed: _noteRowNeeds(
        rowIndex,
        row,
        !row.isLoading && _isWideRow(row) ? _wideRowHeight : childHeight,
      ),
    );
    _staticRowHeightCache[rowIndex] = totalHeight;
    return totalHeight;
  }

  /// What the row can't do without: VJOD's header, larger than the one the
  /// estimates above were made for, and what it holds. Zero under the other
  /// themes, whose header they know.
  double _noteRowNeeds(int rowIndex, HomeRow row, double childHeight) =>
      _rowNeedsCache[rowIndex] = _vjodTheme
          ? _vjodRowHeaderHeight(row) + childHeight
          : 0.0;

  double _vjodRowHeaderHeight(HomeRow? row) =>
      _vjodRowHeaderPadding.vertical +
      VjodRowHeader.heightFor(
        context,
        scale: _vjodRowScale,
        withChoices: _isTop10WithSwitch(row),
      );

  double _tvTargetTopForRow(int rowIndex) {
    final defaultTop = _overlayBottom + 8.0;
    final row = rowIndex < widget.viewModel.homeRows.length ? widget.viewModel.homeRows[rowIndex] : null;
    if (row == null) return defaultTop;
    final isRowsV2 = _isRowModern(row, widget.prefs);

    final fullScreenRows = _fullScreenRowsEnabled(widget.prefs);
    if (fullScreenRows) {
      final stackRender = context.findRenderObject();
      final viewportHeight = (stackRender is RenderBox && stackRender.hasSize)
          ? stackRender.size.height
          : MediaQuery.sizeOf(context).height;
      final desktopScale = widget.prefs
          .get(UserPreferences.desktopUiScale)
          .scaleFactor;
      final ratingsEnabled =
          widget.prefs.get(UserPreferences.enableAdditionalRatings) as bool? ??
          false;
      final extraHeight = ratingsEnabled ? (32.0 * desktopScale) : 0.0;
      final rowHeight = _staticRowHeight(rowIndex) + extraHeight;

      if (isRowsV2) {
        final targetTop = (viewportHeight - rowHeight) / 2.0;
        return targetTop.clamp(defaultTop, double.infinity);
      }
      return defaultTop;
    }

    if (rowIndex == 0 && _rowTopOffsets.isNotEmpty) {
      if (_isMediaBarIncluded() && !_isBannerMode()) {
        return defaultTop;
      }
      if (!_isMediaBarIncluded() || !isRowsV2) {
        return _rowTopOffsets[0];
      }
    }

    return defaultTop;
  }

  Future<void> _scrollTvRowIntoOverlayBand(int rowIndex) async {
    if (!mounted) return;
    final targetOffset = _restingOffsetForRow(rowIndex);
    if (targetOffset == null) return;
    if ((targetOffset - _scrollController.offset).abs() <= 1.0) return;

    await _scrollController.animateTo(
      targetOffset,
      duration: _focusHandoffDuration,
      curve: _focusHandoffCurve,
    );
  }

  /// The offset [rowIndex] comes to rest at. Picks its band the same way
  /// [_focusAdjacentRowItem] does, so landing here leaves a following d-pad
  /// press or idle snap with nothing to move.
  double? _restingOffsetForRow(int rowIndex) {
    if (!_scrollController.hasClients) return null;
    if (rowIndex < 0 || rowIndex >= _rowTopOffsets.length) return null;
    final useTvBand = _fullScreenRowsEnabled(widget.prefs);
    final targetTop = useTvBand
        ? _tvTargetTopForRow(rowIndex)
        : _desktopRowFocusTargetTop();
    return (_rowTopOffsets[rowIndex] - targetTop).clamp(
      0.0,
      _scrollController.position.maxScrollExtent,
    );
  }

  /// Puts the viewport back on the row home was anchored to before a details
  /// route covered it. Restoring focus fires no scroll event, so nothing else
  /// corrects an offset the layout moved out from under: the focused row
  /// spacing drops and returns, banner mode collapses the info placeholder,
  /// the return refresh can delete a row, and the framework's own pop focus
  /// can park the list between the media bar and the first row.
  ///
  /// Always call this a frame late. The focus request only reaches
  /// [_onRowFocusTracked], and so [_updateOffsets], once the focus manager
  /// applies it, and waiting also puts this after the route observer's own
  /// post frame pass so it settles last.
  void _realignScrollAfterReturn() {
    if (!mounted || !_scrollController.hasClients) return;
    if (!_mayRestoreHomeFocus()) return;
    if (_verticalNavInFlight) return;
    if (_mediaBarFocusNode.hasFocus) return;
    // A recent wheel tick means the user has taken over. Deliberately not
    // _isActivelyScrolling, which the pop time scroll sets itself and which
    // would suppress the very correction being made here.
    if (_lastMouseWheelTime != null &&
        DateTime.now().difference(_lastMouseWheelTime!).inMilliseconds < 250) {
      return;
    }

    // By id first, since the return refresh can delete a row and leave any
    // remembered index naming the wrong one.
    final rows = widget.viewModel.homeRows;
    var rowIndex = _returnScrollRowId == null
        ? -1
        : rows.indexWhere((r) => r.id == _returnScrollRowId);
    final shift = rowIndex >= 0 ? _returnScrollRowShift : null;
    if (rowIndex < 0) rowIndex = _activeFocusedRowIndex ?? -1;
    if (rowIndex < 0) return;

    final target = shift != null && rowIndex < _rowTopOffsets.length
        ? (_rowTopOffsets[rowIndex] + shift).clamp(
            0.0,
            _scrollController.position.maxScrollExtent,
          )
        : _restingOffsetForRow(rowIndex);
    if (target == null) return;
    if ((target - _scrollController.offset).abs() <= 1.0) return;
    // Jumps rather than animates. These routes transition instantly, so an
    // animation would read as a stray slide, and animateTo would drive
    // _onScroll every tick and re-arm the idle snap.
    _scrollController.jumpTo(target);
  }

  /// Re-focuses the row+item the user was on before opening a details page.
  /// The lightweight return refresh leaves that row and item in place, so this
  /// lands on the exact item (by id, falling back to the remembered index).
  /// TV and leanback restore focus and scroll, desktop realigns scroll only.
  /// Retries while the row settles.
  void restoreReturnFocus({int attempt = 0}) {
    if (!mounted || PlatformDetection.useMobileUi) return;
    final isDesktop = !PlatformDetection.isTV && !PlatformDetection.useMobileUi;
    if (isDesktop) {
      // Desktop keeps its own focus across the pop, and forcing a request
      // here would paint a focus ring at a mouse user. Only the viewport
      // needs putting back.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _realignScrollAfterReturn();
      });
      return;
    }
    if (!_mayRestoreHomeFocus()) return;

    if (_returnFocusToMediaBar) {
      if (_isMediaBarIncluded()) {
        unawaited(_moveFocusFromRowsToMediaBar());
        return;
      }
      _returnFocusToMediaBar = false;
    }

    final rowId = _lastFocusedRowId;
    if (rowId == null) return;

    final rows = widget.viewModel.homeRows;
    final rowIndex = rows.indexWhere((r) => r.id == rowId);
    final ready =
        rowIndex >= 0 &&
        _rowHasFocusableItems(rows[rowIndex]) &&
        _rowStateOf(rowIndex) != null;

    if (ready) {
      final itemId = widget.selectedItemNotifier.value?.id;
      final itemIndex = itemId == null
          ? -1
          : rows[rowIndex].items.indexWhere((i) => i.id == itemId);
      _requestRowFocusFromMemory(
        rowIndex,
        preferredIndex: itemIndex >= 0 ? itemIndex : null,
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _realignScrollAfterReturn();
      });
      return;
    }

    if (attempt < 12) {
      Future<void>.delayed(const Duration(milliseconds: 50), () {
        restoreReturnFocus(attempt: attempt + 1);
      });
    } else {
      // The remembered row is gone, likely removed by the return refresh.
      // Land somewhere focusable instead of leaving focus stranded.
      _focusFirstAvailableHomeTarget();
    }
  }

  /// Runs before the pushed route's focus change lands, so the outgoing focus
  /// still reads true here.
  void noteLeavingHome() {
    _returnFocusToMediaBar = _mediaBarFocusNode.hasFocus;
    _returnScrollRowId = null;
    _returnScrollRowShift = null;
    // The media bar return path scrolls itself back to the top.
    if (_returnFocusToMediaBar) return;
    final rowIndex = _activeFocusedRowIndex;
    final rows = widget.viewModel.homeRows;
    if (rowIndex == null || rowIndex < 0 || rowIndex >= rows.length) return;
    _returnScrollRowId = rows[rowIndex].id;
    // A scroll still running hasn't reached the row's resting place, so the
    // return falls back to that instead.
    if (_scrollController.hasClients &&
        !_scrollController.position.isScrollingNotifier.value &&
        rowIndex < _rowTopOffsets.length) {
      _returnScrollRowShift =
          _scrollController.offset - _rowTopOffsets[rowIndex];
    }
  }

  /// Points the navbar to content focus bridge back at this live instance,
  /// since an out of order route teardown can leave it targeting a torn-down
  /// home.
  void reassertNavigationCallbacks() {
    NavigationLayout.focusContentFromNavbarNotifier.value =
        _focusContentFromNavbar;
  }

  /// Called after the post-return row refresh lands. The refresh can delete a
  /// row above the anchored one, moving every offset below it while the
  /// scroll position stays put, so re-seat the viewport first. That happens
  /// even when focus is intact, since it is the offset that drifted. If the
  /// refresh removed the row that held focus, focus is now dead and no key
  /// handler will ever run, so re-assert it on TV. Bails whenever anything
  /// real still has focus so it never steals.
  void ensureFocusAfterReturnRefresh() {
    if (!mounted || PlatformDetection.useMobileUi) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_mayRestoreHomeFocus()) return;
      if (TopToolbar.isFocusedNotifier.value ||
          LeftSidebar.isFocusedNotifier.value) {
        return;
      }
      _realignScrollAfterReturn();
      // Last chance to use the anchor, so retire it either way.
      _returnScrollRowId = null;
      if (!PlatformDetection.isTV) return;
      if (_homeContentHasRealFocus()) return;
      if (!_focusIsGenuinelyLost()) return;
      if (_returnFocusToMediaBar || _lastFocusedRowId != null) {
        restoreReturnFocus();
      } else {
        _focusFirstAvailableHomeTarget();
      }
    });
  }

  /// Focuses the first available home target: the first focusable row, else
  /// the media bar, else the navbar. [allowNavbarFallback] is false when
  /// called from [_requestFocusToNavbar]'s own fallback, which would
  /// otherwise recurse forever when neither navbar nor content is focusable.
  void _focusFirstAvailableHomeTarget({bool allowNavbarFallback = true}) {
    if (!_mayRestoreHomeFocus()) return;
    final rows = widget.viewModel.homeRows;
    if (rows.any(_rowHasFocusableItems)) {
      unawaited(_focusAdjacentRowItem(rows, -1, 1));
      return;
    }
    if (_isMediaBarIncluded()) {
      _requestMediaBarFocus(force: true);
      return;
    }
    if (allowNavbarFallback) {
      _requestFocusToNavbar();
    }
  }

  bool _requestRowFocusFromMemory(int rowIndex, {int? preferredIndex}) {
    if (!_mayRestoreHomeFocus()) return false;
    final state = _rowStateOf(rowIndex);
    if (state == null) return false;
    if (preferredIndex != null) {
      state.requestFocusAt(preferredIndex);
    } else {
      state.requestFocusFromMemory();
    }
    return true;
  }

  bool _rowHasFocusableItems(HomeRow row) {
    if (row.isLoading) {
      return false;
    }

    return switch (row.rowType) {
      HomeRowType.liveTv => true,
      _ => row.items.isNotEmpty,
    };
  }

  void _ensureInitialHomeFocus(List<HomeRow> rows, {int attempt = 0}) {
    if (!mounted) {
      return;
    }
    if (PlatformDetection.useMobileUi) {
      _initialFocusResolved = true;
      return;
    }
    final isDesktop = !PlatformDetection.isTV && !PlatformDetection.useMobileUi;
    if (isDesktop) {
      _initialFocusResolved = true;
      return;
    }
    if (_shouldRepairInitialFocusAfterMediaBarSync()) {
      _initialFocusResolved = false;
    }
    if (_initialFocusResolved) {
      return;
    }
    if (!_mayRestoreHomeFocus()) return;

    final mediaBarEnabled = _isMediaBarEnabledByMode();
    final mediaBarState = widget.mediaBarViewModel.state;
    final firstRowIndex = rows.indexWhere(_rowHasFocusableItems);
    final bannerReady =
        mediaBarEnabled &&
        mediaBarState is MediaBarReady &&
        mediaBarState.items.isNotEmpty;

    if (firstRowIndex > 0 &&
        rows
            .take(firstRowIndex)
            .any(
              // The banner has no reason to wait for what is on television.
              (r) =>
                  r.isLoading &&
                  !(bannerReady && r.id == HomeViewModel.tvNowRowId),
            )) {
      return;
    }

    bool focusMediaBar = false;
    int? focusRowIndex;

    if (mediaBarEnabled) {
      if (mediaBarState is MediaBarReady) {
        if (mediaBarState.items.isNotEmpty) {
          focusMediaBar = true;
        } else if (firstRowIndex != -1) {
          focusRowIndex = firstRowIndex;
        }
      } else if (mediaBarState is MediaBarDisabled ||
          mediaBarState is MediaBarError) {
        if (firstRowIndex != -1) {
          focusRowIndex = firstRowIndex;
        }
      } else {
        return;
      }
    } else if (firstRowIndex != -1) {
      focusRowIndex = firstRowIndex;
    }

    if (!focusMediaBar && focusRowIndex == null) {
      return;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _initialFocusResolved) {
        return;
      }
      if (!_mayRestoreHomeFocus()) return;

      if (focusMediaBar) {
        if (_scrollController.hasClients && _scrollController.offset > 0) {
          _scrollController.jumpTo(0);
        }
        _requestMediaBarFocus();
        return;
      }

      final rowIndex = focusRowIndex!;
      if (_isMediaBarIncluded() &&
          _scrollController.hasClients &&
          rowIndex >= 0 &&
          rowIndex < _rowTopOffsets.length) {
        final offsetAdjustment = _desktopRowFocusTargetTop();
        final targetOffset = (_rowTopOffsets[rowIndex] - offsetAdjustment)
            .clamp(0.0, _scrollController.position.maxScrollExtent);
        if ((_scrollController.offset - targetOffset).abs() > 10) {
          _scrollController.jumpTo(targetOffset);
        }
      }
      final didRequestFocus = _requestRowFocusFromMemory(rowIndex);
      if (!didRequestFocus) {
        if (attempt < 8) {
          Future<void>.delayed(const Duration(milliseconds: 50), () {
            if (!mounted || _initialFocusResolved || !_mayRestoreHomeFocus()) {
              return;
            }
            _ensureInitialHomeFocus(rows, attempt: attempt + 1);
          });
        }
        return;
      }
      _initialFocusResolved = true;
    });
  }

  String _hubKeyForRow(HomeRow row) => 'home_${row.id}';

  Future<void> _focusAdjacentRowItem(
    List<HomeRow> rows,
    int fromRowIndex,
    int direction,
  ) async {
    // The user is moving rows, so the delayed realign on return must not
    // drag them back to the row they arrived on.
    _returnScrollRowId = null;
    var target = fromRowIndex + direction;
    while (target >= 0 &&
        target < rows.length &&
        !_rowHasFocusableItems(rows[target])) {
      target += direction;
    }
    if (target < 0 || target >= rows.length) {
      if (direction < 0) {
        if (_isMediaBarIncluded()) {
          await _moveFocusFromRowsToMediaBar();
        } else {
          // Focus leaves the rows, so a scroll the last step still has queued
          // shouldn't pull the list back down.
          _verticalNavGeneration++;
          _verticalNavInFlight = false;
          _navigateFromMediaBarToNavbar();
        }
      }
      return;
    }
    // A row the list hasn't built yet can't take focus. Returning before a new
    // step starts leaves the last step's scroll running, and that scroll
    // builds the row for the next press.
    final targetState = _rowStateOf(target);
    if (targetState == null) return;

    final generation = ++_verticalNavGeneration;
    _verticalNavInFlight = true;
    try {
      targetState.requestFocusAt(0);

      final navComplete = Completer<void>();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || generation != _verticalNavGeneration) {
          if (!navComplete.isCompleted) navComplete.complete();
          return;
        }
        final rowCtx = _rowContextOf(target);
        if (rowCtx == null) {
          if (!navComplete.isCompleted) navComplete.complete();
          return;
        }

        final fullScreenRows =
            !PlatformDetection.useMobileUi &&
            widget.prefs.get(UserPreferences.fullScreenRows);
        if (fullScreenRows && _scrollController.hasClients) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || !_scrollController.hasClients) {
              if (!navComplete.isCompleted) navComplete.complete();
              return;
            }
            final innerCtx = _rowContextOf(target);
            if (innerCtx == null) {
              if (!navComplete.isCompleted) navComplete.complete();
              return;
            }
            final renderObj = innerCtx.findRenderObject();
            if (renderObj is! RenderBox || !renderObj.hasSize) {
              if (!navComplete.isCompleted) navComplete.complete();
              return;
            }
            _scrollTvRowIntoOverlayBand(target).whenComplete(() {
              if (!navComplete.isCompleted) navComplete.complete();
            });
          });
          return;
        }

        if (_scrollController.hasClients) {
          final rowObj = _rowContainerKey(
            target,
          ).currentContext?.findRenderObject();
          final viewportObj = context.findRenderObject();
          if (rowObj is RenderBox &&
              rowObj.attached &&
              viewportObj is RenderBox &&
              viewportObj.attached) {
            final rowTopInViewport = rowObj
                .localToGlobal(Offset.zero, ancestor: viewportObj)
                .dy;
            final targetOffset =
                (_scrollController.offset +
                        rowTopInViewport -
                        _desktopRowFocusTargetTop())
                    .clamp(0.0, _scrollController.position.maxScrollExtent);
            _scrollController
                .animateTo(
                  targetOffset,
                  duration: _focusHandoffDuration,
                  curve: _focusHandoffCurve,
                )
                .whenComplete(() {
                  if (!navComplete.isCompleted) navComplete.complete();
                });
            return;
          }
        }

        Scrollable.ensureVisible(
          rowCtx,
          alignment: 0.12,
          duration: _focusHandoffDuration,
          curve: _focusHandoffCurve,
        ).whenComplete(() {
          if (!navComplete.isCompleted) navComplete.complete();
        });
      });
      await navComplete.future.timeout(
        const Duration(milliseconds: 450),
        onTimeout: () {},
      );
    } finally {
      if (generation == _verticalNavGeneration) _verticalNavInFlight = false;
    }
  }

  bool _onRowVerticalNavigation({
    required int rowIndex,
    required List<HomeRow> rows,
    required bool isUp,
  }) {
    _markUserGesture();
    if (isUp && _isTop10WithSwitch(rows.elementAtOrNull(rowIndex))) {
      final node = _top10SwitchFocus[widget.viewModel.top10ShowsSeries ? 1 : 0];
      if (node.context != null) {
        node.requestFocus();
        return true;
      }
    }
    if (isUp) {
      if (rowIndex == 0) {
        if (_isMediaBarIncluded()) {
          unawaited(_moveFocusFromRowsToMediaBar());
        } else {
          _navigateFromMediaBarToNavbar();
        }
      } else {
        unawaited(_focusAdjacentRowItem(rows, rowIndex, -1));
      }
    } else {
      final lastFocusable = rows.lastIndexWhere(_rowHasFocusableItems);
      if (_showVjodExploreBand && rowIndex >= lastFocusable) {
        unawaited(_focusVjodExploreBand());
      } else {
        unawaited(_focusAdjacentRowItem(rows, rowIndex, 1));
      }
    }
    return true;
  }

  void _onRowLeftEdge() {
    final navbarIsLeft =
        widget.prefs.get(UserPreferences.navbarPosition) == NavbarPosition.left;
    if (!navbarIsLeft) return;
    final focusNavbar = NavigationLayout.focusNavbarNotifier.value;
    if (focusNavbar != null) focusNavbar();
  }

  void _onRowFocusTracked(int rowIndex, bool focused) {
    if (!mounted) return;
    if (focused) {
      _hasEverFocusedHomeContent = true;
      if (_activeFocusedRowIndex != rowIndex && _activePreviewKey != null) {
        _finishSharedPreview();
      }
      _activeFocusedRowIndex = rowIndex;
      final rows = widget.viewModel.homeRows;
      if (rowIndex >= 0 && rowIndex < rows.length) {
        _lastFocusedRowId = rows[rowIndex].id;
      }
      _scheduleRowPrefetch();

      if (!PlatformDetection.useMobileUi &&
          _mediaBarVisible &&
          !_verticalNavInFlight &&
          !_isBannerMode() &&
          !_isAyaMode() &&
          !_isBookshelfMode()) {
        setState(() => _mediaBarVisible = false);
      }
    } else if (_activeFocusedRowIndex == rowIndex) {
      if (_isSidebarFocus) {
        return;
      }
      if (OverlaySheetController.hasOpenSheet || SettingsPanel.isOpenNotifier.value) {
        return;
      }
      if (_activePreviewKey != null) {
        _finishSharedPreview();
      }
      _activeFocusedRowIndex = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _onGlobalFocusChanged();
      });
    }
  }

  KeyEventResult _handleRowsKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    // VJOD 5.50 : Start sur la manette reprend la dernière partie de jeu.
    if (event.logicalKey == LogicalKeyboardKey.gameButtonStart &&
        !GetIt.instance<UserPreferences>().get(UserPreferences.kidsModeEnabled)) {
      final recent = readRecentGames();
      if (recent.isNotEmpty) {
        context.push(recent.first.route);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (!event.logicalKey.isUpKey) return KeyEventResult.ignored;

    final current = FocusManager.instance.primaryFocus;
    if (current == null) return KeyEventResult.ignored;

    if (_isMediaBarIncluded()) {
      if (current == _mediaBarFocusNode) return KeyEventResult.ignored;
      unawaited(_moveFocusFromRowsToMediaBar());
      return KeyEventResult.handled;
    }

    if (_activeFocusedRowIndex == 0) {
      _navigateFromMediaBarToNavbar();
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  /// The rows are at the start when nothing has scrolled past and focus hasn't
  /// dropped below the top row. Both have to hold, or Back on TV would leave
  /// the screen while the user is still looking at row three.
  void _updateIsScrolledToTop() {
    if (!mounted) return;
    final scrolledPast =
        _scrollController.hasClients &&
        _scrollController.offset > _kHomeStartThreshold;
    final activeRow = _activeFocusedRowNotifier.value;
    final belowTopRow = _isMediaBarIncluded()
        ? !_mediaBarFocusNode.hasFocus && activeRow != null
        : activeRow != null && activeRow > 0;
    final atStart = !scrolledPast && !belowTopRow;
    if (atStart != _isScrolledToTop) {
      widget.onScrolledToTopChanged?.call(atStart);
    }
  }

  void returnToTop() {
    _returnScrollRowId = null;
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    }
    // Only carry focus back up if it was down in the rows to begin with. A
    // pointer user who clicked the button has none to carry.
    final hadRowFocus =
        _activeFocusedRowIndex != null || _mediaBarFocusNode.hasFocus;
    _activeFocusedRowIndex = null;
    if (hadRowFocus) {
      if (_isMediaBarIncluded() && _mediaBarFocusNode.context != null) {
        _mediaBarFocusNode.requestFocus();
      } else {
        for (var i = 0; i < widget.viewModel.homeRows.length; i++) {
          if (!_rowHasFocusableItems(widget.viewModel.homeRows[i])) continue;
          _rowStateOf(i)?.requestFocusFromMemory();
          break;
        }
      }
    }
    _updateIsScrolledToTop();
  }

  void _onScroll() {
    _lastScrollTime = DateTime.now();
    final offset = _scrollController.offset;
    final previousOffset = _scrollOffset;
    final scrollingUp = offset < previousOffset;
    _updateIsScrolledToTop();

    final isDesktop = !PlatformDetection.isTV && !PlatformDetection.useMobileUi;
    final fullScreenRows =
        !PlatformDetection.useMobileUi &&
        widget.prefs.get(UserPreferences.fullScreenRows);

    final shouldUpdateActiveRow = isDesktop &&
        _rowTopOffsets.isNotEmpty &&
        _scrollController.hasClients &&
        (_activeFocusedRowIndex == null ||
            (offset - _lastActiveRowOffsetUpdate).abs() >=
                _activeRowRecalcDistance ||
            offset <= 0);
    if (shouldUpdateActiveRow) {
      _lastActiveRowOffsetUpdate = offset;
      double minDiff = double.infinity;
      int? closestRowIndex;

      if (_isMediaBarIncluded()) {
        final mediaBarDiff = offset.abs();
        if (mediaBarDiff < minDiff) {
          minDiff = mediaBarDiff;
          closestRowIndex = null;
        }
      }

      final targets = _rowTargetOffsetsForScroll(fullScreenRows: fullScreenRows);
      for (var i = 0; i < targets.length; i++) {
        final diff = (targets[i] - offset).abs();
        if (diff < minDiff) {
          minDiff = diff;
          closestRowIndex = i;
        }
      }

      if (closestRowIndex != _activeFocusedRowIndex) {
        _activeFocusedRowIndex = closestRowIndex;
        _onGlobalFocusChanged();
      }
    }

    final isMouseScroll =
        _lastMouseWheelTime != null &&
        DateTime.now().difference(_lastMouseWheelTime!).inMilliseconds < 100;

    if (isMouseScroll && isDesktop) {
      final primary = FocusManager.instance.primaryFocus;
      if (primary != null && primary != globalShortcutFocusNode) {
        globalShortcutFocusNode?.requestFocus();
      }
    }

    final shouldMarkScrolling = !_isActivelyScrolling;
    if (shouldMarkScrolling) {
      _isActivelyScrolling = true;
    }

    _scrollIdleTimer?.cancel();
    _scrollIdleTimer = Timer(
      Duration(milliseconds: isMouseScroll ? 1000 : 250),
      () {
        if (!mounted) return;
        _isActivelyScrolling = false;
        _snapToNearestRow();
      },
    );
    // Before the preview below: one jump back to the top both ends it and
    // hands the screen back to the banner.
    final collapses =
        _infoRevealed &&
        _isMediaBarIncluded() &&
        _showHomeRowInfoOverlay() &&
        scrollingUp &&
        offset < _pinnedInfoCollapseOffset();
    if (collapses) {
      _infoRevealed = false;
      _scrollOffset = offset;
    }

    if (_activePreviewKey != null) {
      final scrollDelta = (offset - _previewStartScrollOffset).abs();
      if (scrollDelta > _previewScrollThreshold) {
        _finishSharedPreview();
        return;
      }
    }
    if (collapses) return;

    _scrollOffset = offset;
  }

  /// The list went back to its top on its own, see [HomeListMoved]: the
  /// screen is the banner's again, as after a scroll all the way up.
  void _onBackAtTopUnscrolled() {
    // The remote's row keeps its place, whatever moves around it.
    if (!mounted || PlatformDetection.isTV) return;
    _scrollOffset = 0;
    _lastActiveRowOffsetUpdate = 0;
    if (_isMediaBarIncluded()) {
      _activeFocusedRowIndex = null;
      _infoRevealed = false;
      _onGlobalFocusChanged();
    }
    _updateIsScrolledToTop();
  }

  void _snapToNearestRow() {
    if (!mounted || !_scrollController.hasClients) return;
    final prefs = widget.prefs;
    final fullScreenRows =
        !PlatformDetection.useMobileUi &&
        prefs.get(UserPreferences.fullScreenRows);
    if (!fullScreenRows) return;

    if (_mediaBarFocusNode.hasFocus) return;

    final homeContentHadFocus = _homeContentHasRealFocus();

    if (_activeFocusedRowIndex == null) {
      if (_scrollController.hasClients && _scrollController.offset > 0.0) {
        _scrollController.animateTo(
          0.0,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
        );
      }
      if (homeContentHadFocus && !_mediaBarFocusNode.hasFocus) {
        _mediaBarFocusNode.requestFocus();
      }
      return;
    }

    final currentOffset = _scrollController.offset;
    double minDiff = double.infinity;
    double bestOffset = currentOffset;
    int bestTargetIndex = 0;

    final List<double> targets = [];
    if (_isMediaBarIncluded()) {
      targets.add(0.0);
    }
    for (var i = 0; i < _rowTopOffsets.length; i++) {
      final targetTop = _tvTargetTopForRow(i);
      targets.add(
        (_rowTopOffsets[i] - targetTop).clamp(
          0.0,
          _scrollController.position.maxScrollExtent,
        ),
      );
    }

    for (var i = 0; i < targets.length; i++) {
      final target = targets[i];
      final diff = (target - currentOffset).abs();
      if (diff < minDiff) {
        minDiff = diff;
        bestOffset = target;
        bestTargetIndex = i;
      }
    }

    if ((bestOffset - currentOffset).abs() > 1.0) {
      _scrollController.animateTo(
        bestOffset,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    }

    if (homeContentHadFocus) {
      final int? bestRowIndex;
      if (_isMediaBarIncluded()) {
        if (bestTargetIndex == 0) {
          bestRowIndex = null;
        } else {
          bestRowIndex = bestTargetIndex - 1;
        }
      } else {
        bestRowIndex = bestTargetIndex;
      }

      if (bestRowIndex == null) {
        if (!_mediaBarFocusNode.hasFocus) {
          _mediaBarFocusNode.requestFocus();
        }
      } else {
        _rowStateOf(bestRowIndex)?.requestFocusFromMemory();
      }
    }
  }

  bool _homeContentHasRealFocus() {
    final homeRowsHaveFocus = _rowKeys.values.any((key) {
      final state = key.currentState;
      return state is LockedFocusRowState && state.hasFocusedItem;
    });
    return homeRowsHaveFocus || _mediaBarFocusNode.hasFocus;
  }

  // True when nothing is focused, focus collapsed to a bare scope after a
  // node was disposed, or the focused node is detached.
  bool _focusIsGenuinelyLost() {
    final primary = FocusManager.instance.primaryFocus;
    return primary == null ||
        primary is FocusScopeNode ||
        primary.context == null;
  }

  bool _handleGlobalHardwareKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    if (!_isHomeRouteActive()) return false;
    if (!_windowHasFocus) return false;
    if (SettingsPanel.isOpenNotifier.value || OverlaySheetController.hasOpenSheet) return false;
    if (LeftSidebar.isFocusedNotifier.value) return false;
    // Let the focused top navbar handle its own d-pad keys.
    if (TopToolbar.isFocusedNotifier.value) return false;

    if (_homeContentHasRealFocus()) return false;
    if (event.logicalKey.isBackKey) return false;

    // Never steal keys from a live node elsewhere.
    if (!_focusIsGenuinelyLost()) return false;

    final activeRow = _activeFocusedRowIndex;
    if (activeRow != null) {
      final rowState = _rowStateOf(activeRow);
      if (rowState != null) {
        rowState.requestFocusFromMemory();
        return true;
      }
    }
    if (_isMediaBarIncluded() && _mediaBarFocusNode.context != null) {
      _mediaBarFocusNode.requestFocus();
      return true;
    }
    final rows = widget.viewModel.homeRows;
    for (var i = 0; i < rows.length; i++) {
      if (!_rowHasFocusableItems(rows[i])) continue;
      final rowState = _rowStateOf(i);
      if (rowState != null) {
        rowState.requestFocusFromMemory();
        return true;
      }
    }
    _requestFocusToNavbar();
    return true;
  }

  double _libraryRowExtent(double rowHeight, {double metadataScale = 1.0}) =>
      rowHeight + (34 * metadataScale);

  /// The interface scale setting. An opened foldable draws its rows a step
  /// larger, so its wider screen shows bigger posters rather than more of
  /// them.
  double _desktopUiScaleFactor() {
    final scale = widget.prefs.get(UserPreferences.desktopUiScale).scaleFactor;
    return ScreenForm.of(context) == ScreenForm.unfolded
        ? scale * _unfoldedRowScale
        : scale;
  }

  static const _unfoldedRowScale = 1.2;

  /// TV cards are drawn smaller than desktop ones, except under VJOD, whose
  /// mock-up has posters big enough to read from the sofa.
  double get _tvCardScale =>
      UserPreferences.normalizeMediaBarMode(
            widget.prefs.get(UserPreferences.mediaBarMode),
          ) ==
          UserPreferences.mediaBarModeVjod
      ? 1.2
      : 0.8;

  double _rowPlatformScale(HomeRow row, double desktopScale) {
    final base = PlatformDetection.isTV
        ? _tvCardScale * desktopScale
        : desktopScale;
    if (_isHomeRowsStyleV2() && _isWideArtworkRow(row)) {
      return base * _wideArtworkModernScale;
    }
    return base;
  }

  double _squarePosterSide(PosterSize posterSize) {
    final scaleFactor = _desktopUiScaleFactor();
    final platformScale = PlatformDetection.isTV
        ? _tvCardScale * scaleFactor
        : scaleFactor;
    return posterSize.portraitHeight.toDouble() * platformScale;
  }

  /// Touch never leaves a card grown, so phones keep the tighter layout.
  double _rowItemSpacing(double itemExtent, bool cardExpansion) =>
      cardExpansion && !PlatformDetection.useMobileUi
      ? MediaCard.focusGap(itemExtent)
      : 12.0;

  double _rowContentHeight(
    HomeRow row,
    PosterSize posterSize,
    UserPreferences prefs,
  ) {
    final desktopScale = _desktopUiScaleFactor();
    final metadataScale = desktopScale;
    if (row.isLoading) {
      return _libraryRowExtent(
        220 * metadataScale,
        metadataScale: metadataScale,
      );
    } else if (_isWideRow(row)) {
      return _libraryRowExtent(_wideRowHeight, metadataScale: metadataScale);
    } else if (row.rowType == HomeRowType.liveTv ||
        row.rowType == HomeRowType.libraryTilesSmall) {
      final squarePosterSide = _squarePosterSide(posterSize);
      final rowHeight = squarePosterSide + (56 * metadataScale);
      return _libraryRowExtent(rowHeight, metadataScale: metadataScale);
    } else {
      final isSeerrRowOverride = _isSeerrFilterRow(row);
      final isRowsV2 = _isRowModern(row, prefs);
      final rowImageType = isSeerrRowOverride
          ? ImageType.thumb
          : (isRowsV2 ? ImageType.poster : _homeRowImageTypeForRow(row, prefs));
      final platformScale = _rowPlatformScale(row, desktopScale);
      var maxCardHeight = 0.0;
      var maxImageHeight = 0.0;
      if (isRowsV2) {
        final imageHeight =
            modernImageHeight(posterSize, platformScale);
        maxImageHeight = imageHeight;
        final budget = _v2MetadataBudgetFor(row, prefs);
        maxCardHeight =
            imageHeight +
            (budget * metadataScale) +
            MediaCard.plankRoom(_plankScaleFor(row, prefs));
      } else {
        for (final item in row.items) {
          final aspectRatio = _aspectRatioForRowItem(item, row, rowImageType);
          final imageHeight =
              (aspectRatio > 1
                  ? posterSize.landscapeHeight.toDouble()
                  : posterSize.portraitHeight.toDouble()) *
              platformScale;
          if (imageHeight > maxImageHeight) maxImageHeight = imageHeight;
          final cardHeight = imageHeight + (_classicCardMetadataHeight * metadataScale);
          if (cardHeight > maxCardHeight) {
            maxCardHeight = cardHeight;
          }
        }
        if (maxCardHeight == 0.0) {
          maxImageHeight = posterSize.portraitHeight.toDouble() * platformScale;
          maxCardHeight = maxImageHeight + (_classicCardMetadataHeight * metadataScale);
        }
        maxCardHeight += _classicRowPadding(row, prefs) +
            MediaCard.plankRoom(_plankScaleFor(row, prefs));
      }
      final headroom = _focusHeadroom(
        maxImageHeight,
        prefs.get(UserPreferences.cardFocusExpansion),
      );
      return _libraryRowExtent(
        maxCardHeight + headroom,
        metadataScale: metadataScale,
      );
    }
  }

  double _estimatedRowExtent(
    int rowIndex,
    HomeRow row,
    PosterSize posterSize,
    UserPreferences prefs,
  ) {
    var extent = _staticRowHeight(rowIndex);

    final fullScreenRows =
        !PlatformDetection.useMobileUi &&
        prefs.get(UserPreferences.fullScreenRows);
    if (fullScreenRows) {
      final desktopScale = _desktopUiScaleFactor();
      final viewportHeight = MediaQuery.sizeOf(context).height;
      final safeTop = MediaQuery.paddingOf(context).top;
      final isRowsV2 = _isRowModern(row, prefs);

      final navbarIsTop =
          prefs.get(UserPreferences.navbarPosition) == NavbarPosition.top;
      final navbarHeight = PlatformDetection.isTV
          ? 95.0
          : (navbarIsTop ? (PlatformDetection.useMobileUi ? 60.0 : 80.0) : 0.0);

      double topOffset;
      if (isRowsV2) {
        topOffset = (safeTop + navbarHeight + 8.0).clamp(56.0, double.infinity);
      } else {
        final showInfoOverlay = prefs.get(UserPreferences.homeRowInfoOverlay);
        if (showInfoOverlay) {
          final infoTopBasePadding = (navbarHeight == 0) ? 14.0 : 8.0;
          final infoTopPadding = safeTop + navbarHeight + infoTopBasePadding;
          final infoAreaHeight = InfoArea.fixedHeight(
            isMobile: false,
            desktopScale: desktopScale,
          );
          topOffset = infoTopPadding + infoAreaHeight + 8.0;
        } else {
          topOffset = safeTop + 56.0;
        }
      }

      final targetExtent = viewportHeight - topOffset;
      if (extent < targetExtent) {
        extent = targetExtent;
      }
    }

    return extent;
  }

  List<double> _computeRowExtents(
    List<HomeRow> rows,
    PosterSize posterSize,
    UserPreferences prefs,
  ) {
    final desktopScale = _desktopUiScaleFactor();
    final fullScreenRows =
        !PlatformDetection.useMobileUi &&
        prefs.get(UserPreferences.fullScreenRows);
    final homeRowsStyle = prefs.get(UserPreferences.homeRowsStyle);
    final showInfoOverlay = prefs.get(UserPreferences.homeRowInfoOverlay);
    final navbarPosition = prefs.get(UserPreferences.navbarPosition);
    final viewportHeight = MediaQuery.sizeOf(context).height;

    // The header follows the window's width and the text size.
    final headerHeight = _vjodTheme ? _vjodRowHeaderHeight(null) : 0.0;

    if (_cachedRowExtents != null &&
        _cachedExtentHeaderHeight == headerHeight &&
        listEquals(_cachedExtentRows, rows) &&
        _cachedExtentPosterSize == posterSize &&
        _cachedExtentDesktopScale == desktopScale &&
        _cachedExtentFullScreenRows == fullScreenRows &&
        _cachedExtentHomeRowsStyle == homeRowsStyle &&
        _cachedExtentShowInfoOverlay == showInfoOverlay &&
        _cachedExtentNavbarPosition == navbarPosition &&
        _cachedExtentViewportHeight == viewportHeight &&
        _cachedExtentPrefsVersion == _layoutPrefsVersion) {
      return _cachedRowExtents!;
    }

    _invalidateStaticRowHeightCache();
    // Kept as long as the extents worked out from them: an unchanged list
    // reuses both.
    _rowNeedsCache.clear();

    final extents = <double>[];
    for (var i = 0; i < rows.length; i++) {
      extents.add(_estimatedRowExtent(i, rows[i], posterSize, prefs));
    }
    _rowImageUrlCache.clear();
    _cachedExtentHeaderHeight = headerHeight;
    _cachedExtentRows = rows;
    _cachedExtentPosterSize = posterSize;
    _cachedExtentDesktopScale = desktopScale;
    _cachedExtentFullScreenRows = fullScreenRows;
    _cachedExtentHomeRowsStyle = homeRowsStyle;
    _cachedExtentShowInfoOverlay = showInfoOverlay;
    _cachedExtentNavbarPosition = navbarPosition;
    _cachedExtentViewportHeight = viewportHeight;
    _cachedExtentPrefsVersion = _layoutPrefsVersion;
    _cachedRowExtents = extents;
    return extents;
  }

  String? _cachedRowImageUrl(
    AggregatedItem item,
    ImageApi imageApi,
    double height,
    ImageType imageType,
    bool useSeriesThumbs,
    double requestScale, {
    bool isMyMediaRow = false,
  }) {
    // MediaType belongs in the key: a Seerr genre card takes the TMDB genre id
    // as its item id, and a genre in both the movie row and the series row has
    // the same id in each, so the second row would reuse the first row's image.
    final key =
        '${item.serverId}|${item.id}|${item.rawData['MediaType']}'
        '|${imageType.index}|${height.round()}'
        '|$useSeriesThumbs|${requestScale.toStringAsFixed(2)}|$isMyMediaRow';
    final cached = _rowImageUrlCache[key];
    if (cached != null || _rowImageUrlCache.containsKey(key)) {
      return cached;
    }
    if (_rowImageUrlCache.length > 600) {
      _rowImageUrlCache.clear();
    }
    final url = _resolveRowImageUrl(
      item,
      imageApi,
      height,
      imageType,
      useSeriesThumbs,
      requestScale,
      isMyMediaRow: isMyMediaRow,
    );
    _rowImageUrlCache[key] = url;
    return url;
  }

  /// Library tiles carry a name and nothing else, so they need far less room
  /// under the artwork than a media card.
  static const _libraryTilesMetadataBudget = 38.0;

  bool _isLibraryRow(HomeRow row) =>
      row.rowType == HomeRowType.libraryTilesSmall ||
      row.rowType == HomeRowType.libraryTiles;

  bool _fullScreenRowsEnabled(UserPreferences prefs) =>
      !PlatformDetection.useMobileUi &&
      prefs.get(UserPreferences.fullScreenRows);

  /// Chez VJOD, l'affiche choisie reste debout, avec sa lumière, au-dessus de
  /// ses notes et de son résumé. Dans les autres thèmes, elle s'ouvre en large ;
  /// au doigt aussi, où ce texte n'a que la largeur de la carte.
  /// Une bibliothèque n'a son image qu'en large, et un extrait se joue en large.
  static bool _keepsUpright(HomeRow row, UserPreferences prefs) =>
      _vjodTheme &&
      !PlatformDetection.useMobileUi &&
      row.rowType != HomeRowType.libraryTiles &&
      !prefs.get(UserPreferences.episodePreviewEnabled);

  double _v2MetadataBudgetFor(HomeRow row, UserPreferences prefs) =>
      row.rowType == HomeRowType.libraryTiles
      ? _libraryTilesMetadataBudget
      : modernMetadataBudget(prefs);

  /// Extra room the classic rows setting asks for. Library rows are left out,
  /// since their grid sizes itself and padding there overlaps the next row.
  double _classicRowPadding(HomeRow row, UserPreferences prefs) {
    if (_fullScreenRowsEnabled(prefs) || _isLibraryRow(row)) return 0.0;
    return prefs.get(UserPreferences.classicHomeRowsPadding).toDouble();
  }

  /// L'échelle de la tablette sous [row] : une rangée de séries en affiches,
  /// et rien d'autre. Zéro ailleurs, où les genres se mêlent.
  double _plankScaleFor(HomeRow row, UserPreferences prefs) =>
      _vjodTheme &&
          !row.isAudio &&
          !_isWideRow(row) &&
          !_isSeerrFilterRow(row) &&
          !_isModernMyMediaStatic(row, prefs) &&
          (_isRowModern(row, prefs) ||
              _homeRowImageTypeForRow(row, prefs) == ImageType.poster) &&
          VjodTitleKind.allSeries(row.items)
      ? vjodPlankScale(_vjodRowScale)
      : 0.0;

  Widget _buildShiftedRow({
    required Widget child,
    required int rowIndex,
    required List<double> rowTopOffsets,
    required List<double> rowExtents,
    required bool showInfoOverlay,
    required double overlayBottom,
  }) {
    final fullScreenRows =
        !PlatformDetection.useMobileUi &&
        widget.prefs.get(UserPreferences.fullScreenRows);
    final isRowsV2 =
        widget.prefs.get(UserPreferences.homeRowsStyle) == HomeRowsStyle.v2;
    final overlayActive = showInfoOverlay && _infoRevealed;
    final fullScreenV2 = isRowsV2 && fullScreenRows;
    final rowExtent = rowExtents[rowIndex];

    var shift = HomeRowShift.none;
    if (overlayActive || fullScreenV2) {
      final focusedRowIndex =
          _focusedRowIndex(FocusManager.instance.primaryFocus) ?? 0;
      final rowViewportTop = rowTopOffsets[rowIndex] - _scrollOffset;
      final isFocusedRow = focusedRowIndex == rowIndex;
      shift = homeRowShiftFor(
        overlayActive: overlayActive,
        fullScreenV2: fullScreenV2,
        classicMode: !fullScreenRows && !isRowsV2,
        isFocusedRow: isFocusedRow,
        rowDistance: (rowIndex - focusedRowIndex).abs(),
        rowViewportTop: rowViewportTop,
        rowExtent: rowExtent,
        viewportHeight: _scrollController.position.viewportDimension,
        overlayBottom: overlayBottom,
        classicClipTop: classicHomeRowOverlayClipTop(
          isFocused: _rowStateOf(rowIndex)?.hasFocusedItem ?? false,
          rowViewportTop: rowViewportTop,
          rowExtent: rowExtent,
          overlayBottom: overlayBottom,
        ),
      );
    }

    // One tree for every case, so a row moving between cases keeps its
    // elements. Each wrapper is inert at its resting value: an Opacity at
    // exactly 1 or 0 makes no layer, a ClipRect with Clip.none doesn't clip,
    // and a FractionalTranslation is a paint offset rather than a layer.
    return IgnorePointer(
      ignoring: shift.ignorePointer,
      child: ClipRect(
        clipBehavior: shift.needsClip ? Clip.hardEdge : Clip.none,
        clipper: shift.clipTop > 0 ? _OverlayTopClipper(shift.clipTop) : null,
        child: FractionalTranslation(
          translation: Offset(
            0,
            rowExtent > 0 && shift.shift > 0 ? -shift.shift / rowExtent : 0,
          ),
          child: Opacity(
            opacity: shift.opacity,
            child: Offstage(
              offstage: shift.hidden,
              child: TickerMode(enabled: !shift.hidden, child: child),
            ),
          ),
        ),
      ),
    );
  }

  String _localizedRowTitle(HomeRow row, AppLocalizations l10n) {
    final title = _plainRowTitle(row, l10n);
    // On one line in this theme, so the words added don't move the row.
    if (!_vjodTheme || !widget.viewModel.isOutdated(row)) return title;
    return vjodText(
      context,
      fr: '$title · pas à jour',
      en: '$title · not up to date',
      ru: '$title · не обновлено',
      zh: '$title · 未更新',
    );
  }

  String _plainRowTitle(HomeRow row, AppLocalizations l10n) {
    if (_vjodTheme) {
      if (row.id == 'resume' || row.id == 'nextUp') return l10n.vjodContinue;
      if (_isTop10WithSwitch(row)) return l10n.vjodTop10Title;
    }
    final merge = widget.prefs.effectiveMergeContinueWatchingNextUp;
    return localizeHomeRowTitle(
      row: row,
      l10n: l10n,
      mergeContinueWatchingAndNextUp: merge,
    );
  }

  /// What a VJOD collection row is about, from its collection.
  String? _vjodRowSubtitle(HomeRow row, AppLocalizations l10n) {
    if (!row.id.startsWith('vjod_')) return null;
    final type = HomeSectionType.fromSerialized(row.id);
    final collection = vjodCollectionById(type.vjodCollectionId);
    if (collection == null) return null;
    if (collection.family == VjodFamily.ready) {
      return l10n.localeName.startsWith('fr') ? 'Prêt à lancer' : 'Ready to play';
    }
    final text = collection.subtitle(l10n.localeName.startsWith('fr'));
    return text.isEmpty ? null : text;
  }

  String? _rowSubtitle(HomeRow row, AppLocalizations l10n) {
    if (_vjodTheme) {
      // The mock-up says what a row is for, not where it comes from.
      return switch (row.id) {
        HomeViewModel.forYouRowId => l10n.vjodForYouSubtitle,
        HomeViewModel.replayRowId => 'Un appui : tes émissions · ou une chaîne pour explorer',
        'french_movies' => l10n.vjodFrenchSubtitle,
        HomeViewModel.vjodMoodRowId => l10n.localeName.startsWith('fr')
            ? 'Votre humeur colore les rangées jusqu\'à demain matin'
            : 'Your mood tints the rows until tomorrow morning',
        _ => _vjodRowSubtitle(row, l10n),
      };
    }
    if (row.id == 'merged_calendar' || row.id == 'radarr_calendar' || row.id == 'sonarr_calendar') {
      return 'Radarr and Sonarr Calendars';
    }
    if (row.id.startsWith('seerr_')) return l10n.seerrDiscoveryRows;
    if (row.id.startsWith('tmdb_')) return 'TMDB Lists';
    if (row.id.startsWith('imdb_')) return 'IMDb List';
    if (row.id == 'seasonal') return l10n.seasonalRowSubtitle;

    final config = widget.prefs.homeSectionsConfig.firstWhereOrNull((c) => c.stableId == row.id);
    if (config != null && config.pluginSource == HomeSectionPluginSource.seerr) {
      return l10n.seerrDiscoveryRows;
    }
    if (config != null && config.pluginSource == HomeSectionPluginSource.custom) {
      Map<String, dynamic> rowConfig = {};
      try {
        rowConfig = jsonDecode(config.pluginAdditionalData ?? '{}') as Map<String, dynamic>;
      } catch (_) {}
      final source = rowConfig['source'] as String? ?? 'imdb';
      final type = rowConfig['type'] as String? ?? 'user_list';
      final sourceLabel = switch (source) {
        'imdb' => 'IMDb',
        'tmdb' => 'TMDB',
        'letterboxd' => 'Letterboxd',
        'mdblist' => 'MDBList',
        _ => source.toUpperCase(),
      };
      final typeLabel = switch (type) {
        'user_list' => source == 'tmdb'
            ? 'List'
            : (source == 'mdblist' ? '' : 'List from URL'),
        'user_diary' => 'Diary',
        'watchlist' => 'Watchlist',
        'films' => 'Complete Films',
        'awards_events' => 'Awards/Events',
        'movie_collection' => 'Collection',
        _ => type,
      };
      return '$sourceLabel $typeLabel'.trim();
    }
    return null;
  }

  Widget _buildHomeInitialLoadingSkeleton({
    required BuildContext context,
    required UserPreferences prefs,
    required PosterSize posterSize,
  }) {
    final safeTop = MediaQuery.of(context).padding.top;
    final desktopScale = _desktopUiScaleFactor();
    final isRowsV2 = _isHomeRowsStyleV2();
    final navbarIsTop =
        prefs.get(UserPreferences.navbarPosition) == NavbarPosition.top;
    final tvTopNavbarInset =
        navbarIsTop && PlatformDetection.isTV && !PlatformDetection.useMobileUi
            ? 48.0
            : 0.0;
    final navbarLeftInset = navbarIsTop ? 16.0 + tvTopNavbarInset : 56.0;
    final platformScale = PlatformDetection.isTV
        ? 1.0
        : (PlatformDetection.useMobileUi ? 1.0 : desktopScale);
    final v2ImageHeight =
        modernImageHeight(posterSize, platformScale);
    final v2PortraitWidth = v2ImageHeight * (2 / 3);
    final cardWidth = isRowsV2
        ? v2PortraitWidth
        : (posterSize.portraitHeight.toDouble() * platformScale * (2 / 3));
    final imageHeight = isRowsV2
        ? v2ImageHeight
        : (posterSize.portraitHeight.toDouble() * platformScale);

    return SkeletonShimmer(
      child: ListView(
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.only(
          top: safeTop + (navbarIsTop ? 70.0 : 24.0),
          bottom: 48.0,
        ),
        children: [
          for (int i = 0; i < 4; i++) ...[
            Padding(
              padding: EdgeInsets.only(
                left: navbarLeftInset + (isRowsV2 ? _kHomeRowLabelInset : 0),
                bottom: 8.0,
                top: i == 0 ? 0 : 24.0,
              ),
              child: SkeletonBox(
                width: 140.0 + (i * 24),
                height: 18,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            SkeletonHomeRow(
              cardWidth: cardWidth,
              imageHeight: imageHeight,
              leadingPadding:
                  navbarLeftInset + (isRowsV2 ? _kHomeRowLabelInset : 0),
              itemSpacing: 14.0,
              isModern: isRowsV2,
              count: 8,
            ),
          ],
        ],
      ),
    );
  }

  // Phones pull Home down to refresh it, the same as tapping Home.
  Widget _pullToRefresh(Widget list) {
    if (!PlatformDetection.useMobileUi) return list;
    return RefreshIndicator(
      edgeOffset: MediaQuery.paddingOf(context).top,
      onRefresh: () => widget.viewModel.refresh(newMediaBar: true),
      child: list,
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = widget.viewModel.homeRows;
    // Guard against a stale focused-row index pointing past the end of the
    // (potentially shorter) new row list
    if (_activeFocusedRowIndex != null && _activeFocusedRowIndex! >= rows.length) {
      _activeFocusedRowIndex = null;
    }
    final prefs = widget.prefs;
    final posterSize = _homePosterSize();
    final watchedBehavior = prefs.get(UserPreferences.watchedIndicatorBehavior);
    final focusColor = Color(prefs.get(UserPreferences.focusColor).colorValue);
    final cardExpansion = prefs.get(UserPreferences.cardFocusExpansion);
    final useSeriesThumbs = prefs.get(UserPreferences.seriesThumbnailsEnabled);

    if (widget.viewModel.isLoading && rows.isEmpty) {
      return _buildHomeInitialLoadingSkeleton(
        context: context,
        prefs: prefs,
        posterSize: posterSize,
      );
    }

    _updateOffsets();
    final includeMediaBar = _isMediaBarIncluded();
    final bannerMode = _isBannerMode();
    final mediaBarHeight = _mediaBarHeight();
    final showInfoOverlay = _showHomeRowInfoOverlay();
    final safeTop = MediaQuery.of(context).padding.top;
    final desktopScale = _desktopUiScaleFactor();
    final fullScreenRows =
        !PlatformDetection.useMobileUi &&
        prefs.get(UserPreferences.fullScreenRows);
    final navbarIsTop =
        widget.prefs.get(UserPreferences.navbarPosition) == NavbarPosition.top;
    final navbarIsLeft = !navbarIsTop;
    final navbarHeight = PlatformDetection.isTV
        ? (fullScreenRows ? 95.0 : (navbarIsTop ? 45.0 : 15.0))
        : (navbarIsTop
              ? (PlatformDetection.useMobileUi ? 60.0 : 80.0)
              : (fullScreenRows ? 0.0 : 80.0));
    final listTopPadding = includeMediaBar || showInfoOverlay
        ? 0.0
        : _isHomeRowsStyleV2()
        ? (fullScreenRows
              ? (safeTop + navbarHeight + 8.0).clamp(56.0, double.infinity)
              : safeTop + navbarHeight + 8)
        : safeTop + 56;
    final tvTopNavbarInset =
        navbarIsTop && PlatformDetection.isTV && !PlatformDetection.useMobileUi
        ? 48.0
        : 0.0;
    final rowLeftInset =
        (navbarIsLeft && !PlatformDetection.useMobileUi
            ? 56.0
            : tvTopNavbarInset) +
        (!PlatformDetection.useMobileUi ? 16.0 : 0.0);
    final infoTopBasePadding =
        (!PlatformDetection.useMobileUi && navbarHeight == 0) ? 14.0 : 8.0;
    final infoTopPadding = safeTop + navbarHeight + infoTopBasePadding;
    final infoAreaHeight = InfoArea.fixedHeight(
      isMobile: PlatformDetection.useMobileUi,
      desktopScale: desktopScale,
    );
    final infoBottomPadding = includeMediaBar ? 20.0 : 8.0;
    // Reserve the info band height up-front so revealing/hiding the InfoArea
    // overlay (a Stack child) does not shift row positions in the ListView.
    final infoOverlayPlaceholder = showInfoOverlay && _keepsInfoRoom()
        ? infoTopPadding + infoAreaHeight + infoBottomPadding
        : 0.0;

    final infoPlaceholderHeightBuilder = bannerMode
        ? ValueListenableBuilder<bool>(
            valueListenable: _infoRevealedNotifier,
            builder: (context, revealed, _) => SizedBox(
              height: revealed ? infoOverlayPlaceholder : 0.0,
            ),
          )
        : SizedBox(height: infoOverlayPlaceholder);

    final overlayBottom = _overlayBottom;
    final rowTopOffsets = _rowTopOffsets;
    final rowExtents = _rowExtents;
    final headerCount = (includeMediaBar ? 1 : 0) + 1;

    final minBottomPadding = _isHomeRowsStyleV2() ? 24.0 : 32.0;
    final double neededBottomPadding;
    if (PlatformDetection.useMobileUi) {
      // Touch moves the list rather than a row at a time, so the room kept
      // below for that reads as blank space here. It only needs to clear the
      // navbar the rows scroll behind.
      neededBottomPadding = minBottomPadding + _bottomNavbarInset();
    } else {
      // Ensure the last row can be scrolled so its top sits just below the
      // info overlay, otherwise scroll targets clamp to maxScrollExtent and
      // rows drift higher in the viewport as the user navigates downward.
      final viewportHeight = MediaQuery.of(context).size.height;
      final lastRowExtent = rowExtents.isEmpty ? 0.0 : rowExtents.last;
      neededBottomPadding =
          (viewportHeight -
                  (overlayBottom + (_isHomeRowsStyleV2() ? 4.0 : 8.0)) -
                  lastRowExtent)
              .clamp(minBottomPadding, double.infinity);
    }

    _ensureInitialHomeFocus(rows);

    if (!widget.viewModel.isLoading && rows.isEmpty && !includeMediaBar) {
      final l10n = AppLocalizations.of(context);
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              l10n.noHomeRowsLoaded,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(
              l10n.noHomeRowsHint,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurface.withAlpha(160),
              ),
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: () =>
                  widget.viewModel.refresh(preserveExisting: false),
              child: Text(l10n.retryHomeRows),
            ),
          ],
        ),
      );
    }

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _markUserGesture(),
      onPointerSignal: (pointerSignal) {
        if (pointerSignal is PointerScrollEvent) {
          _lastMouseWheelTime = DateTime.now();
          // A wheel tick is the user taking over, so the delayed realign on
          // return must not fight it.
          _returnScrollRowId = null;
        }
      },
      child: Stack(
        children: [
        Positioned.fill(
          child: Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: (_, event) => _handleRowsKeyEvent(event),
            child: HomeListMoved(
              lastKnownOffset: () => _scrollOffset,
              onBackAtTop: _onBackAtTopUnscrolled,
              child: _pullToRefresh(ListView.builder(
              controller: _scrollController,
              // A Home too short to scroll still has to take the pull.
              physics: PlatformDetection.useMobileUi
                  ? const AlwaysScrollableScrollPhysics()
                  : null,
                  padding: EdgeInsets.only(
                    top: listTopPadding,
                    bottom: neededBottomPadding,
                  ),
                  itemCount: rows.length +
                      headerCount +
                      (_showVjodExploreBand ? 1 : 0),
                  scrollCacheExtent: const ScrollCacheExtent.pixels(600.0),
                  itemBuilder: (context, index) {
                    if (includeMediaBar && index == 0) {
                      return ListenableBuilder(
                        listenable: Listenable.merge([
                          _mediaBarVisibleNotifier,
                          _infoRevealedNotifier,
                        ]),
                        builder: (context, _) {
                          // Without room of its own, the info band is drawn
                          // over the foot of the bar, which makes way.
                          final mediaBarVisible =
                              _mediaBarVisible &&
                              (!_infoRevealed ||
                                  !showInfoOverlay ||
                                  _keepsInfoRoom());
                          return AnimatedOpacity(
                            duration: _mediaBarFadeDuration,
                            curve: Curves.easeInOutCubic,
                            opacity: mediaBarVisible ? 1.0 : 0.0,
                            child: IgnorePointer(
                              ignoring: !mediaBarVisible,
                              child: ValueListenableBuilder<bool>(
                                valueListenable: widget.isHoverPausedNotifier,
                                builder: (context, isHoverPaused, _) {
                                  return ValueListenableBuilder<bool>(
                                    valueListenable: widget.isScrolledToTopNotifier,
                                    builder: (context, isScrolledToTop, _) {
                                      return ValueListenableBuilder<bool>(
                                        valueListenable: _chromeAudioActiveNotifier,
                                        builder: (context, chromeAudioActive, _) {
                                          // Mobile leaves _isActivelyScrolling out. Nothing listens
                                          // for its idle reset, so a stale true would pin the bar
                                          // paused after scrolling back to the top, and
                                          // isScrolledToTop already covers pausing during a scroll.
                                          final barPaused = isHoverPaused ||
                                              !isScrolledToTop ||
                                              (!PlatformDetection.isMobile &&
                                                  _isActivelyScrolling) ||
                                              chromeAudioActive;

                                          return RepaintBoundary(
                                            child: bannerMode
                                              ? BannerMediaBar(
                                                  viewModel: widget.mediaBarViewModel,
                                                  prefs: prefs,
                                                  height: mediaBarHeight,
                                                  externallyPaused:
                                                      barPaused ||
                                                      !mediaBarVisible ||
                                                      _activePreviewKey != null,
                                                  focusNode: _mediaBarFocusNode,
                                                  onNavigateDown: _moveFocusFromMediaBarToRows,
                                                  onNavigateUp: _navigateFromMediaBarToNavbar,
                                                  onNavigateLeft: navbarIsLeft
                                                      ? _navigateFromMediaBarToNavbar
                                                      : null,
                                                  onOpen: (item) => context.push(
                                                    Destinations.item(
                                                      item.itemId,
                                                      serverId: item.serverId,
                                                    ),
                                                  ),
                                                  onPlay: (item) => context.push(
                                                    Destinations.item(
                                                      item.itemId,
                                                      serverId: item.serverId,
                                                      autoPlay: true,
                                                    ),
                                                  ),
                                                )
                                              : MediaBar(
                                                  viewModel: widget.mediaBarViewModel,
                                                  prefs: prefs,
                                                  externallyPaused:
                                                      barPaused ||
                                                      !mediaBarVisible ||
                                                      _activePreviewKey != null,
                                                  height: mediaBarHeight,
                                                  onNavigateDown: _moveFocusFromMediaBarToRows,
                                                  onNavigateUp: _navigateFromMediaBarToNavbar,
                                                  onNavigateLeft: navbarIsLeft
                                                      ? _navigateFromMediaBarToNavbar
                                                      : null,
                                                  focusNode: _mediaBarFocusNode,
                                                  shelf: _bannerShelf(),
                                                ),
                                          );
                                        },
                                      );
                                    },
                                  );
                                },
                              ),
                            ),
                          );
                        },
                      );
                    }
                    final infoIndex = includeMediaBar ? 1 : 0;
                    if (index == infoIndex) {
                      return infoPlaceholderHeightBuilder;
                    }
                    if (index - headerCount >= rows.length) {
                      return _buildVjodExploreBand(rows);
                    }
                    final row = rows[index - headerCount];
                    final rowIndex = index - headerCount;
                    final l10n = AppLocalizations.of(context);
                    late final Widget rowChild;
                    if (row.isLoading) {
                      // The spinner's box has a height of its own, taller
                      // than a row of small posters: only empty room is cut,
                      // and the rows below stay put when this one lands.
                      rowChild = SingleChildScrollView(
                        physics: const NeverScrollableScrollPhysics(),
                        child: LibraryRow(
                          title: _localizedRowTitle(row, l10n),
                          isLoading: true,
                          children: const [],
                        ),
                      );
                    } else if (row.rowType == HomeRowType.liveTv) {
                      rowChild = _buildLiveTvRow(
                        row,
                        focusColor,
                        cardExpansion,
                        posterSize: posterSize,
                        rowIndex: rowIndex,
                        rows: rows,
                      );
                    } else if (row.id == HomeViewModel.replayRowId && _vjodTheme) {
                      rowChild = _buildReplayRow(row, rowIndex: rowIndex, rows: rows);
                    } else if (row.id == homeMoreRowId) {
                      rowChild = _buildMoreRow(row, rowIndex: rowIndex, rows: rows);
                    } else if (_isWideRow(row)) {
                      rowChild = _buildWideRow(row, rowIndex: rowIndex, rows: rows);
                    } else if (row.rowType == HomeRowType.libraryTilesSmall) {
                      rowChild = _buildLibraryButtonsRow(
                        row,
                        focusColor,
                        cardExpansion,
                        posterSize: posterSize,
                        rowIndex: rowIndex,
                        rows: rows,
                      );
                    } else {
                      rowChild = _buildMediaRow(
                        row: row,
                        rowIndex: rowIndex,
                        rows: rows,
                        prefs: prefs,
                        posterSize: posterSize,
                        watchedBehavior: watchedBehavior,
                        focusColor: focusColor,
                        cardExpansion: cardExpansion,
                        useSeriesThumbs: useSeriesThumbs,
                        l10n: l10n,
                      );
                    }

                    final contentHeight = _rowContentHeight(row, posterSize, prefs);
                    final targetExtent = rowExtents[rowIndex];
                    final isRowsV2 = _isRowModern(row, prefs);
                    final extraTopPadding = homeRowTopAir(
                      wanted:
                          (targetExtent - contentHeight) *
                          (isRowsV2 ? 0.1 : 0.5),
                      extent: targetExtent,
                      needed: _rowNeedsCache[rowIndex] ?? 0.0,
                    );

                    final paddedRowChild = extraTopPadding > 0.0
                        ? Padding(
                            padding: EdgeInsets.only(top: extraTopPadding),
                            child: rowChild,
                          )
                        : rowChild;

                    // Padding only bites if rows honour the extent worked out
                    // above, so all of them are pinned to it apart from mobile
                    // full screen rows, which size themselves.
                    final bool lockRowHeight =
                        !PlatformDetection.useMobileUi || !fullScreenRows;

                    if (row.isLoading) {
                      final itemWidget = Padding(
                        padding: EdgeInsets.only(left: rowLeftInset),
                        child: ValueListenableBuilder<double>(
                          valueListenable: _scrollOffsetNotifier,
                          builder: (context, scrollOffset, _) {
                            return _buildShiftedRow(
                              child: paddedRowChild,
                              rowIndex: rowIndex,
                              rowTopOffsets: rowTopOffsets,
                              rowExtents: rowExtents,
                              showInfoOverlay: showInfoOverlay,
                              overlayBottom: overlayBottom,
                            );
                          },
                        ),
                      );
                      if (lockRowHeight) {
                        return SizedBox(
                          height: rowExtents[rowIndex],
                          child: itemWidget,
                        );
                      }
                      return itemWidget;
                    }

                    final focusAir = homeRowFocusAir(
                      wanted: _focusedRowExtraSpacing,
                      extent: targetExtent,
                      topAir: extraTopPadding,
                      needed: _rowNeedsCache[rowIndex] ?? 0.0,
                    );
                    final itemWidget = Padding(
                      padding: EdgeInsets.only(left: rowLeftInset),
                      child: ValueListenableBuilder<int?>(
                        valueListenable: _activeFocusedRowNotifier,
                        builder: (context, activeRowIndex, _) {
                          return AnimatedPadding(
                            duration: _focusedRowSpacingDuration,
                            curve: Curves.easeOut,
                            padding: EdgeInsets.symmetric(
                              vertical: (PlatformDetection.isTV &&
                                      !fullScreenRows &&
                                      !showInfoOverlay &&
                                      rowIndex == activeRowIndex)
                                  ? focusAir
                                  : 0,
                            ),
                            child: ValueListenableBuilder<double>(
                              valueListenable: _scrollOffsetNotifier,
                              builder: (context, scrollOffset, _) {
                                return _buildShiftedRow(
                                  child: paddedRowChild,
                                  rowIndex: rowIndex,
                                  rowTopOffsets: rowTopOffsets,
                                  rowExtents: rowExtents,
                                  showInfoOverlay: showInfoOverlay,
                                  overlayBottom: overlayBottom,
                                );
                              },
                            ),
                          );
                        },
                      ),
                    );
                    if (lockRowHeight) {
                      return SizedBox(
                        height: rowExtents[rowIndex],
                        child: itemWidget,
                      );
                    }
                    return itemWidget;
                  },
                )),
            ),
              ),
            ),
        ValueListenableBuilder<bool>(
          valueListenable: _infoRevealedNotifier,
          builder: (context, infoRevealed, _) {
            if (infoRevealed && showInfoOverlay) {
              return Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      rowLeftInset + _kHomeRowLabelInset,
                      infoTopPadding,
                      16,
                      8,
                    ),
                    child: ValueListenableBuilder<AggregatedItem?>(
                      valueListenable: widget.selectedItemNotifier,
                      builder: (context, selectedItem, _) {
                        return InfoArea(item: selectedItem);
                      },
                    ),
                  ),
                ),
              );
            }
            return const SizedBox.shrink();
          },
        ),
        // The bottom navbar is the one navigation with no room for Tonight,
        // so it floats above it. The rail and the tabletop panel carry it.
        if (BottomNavInsetScope.maybeOf(context) != null)
          Positioned(
            right: 16,
            bottom: _bottomNavbarInset() + 16,
            child: FloatingActionButton.extended(
              heroTag: 'tonight_fab',
              backgroundColor: AppColorScheme.accent,
              foregroundColor: AppColorScheme.onAccent,
              onPressed: () => showTonight(context),
              icon: const Icon(Icons.nights_stay_rounded),
              label: Text(AppLocalizations.of(context).tonightButton),
            ),
          ),
      ],
    ),
  );
}

  Widget _buildLiveTvRow(
    HomeRow row,
    Color focusColor,
    bool cardExpansion, {
    required PosterSize posterSize,
    required int rowIndex,
    required List<HomeRow> rows,
  }) {
    final l10n = AppLocalizations.of(context);
    final metadataScale = _desktopUiScaleFactor();
    final squarePosterSide = _squarePosterSide(posterSize);
    final rowHeight = squarePosterSide + (56 * metadataScale);
    final actions = <_LiveTvAction>[
      _LiveTvAction(Icons.tv_rounded, l10n.guide, Destinations.liveTvGuide),
      _LiveTvAction(
        Icons.fiber_manual_record_rounded,
        l10n.recordings,
        Destinations.liveTvRecordings,
      ),
      _LiveTvAction(
        Icons.schedule_rounded,
        l10n.schedule,
        Destinations.liveTvSchedule,
      ),
      _LiveTvAction(
        Icons.movie_creation,
        l10n.series,
        Destinations.liveTvSeriesRecordings,
      ),
    ];
    return _buildTitledRow(
      key: _rowContainerKey(rowIndex),
      title: _localizedRowTitle(row, l10n),
      rowIndex: rowIndex,
      hasItems: actions.isNotEmpty,
      height: rowHeight,
      child: LockedFocusRow<_LiveTvAction>(
        key: _rowKey(rowIndex),
        items: actions,
          hubKey: _hubKeyForRow(row),
          controller: _rowHorizontalController(rowIndex),
          height: rowHeight,
          itemExtent: squarePosterSide,
          itemSpacing: _rowItemSpacing(squarePosterSide, cardExpansion),
          leadingPadding: _isHomeRowsStyleV2() ? _kHomeRowLabelInset : 0,
          clipBehavior: cardExpansion ? Clip.none : Clip.hardEdge,
          padding: const EdgeInsets.fromLTRB(_kHomeRowLabelInset, 5, 20, 5),
          onIndexChanged: (_, _) {
            _onHomeRowTileFocused(null);
          },
          onFocusChange: (has) => _onRowFocusTracked(rowIndex, has),
          onVerticalNavigation: (isUp) => _onRowVerticalNavigation(
            rowIndex: rowIndex,
            rows: rows,
            isUp: isUp,
          ),
          onLeftEdge: _onRowLeftEdge,
          onTap: (_, action) => context.push(action.destination),
          itemBuilder: (ctx, action, idx, isFocused) {
            return Align(
              alignment: Alignment.topCenter,
              child: SizedBox.square(
                dimension: squarePosterSide,
                child: GridButtonCard(
                  icon: action.icon,
                  label: action.label,
                  width: squarePosterSide,
                  height: squarePosterSide,
                  focusColor: focusColor,
                  cardFocusExpansion: cardExpansion,
                  externalIsFocused: isFocused,
                  onTap: () => context.push(action.destination),
                ),
              ),
            );
          },
        ),
    );
  }

  static bool _isVjodMoodTile(AggregatedItem item) =>
      item.rawData[HomeViewModel.vjodMoodKey] is String;

  static IconData _vjodMoodIcon(AggregatedItem item) =>
      switch (item.rawData[HomeViewModel.vjodMoodKey]) {
        'laugh' => Icons.sentiment_very_satisfied_rounded,
        'chills' => Icons.dark_mode_outlined,
        'escape' => Icons.rocket_launch_outlined,
        'think' => Icons.psychology_outlined,
        'comfort' => Icons.local_cafe_outlined,
        _ => Icons.casino_outlined,
      };

  /// A mood tile picks tonight's mood; any other tile opens its library.
  void _onLibraryButtonTap(AggregatedItem item) {
    if (_isVjodMoodTile(item)) {
      unawaited(
        widget.viewModel.setVjodMood(
          item.rawData[HomeViewModel.vjodMoodKey] as String?,
          AppLocalizations.of(context),
        ),
      );
      return;
    }
    _navigateToLibrary(context, item);
  }

  /// The mood chips: a single line of pills, much lower than a tile row.
  static double _vjodMoodChipRowHeight(double scale) => 70 * scale;

  /// "Ce soir, plutôt…" as the mock-up's chips under the banner: one pill
  /// per mood, today's in red, the focused one in white.
  /// VJOD 4.23: the Replay row as on the mock-up. Low wide tiles: « Mes
  /// émissions » first, light, with its new episodes and the shows
  /// followed; then each channel's own logo, whole, with a red badge when
  /// something new came out.
  Widget _buildReplayRow(
    HomeRow row, {
    required int rowIndex,
    required List<HomeRow> rows,
  }) {
    final l10n = AppLocalizations.of(context);
    final scale = _desktopUiScaleFactor();
    final phone = PlatformDetection.useMobileUi;
    final tileHeight = (phone ? 84.0 : 100.0) * scale;
    final tileWidth = (phone ? 150.0 : 200.0) * scale;
    final rowHeight = tileHeight + 22 * scale;
    return _buildTitledRow(
      key: _rowContainerKey(rowIndex),
      title: _localizedRowTitle(row, l10n),
      subtitle: _rowSubtitle(row, l10n),
      rowIndex: rowIndex,
      hasItems: row.items.isNotEmpty,
      height: rowHeight,
      child: LockedFocusRow<AggregatedItem>(
        key: _rowKey(rowIndex),
        items: row.items,
        itemKey: _rowItemIdentity,
        hubKey: _hubKeyForRow(row),
        controller: _rowHorizontalController(rowIndex),
        height: rowHeight,
        itemExtent: tileWidth,
        itemSpacing: 14 * scale,
        leadingPadding: _isHomeRowsStyleV2() ? _kHomeRowLabelInset : 0,
        clipBehavior: Clip.none,
        padding: EdgeInsets.fromLTRB(_kHomeRowLabelInset, 12 * scale, 20, 8),
        onIndexChanged: (_, item) => _onHomeRowTileFocused(item),
        onFocusChange: (has) => _onRowFocusTracked(rowIndex, has),
        onVerticalNavigation: (isUp) => _onRowVerticalNavigation(
          rowIndex: rowIndex,
          rows: rows,
          isUp: isUp,
        ),
        onLeftEdge: _onRowLeftEdge,
        onTap: (_, item) => _openReplay(context, item),
        onLongPress: (_, item) => unawaited(_replayLongPress(context, item)),
        itemBuilder: (ctx, item, idx, isFocused) => Align(
          alignment: Alignment.topLeft,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: () => _openReplay(context, item),
              onLongPress: () => unawaited(_replayLongPress(context, item)),
              child: _replayTile(item, tileWidth, tileHeight, scale, isFocused),
            ),
          ),
        ),
      ),
    );
  }

  /// « Plus d'idées » vient d'être ouvert, voir [homeRowInUse].
  bool _openingIdeas = false;

  /// Déplie l'Accueil sans bouger la page : la première rangée dépliée prend
  /// la place du bouton, et la télécommande avec.
  void _openAllIdeas(int rowIndex) {
    final remote = _rowStateOf(rowIndex)?.hasFocusedItem ?? false;
    _openingIdeas = true;
    widget.viewModel.showAllIdeas();
    _openingIdeas = false;
    if (!remote) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        _focusAdjacentRowItem(widget.viewModel.homeRows, rowIndex - 1, 1),
      );
    });
  }

  /// La dernière rangée : « Plus d'idées » (déplie le reste de l'Accueil) et
  /// « Ranger l'Accueil » (masquer ou monter une rangée).
  Widget _buildMoreRow(
    HomeRow row, {
    required int rowIndex,
    required List<HomeRow> rows,
  }) {
    final l10n = AppLocalizations.of(context);
    final scale = _desktopUiScaleFactor();
    final phone = PlatformDetection.useMobileUi;
    final tileWidth = (phone ? 200.0 : 260.0) * scale;
    final tileHeight = (phone ? 64.0 : 76.0) * scale;
    final rowHeight = tileHeight + 22 * scale;
    void open(AggregatedItem item) {
      if (item.id == homeMoreIdeas) {
        _openAllIdeas(rowIndex);
      } else {
        unawaited(_openArrangeSheet());
      }
    }
    return _buildTitledRow(
      key: _rowContainerKey(rowIndex),
      title: _localizedRowTitle(row, l10n),
      rowIndex: rowIndex,
      hasItems: row.items.isNotEmpty,
      height: rowHeight,
      child: LockedFocusRow<AggregatedItem>(
        key: _rowKey(rowIndex),
        items: row.items,
        itemKey: _rowItemIdentity,
        hubKey: _hubKeyForRow(row),
        controller: _rowHorizontalController(rowIndex),
        height: rowHeight,
        itemExtent: tileWidth,
        itemSpacing: 14 * scale,
        leadingPadding: _isHomeRowsStyleV2() ? _kHomeRowLabelInset : 0,
        clipBehavior: Clip.none,
        padding: EdgeInsets.fromLTRB(_kHomeRowLabelInset, 12 * scale, 20, 8),
        onFocusChange: (has) => _onRowFocusTracked(rowIndex, has),
        onVerticalNavigation: (isUp) => _onRowVerticalNavigation(
          rowIndex: rowIndex,
          rows: rows,
          isUp: isUp,
        ),
        onLeftEdge: _onRowLeftEdge,
        onTap: (_, item) => open(item),
        itemBuilder: (ctx, item, idx, isFocused) {
          final first = item.id == homeMoreIdeas;
          return Align(
            alignment: Alignment.topLeft,
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () => open(item),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  width: tileWidth,
                  height: tileHeight,
                  padding: EdgeInsets.symmetric(horizontal: 18 * scale),
                  decoration: BoxDecoration(
                    color: isFocused || first ? vjodInk : vjodButton,
                    borderRadius: BorderRadius.circular(12 * scale),
                    border: Border.all(color: isFocused ? vjodRed : Colors.transparent, width: 3 * scale),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        first ? Icons.expand_more_rounded : Icons.tune_rounded,
                        color: isFocused || first ? vjodPage : vjodInk,
                        size: 26 * scale,
                      ),
                      SizedBox(width: 12 * scale),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(item.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: isFocused || first ? vjodPage : vjodInk,
                                  fontSize: 17 * scale,
                                  fontWeight: FontWeight.w800,
                                )),
                            Text('${item.rawData[HomeViewModel.vjodWhyKey] ?? ''}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: (isFocused || first ? vjodPage : vjodInk).withValues(alpha: 0.65),
                                  fontSize: 13 * scale,
                                )),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  /// « Ranger l'Accueil » : chaque rangée, avec Monter et Masquer (ou
  /// Afficher). Marche à la télécommande comme au doigt.
  Future<void> _openArrangeSheet() async {
    final vm = widget.viewModel;
    final l10n = AppLocalizations.of(context);
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: vjodPage,
      builder: (sheetContext) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final rows = vm.homeRowsForArranging;
          final top = vm.bannerRow == null ? 0 : 1;
          final narrow = MediaQuery.sizeOf(ctx).width < 600;
          Widget iconAction(IconData icon, String tip, VoidCallback onTap, {bool autofocus = false}) => VjodFocusable(
            autofocus: autofocus,
            onTap: onTap,
            builder: (context, focused) => Tooltip(
              message: tip,
              child: Container(
                  width: 44,
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: focused ? vjodInk : vjodButton,
                    shape: BoxShape.circle,
                    boxShadow: vjodFocusRing(1, on: focused),
                  ),
                  child: Icon(icon, size: 22, color: focused ? vjodPage : vjodInk),
              ),
            ),
          );
          Widget action(String label, VoidCallback onTap, {bool autofocus = false}) => VjodFocusable(
            autofocus: autofocus,
            onTap: onTap,
            builder: (context, focused) => VjodButton(
              label: label,
              compact: true,
              ringed: focused,
              light: focused,
              scale: 1,
              onTap: onTap,
            ),
          );
          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.85),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 20, 24, 4),
                    child: Text('RANGER L’ACCUEIL', style: vjodDisplay(narrow ? 24 : 30)),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
                    child: Text(
                      narrow
                          ? '↑ et ↓ déplacent la rangée, l’œil la masque ou l’affiche.'
                          : 'Toutes les rangées de l’Accueil, dans l’ordre. Monter et Descendre les déplacent d’un cran ; une rangée masquée revient ici quand tu veux.',
                      style: TextStyle(color: vjodInk.withValues(alpha: 0.65), fontSize: 14),
                    ),
                  ),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      padding: EdgeInsets.symmetric(horizontal: narrow ? 16 : 24),
                      children: [
                        // La rangée de la bannière reste en tête : elle se
                        // masque, mais ne se déplace pas.
                        for (final (i, r) in rows.indexed)
                          Padding(
                            // La ligne suit sa rangée : le focus reste sur
                            // le bouton pressé quand elle monte ou descend.
                            key: ValueKey(r.id),
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    _localizedRowTitle(r, l10n),
                                    maxLines: narrow ? 2 : 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: vm.isHomeRowHidden(r.id) ? vjodInk.withValues(alpha: 0.4) : vjodInk,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                // Écran étroit (téléphone, Fold fermé) : des
                                // icônes, pour que le titre garde sa place.
                                if (narrow) ...[
                                  i > top
                                      ? iconAction(Icons.arrow_upward_rounded, 'Monter', () async {
                                          await vm.moveHomeRow(r.id, -1);
                                          setSheet(() {});
                                        }, autofocus: i == top + 1)
                                      : const SizedBox(width: 44),
                                  const SizedBox(width: 6),
                                  i >= top && i < rows.length - 1
                                      ? iconAction(Icons.arrow_downward_rounded, 'Descendre', () async {
                                          await vm.moveHomeRow(r.id, 1);
                                          setSheet(() {});
                                        }, autofocus: i == top)
                                      : const SizedBox(width: 44),
                                  const SizedBox(width: 6),
                                  vm.isHomeRowHidden(r.id)
                                      ? iconAction(Icons.visibility_off_rounded, 'Afficher', () async {
                                          await vm.showHomeRow(r.id);
                                          setSheet(() {});
                                        })
                                      : iconAction(Icons.visibility_rounded, 'Masquer', () async {
                                          await vm.hideHomeRow(r.id);
                                          setSheet(() {});
                                        }),
                                ] else ...[
                                  if (i > top)
                                    action('Monter', () async {
                                      await vm.moveHomeRow(r.id, -1);
                                      setSheet(() {});
                                    }, autofocus: i == top + 1),
                                  const SizedBox(width: 8),
                                  if (i >= top && i < rows.length - 1)
                                    action('Descendre', () async {
                                      await vm.moveHomeRow(r.id, 1);
                                      setSheet(() {});
                                    }, autofocus: i == top),
                                  const SizedBox(width: 8),
                                  vm.isHomeRowHidden(r.id)
                                      ? action('Afficher', () async {
                                          await vm.showHomeRow(r.id);
                                          setSheet(() {});
                                        })
                                      : action('Masquer', () async {
                                          await vm.hideHomeRow(r.id);
                                          setSheet(() {});
                                        }),
                                ],
                              ],
                            ),
                          ),
                        if (vm.homeArranged)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: action('Revenir à l’ordre d’origine', () async {
                                await vm.resetHomeArrangement();
                                setSheet(() {});
                              }),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  /// « Reprendre », « Aussi pour ce soir », « En ce moment à la télé »,
  /// « Sport en direct » et les enregistrements : des cartes larges, le titre
  /// et l'avancement dans l'image.
  Widget _buildWideRow(
    HomeRow row, {
    required int rowIndex,
    required List<HomeRow> rows,
  }) {
    final l10n = AppLocalizations.of(context);
    final scale = _desktopUiScaleFactor();
    final phone = PlatformDetection.useMobileUi;
    final tileWidth = _wideTileWidth;
    final rowHeight = _wideRowHeight;
    void open(AggregatedItem item) {
      _finishSharedPreview(releaseResources: true);
      _openRowItem(row, item);
    }

    return _buildTitledRow(
      key: _rowContainerKey(rowIndex),
      title: _localizedRowTitle(row, l10n),
      subtitle: _rowSubtitle(row, l10n),
      rowIndex: rowIndex,
      hasItems: row.items.isNotEmpty,
      height: rowHeight,
      child: LockedFocusRow<AggregatedItem>(
        key: _rowKey(rowIndex),
        items: row.items,
        itemKey: _rowItemIdentity,
        hubKey: _hubKeyForRow(row),
        controller: _rowHorizontalController(rowIndex),
        height: rowHeight,
        itemExtent: tileWidth,
        itemSpacing: 16 * scale,
        leadingPadding: _isHomeRowsStyleV2() ? _kHomeRowLabelInset : 0,
        clipBehavior: Clip.none,
        padding: EdgeInsets.fromLTRB(_kHomeRowLabelInset, 12 * scale, 20, 8),
        onIndexChanged: (index, item) {
          _onHomeRowTileFocused(item);
          if (index >= row.items.length - 8) {
            widget.viewModel.loadMoreForRow(row.id);
          }
        },
        onFocusChange: (has) => _onRowFocusTracked(rowIndex, has),
        onVerticalNavigation: (isUp) => _onRowVerticalNavigation(
          rowIndex: rowIndex,
          rows: rows,
          isUp: isUp,
        ),
        onLeftEdge: _onRowLeftEdge,
        onLongPress: _hasLongPress(row) ? (_, item) => _onItemLongPress(item) : null,
        onTap: (_, item) => open(item),
        itemBuilder: (ctx, item, idx, isFocused) => Align(
          alignment: Alignment.topLeft,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: () => open(item),
              onLongPress: _hasLongPress(row) ? () => _onItemLongPress(item) : null,
              onSecondaryTap: _hasLongPress(row) ? () => _onItemLongPress(item) : null,
              child: _wideFace(
                item,
                tileWidth,
                phone ? scale * 0.86 : _vjodRowScale * scale,
                isFocused,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// L'appui long parle d'un titre : rien à dire sur une chaîne ou un match.
  static bool _hasLongPress(HomeRow row) =>
      row.id == 'resume' || row.id == homeAlsoTonightId;

  /// Les rangées aux cartes larges, titre écrit dans l'image.
  bool _isWideRow(HomeRow row) =>
      row.id == HomeViewModel.tvNowRowId ||
      row.id == HomeViewModel.sportLiveRowId ||
      row.id == HomeViewModel.recordingsRowId ||
      row.id == homeAlsoTonightId ||
      // Les extraits à la sélection ne se jouent que dans une carte
      // classique : qui les a choisis les garde.
      (row.id == 'resume' &&
          _vjodTheme &&
          !widget.prefs.get(UserPreferences.episodePreviewEnabled));

  double get _wideTileWidth {
    final scale = _desktopUiScaleFactor();
    return PlatformDetection.useMobileUi
        ? 220 * scale
        : MediaBarShelfRow.cardWidth * _vjodRowScale * scale;
  }

  double get _wideRowHeight {
    final scale = _desktopUiScaleFactor();
    return VjodWideFace.heightFor(_wideTileWidth) + 24 * scale;
  }

  /// La carte large de [item], dans sa rangée ou dans la bannière.
  Widget _wideFace(AggregatedItem item, double width, double scale, bool focused) {
    final raw = item.rawData;
    final channel = '${raw[HomeViewModel.liveChannelKey] ?? ''}';
    final played = item.playedPercentage;
    final progress = played == null || played <= 0 ? null : (played / 100).clamp(0.0, 1.0);
    if (raw.containsKey(HomeViewModel.liveStatusKey)) {
      final status = '${raw[HomeViewModel.liveStatusKey] ?? ''}';
      return VjodWideFace(
        width: width,
        scale: scale,
        title: item.name,
        line: [channel, status].where((t) => t.isNotEmpty).join(' · '),
        image: '${raw[HomeViewModel.liveImageKey] ?? ''}',
        logo: '${raw[HomeViewModel.liveLogoKey] ?? ''}',
        progress: progress,
        focused: focused,
      );
    }
    final request = raw[homeAlsoRequestKey] == true;
    final wide = _wideImageUrl(item, width);
    final poster = '${raw['PosterPath'] ?? ''}';
    final kind = VjodTitleKind.of(item);
    return VjodWideFace(
      kind: kind,
      art: kind == VjodTitleKind.game
          ? VjodGameArt(game: raw[HomeViewModel.iptvResumeKey] as Map, wide: true)
          : null,
      width: width,
      scale: scale,
      title: _wideTitle(item),
      line: request ? AppLocalizations.of(context).seerrTagRequest : _wideLine(item),
      lineIcon: request ? Icons.add_circle_rounded : null,
      lineColor: request ? AppColorScheme.accent : null,
      image: wide ?? _seerrArtUrl(poster, 342),
      upright: wide == null && poster.isNotEmpty,
      progress: progress,
      focused: focused,
    );
  }

  String _wideTitle(AggregatedItem item) =>
      item.type == 'Episode' ? item.seriesName ?? item.name : item.name;

  /// « S1 É4 · reste 19 min », ou ce que dit la rangée de ce titre.
  String? _wideLine(AggregatedItem item) {
    final why = item.rawData[HomeViewModel.vjodWhyKey] as String?;
    if (why != null && why.isNotEmpty) return why;
    final season = item.parentIndexNumber;
    final episode = item.indexNumber;
    final left = _vjodMinutesLeft(item);
    final parts = [
      if (item.type == 'Episode' && season != null && episode != null)
        'S$season É$episode',
      if (left != null) AppLocalizations.of(context).vjodMinutesLeft(left),
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  /// L'image large de [item], sans titre peint dedans : la carte l'écrit.
  String? _wideImageUrl(AggregatedItem item, double width) {
    final backdrop = '${item.rawData['BackdropPath'] ?? ''}';
    if (backdrop.isNotEmpty) return _seerrArtUrl(backdrop, 780);
    if (item.serverId == 'seerr') return null;
    return _resolveLandscapeImageUrl(
      item,
      widget.viewModel.imageApiForServer(item.serverId),
      VjodWideFace.heightFor(width),
      MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0),
    );
  }

  static String? _seerrArtUrl(String path, int width) => path.isEmpty
      ? null
      : path.startsWith('/')
      ? 'https://image.tmdb.org/t/p/w$width$path'
      : path;

  /// La rangée que porte la bannière, sous « Ce soir ».
  MediaBarShelf? _bannerShelf() {
    final row = widget.viewModel.bannerRow;
    if (row == null) return null;
    final items = row.items;
    return MediaBarShelf(
      title: _localizedRowTitle(row, AppLocalizations.of(context)),
      count: items.length,
      label: (i) => [_wideTitle(items[i]), ?_wideLine(items[i])].join(', '),
      card: (i, width, scale, focused) => _wideFace(items[i], width, scale, focused),
      onOpen: (i) {
        _finishSharedPreview(releaseResources: true);
        _openRowItem(row, items[i]);
      },
      onLongPress: (i) => _onItemLongPress(items[i]),
      onReached: (i) {
        if (i >= items.length - 8) widget.viewModel.loadMoreForRow(row.id);
      },
    );
  }

  /// La bannière a la place de porter une rangée : celle de VJOD, affichée ou
  /// en route, ailleurs qu'au téléphone.
  bool _bannerTakesRow() {
    if (PlatformDetection.useMobileUi || !_vjodTheme || !_isMediaBarEnabledByMode()) {
      return false;
    }
    final mode = UserPreferences.normalizeMediaBarMode(
      widget.prefs.get(UserPreferences.mediaBarMode),
    );
    if (mode != UserPreferences.mediaBarModeVjod) return false;
    final state = widget.mediaBarViewModel.state;
    return state is MediaBarLoading ||
        (state is MediaBarReady && state.items.isNotEmpty);
  }

  /// Ouvre la carte [item] de la rangée [row], comme un appui.
  void _openRowItem(HomeRow row, AggregatedItem item) {
    if (row.rowType == HomeRowType.libraryTiles) {
      _navigateToLibrary(context, item);
    } else if (row.rowType == HomeRowType.genres && row.id == 'genres') {
      context.push(Destinations.genre(item.name, genreId: item.id));
    } else if (row.rowType == HomeRowType.studios && row.id == 'studios') {
      context.push(Destinations.studio(item.name));
    } else if (item.rawData[HomeViewModel.surpriseFlag] == true) {
      _playSurprise(context, item);
    } else if (item.rawData[HomeViewModel.top10SwitchFlag] == true) {
      unawaited(_showTop10(series: !widget.viewModel.top10ShowsSeries));
    } else if (item.rawData[HomeViewModel.iptvResumeKey] is Map) {
      _openIptvResume(context, item);
    } else if (item.rawData[HomeViewModel.replayKey] is Map) {
      _openReplay(context, item);
    } else if (item.rawData[HomeViewModel.tvNowKey] is Map) {
      unawaited(_openTvNow(context, item));
    } else if (item.serverId == 'seerr') {
      _navigateToSeerrItem(
        context,
        item,
        onForYouRequested: () => widget.viewModel.removeFromForYouRow(item),
        onNotInterested: () => widget.viewModel.markNotInterested(item),
        onEditTaste: _openTasteQuestionnaire,
      );
    } else {
      context.push(
        Destinations.itemOrPhoto(
          item.id,
          serverId: item.serverId,
          type: item.type,
          channelId: item.channelId,
        ),
      );
    }
  }

  Widget _replayTile(AggregatedItem item, double w, double h, double scale, bool focused) {
    final r = item.rawData[HomeViewModel.replayKey];
    final mine = r is Map && r['kind'] == 'mine';
    final fresh = (item.rawData[HomeViewModel.replayFreshKey] as num?)?.toInt() ?? 0;
    final radius = BorderRadius.circular(12 * scale);
    final ring = Border.all(color: focused ? vjodInk : Colors.transparent, width: 3 * scale);
    final Widget body;
    if (mine) {
      final names = '${item.rawData[HomeViewModel.replayNamesKey] ?? ''}';
      body = Container(
        decoration: BoxDecoration(color: MaTvColors.ink, borderRadius: radius, border: ring),
        padding: EdgeInsets.symmetric(horizontal: 14 * scale, vertical: 8 * scale),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Mes émissions',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: const Color(0xFF141210), fontSize: 19 * scale, fontWeight: FontWeight.w900)),
            SizedBox(height: 2 * scale),
            Text(
              fresh > 0 ? '$fresh nouveau${fresh > 1 ? 'x' : ''} épisode${fresh > 1 ? 's' : ''}' : (names.isEmpty ? 'Suis tes émissions' : 'Rien de nouveau'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: const Color(0xFF141210), fontSize: 13 * scale, fontWeight: FontWeight.w600),
            ),
            if (names.isNotEmpty)
              Text(names,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: const Color(0xFF4A463F), fontSize: 11.5 * scale)),
          ],
        ),
      );
    } else {
      final logo = '${item.rawData[HomeViewModel.replayLogoKey] ?? ''}';
      final name = item.name;
      final label = Center(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 10 * scale),
          child: Text(name,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: MaTvColors.ink, fontSize: 20 * scale, fontWeight: FontWeight.w900)),
        ),
      );
      body = Container(
        decoration: BoxDecoration(color: const Color(0xFF24252B), borderRadius: radius, border: ring),
        padding: EdgeInsets.symmetric(horizontal: 18 * scale, vertical: 14 * scale),
        child: logo.isEmpty
            ? label
            : Image.network(
                logo,
                fit: BoxFit.contain,
                cacheWidth: (w * 2).round(),
                semanticLabel: name,
                errorBuilder: (_, _, _) => label,
              ),
      );
    }
    final pinned = item.rawData[HomeViewModel.replayPinnedKey] == true;
    return SizedBox(
      width: w,
      height: h,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(child: AnimatedScale(scale: focused ? 1.04 : 1, duration: const Duration(milliseconds: 120), child: body)),
          if (!mine && fresh > 0)
            Positioned(
              top: -8 * scale,
              right: -8 * scale,
              child: Container(
                padding: EdgeInsets.symmetric(horizontal: 9 * scale, vertical: 3 * scale),
                decoration: BoxDecoration(color: vjodRed, borderRadius: BorderRadius.circular(12 * scale)),
                child: Text('$fresh',
                    style: TextStyle(color: Colors.white, fontSize: 13 * scale, fontWeight: FontWeight.w700)),
              ),
            ),
          if (pinned)
            Positioned(
              left: 8 * scale,
              top: 6 * scale,
              child: Icon(Icons.push_pin_rounded, size: 14 * scale, color: MaTvColors.mute),
            ),
        ],
      ),
    );
  }

  Widget _buildVjodMoodChipsRow(
    HomeRow row, {
    required int rowIndex,
    required List<HomeRow> rows,
  }) {
    final l10n = AppLocalizations.of(context);
    final scale = _desktopUiScaleFactor();
    final rowHeight = _vjodMoodChipRowHeight(scale);
    final chipHeight = 46 * scale;
    final chipWidth = (PlatformDetection.useMobileUi ? 150 : 190) * scale;
    return _buildTitledRow(
      key: _rowContainerKey(rowIndex),
      title: _localizedRowTitle(row, l10n),
      subtitle: _rowSubtitle(row, l10n),
      rowIndex: rowIndex,
      hasItems: row.items.isNotEmpty,
      height: rowHeight,
      child: LockedFocusRow<AggregatedItem>(
        key: _rowKey(rowIndex),
        items: row.items,
        itemKey: _rowItemIdentity,
        hubKey: _hubKeyForRow(row),
        controller: _rowHorizontalController(rowIndex),
        height: rowHeight,
        itemExtent: chipWidth,
        itemSpacing: 10 * scale,
        leadingPadding: _isHomeRowsStyleV2() ? _kHomeRowLabelInset : 0,
        clipBehavior: Clip.none,
        padding: EdgeInsets.fromLTRB(_kHomeRowLabelInset, 8, 20, 8),
        onIndexChanged: (_, item) => _onHomeRowTileFocused(item),
        onFocusChange: (has) => _onRowFocusTracked(rowIndex, has),
        onVerticalNavigation: (isUp) => _onRowVerticalNavigation(
          rowIndex: rowIndex,
          rows: rows,
          isUp: isUp,
        ),
        onLeftEdge: _onRowLeftEdge,
        onTap: (_, item) => _onLibraryButtonTap(item),
        itemBuilder: (ctx, item, idx, isFocused) {
          final picked = item.name.startsWith('✓');
          final label = picked ? item.name.substring(1).trim() : item.name;
          final Color bg;
          final Color fg;
          if (isFocused) {
            bg = vjodInk;
            fg = const Color(0xFF0B0B0D);
          } else if (picked) {
            bg = vjodRed;
            fg = vjodInk;
          } else {
            bg = const Color(0xFF24252B);
            fg = vjodInk;
          }
          return Align(
            alignment: Alignment.centerLeft,
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () => _onLibraryButtonTap(item),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  width: chipWidth,
                  height: chipHeight,
                  padding: EdgeInsets.symmetric(horizontal: 14 * scale),
                  decoration: BoxDecoration(
                    color: bg,
                    borderRadius: BorderRadius.circular(chipHeight / 2),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(_vjodMoodIcon(item), size: 20 * scale, color: fg),
                      SizedBox(width: 8 * scale),
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: fg,
                            fontSize: 16 * scale,
                            fontWeight:
                                picked ? FontWeight.w700 : FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildLibraryButtonsRow(
    HomeRow row,
    Color focusColor,
    bool cardExpansion, {
    required PosterSize posterSize,
    required int rowIndex,
    required List<HomeRow> rows,
  }) {
    if (row.id == HomeViewModel.vjodMoodRowId) {
      return _buildVjodMoodChipsRow(row, rowIndex: rowIndex, rows: rows);
    }
    final l10n = AppLocalizations.of(context);
    final metadataScale = _desktopUiScaleFactor();
    final squarePosterSide = _squarePosterSide(posterSize);
    final headroom = _focusHeadroom(squarePosterSide, cardExpansion);
    final rowHeight = squarePosterSide + (56 * metadataScale) + headroom;
    return _buildTitledRow(
      key: _rowContainerKey(rowIndex),
      title: _localizedRowTitle(row, l10n),
      rowIndex: rowIndex,
      hasItems: row.items.isNotEmpty,
      height: rowHeight,
      child: LockedFocusRow<AggregatedItem>(
        key: _rowKey(rowIndex),
        items: row.items,
          itemKey: _rowItemIdentity,
          hubKey: _hubKeyForRow(row),
          controller: _rowHorizontalController(rowIndex),
          height: rowHeight,
          itemExtent: squarePosterSide,
          itemSpacing: _rowItemSpacing(squarePosterSide, cardExpansion),
          leadingPadding: _isHomeRowsStyleV2() ? _kHomeRowLabelInset : 0,
          clipBehavior: cardExpansion ? Clip.none : Clip.hardEdge,
          padding: EdgeInsets.fromLTRB(
            _kHomeRowLabelInset,
            5 + headroom,
            20,
            5,
          ),
          onIndexChanged: (_, item) {
            _onHomeRowTileFocused(item);
          },
          onFocusChange: (has) => _onRowFocusTracked(rowIndex, has),
          onVerticalNavigation: (isUp) => _onRowVerticalNavigation(
            rowIndex: rowIndex,
            rows: rows,
            isUp: isUp,
          ),
          onLeftEdge: _onRowLeftEdge,
          onTap: (_, item) => _onLibraryButtonTap(item),
          onLongPress: (_, item) {
            if (_isVjodMoodTile(item)) return;
            showContextMenu(context, item, onChanged: () => setState(() {}));
          },
          itemBuilder: (ctx, item, idx, isFocused) {
            final collectionType =
                (item.rawData['CollectionType'] as String? ?? '').toLowerCase();
            final icon = _isVjodMoodTile(item)
                ? _vjodMoodIcon(item)
                : isGameLibrary(item.id, collectionType, item.name)
                ? gameLibraryIcon
                : _iconForCollectionType(collectionType);
            return Align(
              alignment: Alignment.topCenter,
              child: SizedBox.square(
                dimension: squarePosterSide,
                child: GridButtonCard(
                  icon: icon,
                  label: item.name,
                  width: squarePosterSide,
                  height: squarePosterSide,
                  focusColor: focusColor,
                  cardFocusExpansion: cardExpansion,
                  externalIsFocused: isFocused,
                  onTap: () => _onLibraryButtonTap(item),
                  onLongPress: _isVjodMoodTile(item)
                      ? null
                      : () => showContextMenu(
                          context,
                          item,
                          onChanged: () => setState(() {}),
                        ),
                  onSecondaryTap: _isVjodMoodTile(item)
                      ? null
                      : () => showContextMenu(
                          context,
                          item,
                          onChanged: () => setState(() {}),
                        ),
                ),
              ),
            );
          },
        ),
    );
  }

  Widget _buildMediaRow({
    required HomeRow row,
    required int rowIndex,
    required List<HomeRow> rows,
    required UserPreferences prefs,
    required PosterSize posterSize,
    required WatchedIndicatorBehavior watchedBehavior,
    required Color focusColor,
    required bool cardExpansion,
    required bool useSeriesThumbs,
    required AppLocalizations l10n,
  }) {
    final suppressFocusGlow = ThemeRegistry.active.borders.focusGlow.isNotEmpty;
    // The mock-up's posters carry where a title stands, not what it is.
    final showMediaTypeBadges = !_vjodTheme &&
        showsMediaTypeBadges(
          prefs.get(UserPreferences.mediaTypeBadgeBehavior),
          row.items,
        );
    final isSeerrRowOverride = _isSeerrFilterRow(row);
    final isRowsV2 = _isRowModern(row, prefs);
    final isModernMyMediaStatic = _isModernMyMediaStatic(row, prefs);
    final rowImageType = isSeerrRowOverride
        ? ImageType.thumb
        : (isRowsV2
            ? (isModernMyMediaStatic ? ImageType.thumb : ImageType.poster)
            : _homeRowImageTypeForRow(row, prefs));
    final plankScale = _plankScaleFor(row, prefs);
    final keepsUpright = _keepsUpright(row, prefs);
    final desktopScale = _desktopUiScaleFactor();
    final metadataScale = desktopScale;
    final platformScale = _rowPlatformScale(row, desktopScale);
    final v2ImageHeight =
        modernImageHeight(posterSize, platformScale);
    final v2MetadataHeightBudget = _v2MetadataBudgetFor(row, prefs);
    final v2PortraitAspect = row.isAudio ? 1.0 : 2 / 3;
    final v2FocusedAspect = row.isAudio ? 1.0 : 16 / 9;
    final v2PortraitWidth = v2ImageHeight * v2PortraitAspect;
    final v2FocusedWidth = v2ImageHeight * v2FocusedAspect;
    final navbarIsTopV2 =
        widget.prefs.get(UserPreferences.navbarPosition) == NavbarPosition.top;
    final rowLeftInsetV2 =
        (navbarIsTopV2
            ? (PlatformDetection.isTV && !PlatformDetection.useMobileUi
                  ? 48.0
                  : 0.0)
            : (!PlatformDetection.useMobileUi ? 56.0 : 0.0)) +
        (!PlatformDetection.useMobileUi ? 16.0 : 0.0);
    final v2ExtendedWidth = isRowsV2
        ? (MediaQuery.of(context).size.width -
                  rowLeftInsetV2 -
                  16.0 -
                  MediaQuery.paddingOf(context).right -
                  16.0)
              .clamp(v2PortraitWidth, double.infinity)
              .toDouble()
        : v2PortraitWidth;
    // A phone caps a focused card at the row width, so the static My Media
    // card has to use the capped number or it ends up wider than any focused
    // card ever gets.
    final v2FocusedWidthForCurrentViewport =
        isRowsV2 && PlatformDetection.useMobileUi
        ? v2FocusedWidth.clamp(v2PortraitWidth, v2ExtendedWidth).toDouble()
        : v2FocusedWidth;

    double maxCardHeight = 0;
    double maxImageHeight = 0;
    double firstCardWidth = 0;
    if (isRowsV2) {
      maxImageHeight = v2ImageHeight;
      maxCardHeight = v2ImageHeight +
          (v2MetadataHeightBudget * metadataScale) +
          MediaCard.plankRoom(plankScale);
      firstCardWidth = isModernMyMediaStatic
          ? v2FocusedWidthForCurrentViewport
          : v2PortraitWidth;
      if (!isModernMyMediaStatic) {
        _prefetchV2RowLeadImage(
          row: row,
          rowIndex: rowIndex,
          v2ImageHeight: v2ImageHeight,
          v2FocusedWidth: v2FocusedWidth,
          useSeriesThumbs: useSeriesThumbs,
        );
      }
    } else {
      for (final item in row.items) {
        final ar = _aspectRatioForRowItem(item, row, rowImageType);
        final height =
            (ar > 1
                ? posterSize.landscapeHeight.toDouble()
                : posterSize.portraitHeight.toDouble()) *
            platformScale;
        if (height > maxImageHeight) maxImageHeight = height;
        final cardHeight = height + (_classicCardMetadataHeight * metadataScale);
        if (cardHeight > maxCardHeight) maxCardHeight = cardHeight;
        if (firstCardWidth == 0) firstCardWidth = height * ar;
      }
      maxCardHeight += _classicRowPadding(row, prefs) + MediaCard.plankRoom(plankScale);
    }

    if (firstCardWidth == 0) {
      final defaultAspect = row.isAudio ? 1.0 : 2 / 3;
      firstCardWidth =
          posterSize.portraitHeight.toDouble() * platformScale * defaultAspect;
    }
    if (maxCardHeight == 0) {
      maxImageHeight = posterSize.portraitHeight.toDouble() * platformScale;
      maxCardHeight =
          maxImageHeight +
          (_classicCardMetadataHeight * metadataScale);
    }

    final rowPadding = 5.0 * metadataScale;
    final topPadding =
        rowPadding + _focusHeadroom(maxImageHeight, cardExpansion);
    final lockedRowHeight = maxCardHeight + topPadding + rowPadding;

    final subtitle = _rowSubtitle(row, l10n);
    final hasSubtitle = subtitle != null && subtitle.isNotEmpty;
    final rowTotalHeight =
        lockedRowHeight + (hasSubtitle ? 18.0 : 0.0);

    if (row.isLoading && row.items.isEmpty) {
      return _buildTitledRow(
        key: _rowContainerKey(rowIndex),
        title: _localizedRowTitle(row, l10n),
        subtitle: subtitle,
        rowIndex: rowIndex,
        hasItems: false,
        height: rowTotalHeight,
        child: SkeletonHomeRow(
          cardWidth: firstCardWidth,
          imageHeight: isRowsV2
              ? v2ImageHeight
              : (posterSize.portraitHeight.toDouble() * platformScale),
          itemSpacing: _rowItemSpacing(firstCardWidth, cardExpansion),
          leadingPadding: isRowsV2 ? _kHomeRowLabelInset : 0,
          isModern: isRowsV2,
        ),
      );
    }

    final itemSpacing = _rowItemSpacing(firstCardWidth, cardExpansion);

    return _buildTitledRow(
      key: _rowContainerKey(rowIndex),
      title: _localizedRowTitle(row, l10n),
      subtitle: subtitle,
      rowIndex: rowIndex,
      hasItems: row.items.isNotEmpty,
      height: rowTotalHeight,
      child: _onPlank(
        scale: plankScale,
        top: topPadding + maxImageHeight,
        child: LockedFocusRow<AggregatedItem>(
        key: _rowKey(rowIndex),
        items: row.items,
          itemKey: _rowItemIdentity,
          hubKey: _hubKeyForRow(row),
          controller: _rowHorizontalController(rowIndex),
          height: lockedRowHeight,
          itemExtent: firstCardWidth,
          itemSpacing: itemSpacing,
          leadingPadding: isRowsV2 ? _kHomeRowLabelInset : 0,
          clipBehavior: (isRowsV2 || cardExpansion || _vjodTheme) ? Clip.none : Clip.hardEdge,
          padding: EdgeInsets.fromLTRB(
            _kHomeRowLabelInset,
            topPadding,
            _kHomeRowTrailingInset,
            rowPadding,
          ),
          onFocusChange: (has) => _onRowFocusTracked(rowIndex, has),
          onVerticalNavigation: (isUp) => _onRowVerticalNavigation(
            rowIndex: rowIndex,
            rows: rows,
            isUp: isUp,
          ),
          onLeftEdge: _onRowLeftEdge,
          onIndexChanged: (index, item) {
          final forceReveal = _forceRevealOnNextRowFocusFromMediaBar;
          _forceRevealOnNextRowFocusFromMediaBar = false;
          widget.onItemSelected(item);
          if (isRowsV2) {
            final previewKey = _previewKeyFor(item, rowIndex);
            final delayExpansion =
                prefs.get(UserPreferences.delayCardExpansionOnRapidScroll);
            _v2Expansion.forgetHover();
            _v2Expansion.settle(
              previewKey,
              delayExpansion: delayExpansion && !PlatformDetection.useMobileUi,
            );
          }
          if (isRowsV2 && !row.isAudio && !isModernMyMediaStatic) {
            _primeV2FocusedRatings(item);
            _prefetchV2FocusNeighbors(
              row: row,
              focusedIndex: index,
              v2ImageHeight: v2ImageHeight,
              v2FocusedWidth: v2FocusedWidth,
              useSeriesThumbs: useSeriesThumbs,
            );
          }
          unawaited(
            _revealAndScrollToPinnedInfo(ignoreScrollCooldown: forceReveal),
          );
          final canPreview = _supportsEpisodePreview(item);
          if (!PlatformDetection.useMobileUi && canPreview) {
            _schedulePreview(item, delay: _previewStartDelay, rowIndex: rowIndex);
          } else {
            _finishSharedPreview();
          }
          if (index >= row.items.length - 8) {
            widget.viewModel.loadMoreForRow(row.id);
          }
        },
        onLongPress: (_, item) => _onItemLongPress(item),
        onTap: (_, item) {
          _finishSharedPreview(releaseResources: true);
          _openRowItem(row, item);
        },
        itemBuilder: (ctx, item, idx, isFocused) {
          final requestScale = MediaQuery.devicePixelRatioOf(
            context,
          ).clamp(1.0, 2.0);
          final imageApi = widget.viewModel.imageApiForServer(item.serverId);
          final previewKey = _previewKeyFor(item, rowIndex);
          final isV2MobileTouch = isRowsV2 && PlatformDetection.useMobileUi &&
              InputModeTracker.of(ctx) == InputMode.pointer;
          final delayExpansion =
              prefs.get(UserPreferences.delayCardExpansionOnRapidScroll);
          return SelectorBuilder<bool>(
            listenable: _v2Expansion.listenable,
            select: () => isRowsV2
                ? _v2Expansion.isExpanded(
                    previewKey,
                    isFocused: isFocused,
                    isTouch: isV2MobileTouch,
                    delayExpansion:
                        delayExpansion && !PlatformDetection.useMobileUi,
                  )
                : isFocused,
            builder: (ctx, effectiveV2Focused) {
          late final double ar;
          late final double width;
          late final String? imageUrl;
          final showsV2Details =
              isRowsV2 && effectiveV2Focused && !row.isAudio && !isModernMyMediaStatic;
          final canUseExpandedV2Card = showsV2Details && !keepsUpright;

          if (isRowsV2) {
            if (isModernMyMediaStatic) {
              ar = v2FocusedAspect;
              width = v2FocusedWidthForCurrentViewport;
              imageUrl = _cachedRowImageUrl(
                item,
                imageApi,
                v2ImageHeight,
                ImageType.thumb,
                false,
                requestScale,
                isMyMediaRow: true,
              );
            } else {
              ar = canUseExpandedV2Card ? v2FocusedAspect : v2PortraitAspect;
              width = canUseExpandedV2Card
                  ? v2FocusedWidthForCurrentViewport
                  : v2PortraitWidth;
              final posterUrl = _cachedRowImageUrl(
                item,
                imageApi,
                v2ImageHeight,
                ImageType.poster,
                item.type == 'Episode' ? true : useSeriesThumbs,
                requestScale,
                isMyMediaRow: row.rowType == HomeRowType.libraryTiles,
              );
              imageUrl = canUseExpandedV2Card
                  ? (_resolveV2FocusedImageUrl(
                          item,
                          imageApi,
                          v2ImageHeight,
                          useSeriesThumbs,
                          requestScale,
                        ) ??
                        posterUrl)
                  : posterUrl;
            }
          } else {
            final image = _unfocusedCardImage(
              row,
              item,
              prefs: prefs,
              posterSize: posterSize,
              useSeriesThumbs: useSeriesThumbs,
              requestScale: requestScale,
            );
            ar = image.aspectRatio;
            width = image.width;
            imageUrl = image.url;
          }

          final canPreview = _supportsEpisodePreview(item);

          return ValueListenableBuilder<String?>(
            valueListenable: _activePreviewKeyNotifier,
            builder: (context, activePreviewKey, _) {
              return ValueListenableBuilder<bool>(
                valueListenable: _previewReadyNotifier,
                builder: (context, previewReady, _) {
                  final showPreviewVideo = activePreviewKey == previewKey && previewReady;

                  void navigateToItem() => _openRowItem(row, item);

                  final String cardTitle;
                  final String? cardSubtitle;
                  final Widget? cardSubtitleWidget;

          if (item.type == 'Episode') {
            final s = item.parentIndexNumber;
            final e = item.indexNumber;
            final episodeInfo = switch ((s, e)) {
              (final season?, final episode?) => 'S$season:E$episode',
              _ => null,
            };
            cardTitle = item.seriesName ?? item.name;
            if (isRowsV2 && effectiveV2Focused) {
              cardSubtitle = null;
              final row2Text = episodeInfo != null
                  ? '$episodeInfo - ${item.name}'
                  : item.name;
              final row3Text = _v2MetadataLine(item);
              final isNeon = ThemeRegistry.active.id == ThemeRegistry.neonPulseId;
              final baseTextStyle =
                  Theme.of(context).textTheme.bodySmall ??
                  const TextStyle(fontSize: 12);
              final subtitleColor = isNeon
                  ? AppColorScheme.onSurface
                  : _vjodTheme
                  ? VjodTitleKind.series.textColor
                  : Theme.of(context).colorScheme.onSurface.withAlpha(180);
              final subtitleStyle = baseTextStyle.copyWith(
                color: subtitleColor,
                shadows: const [Shadow(blurRadius: 4, color: Colors.black54)],
              );

              cardSubtitleWidget = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    row2Text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: subtitleStyle,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    row3Text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: subtitleStyle,
                  ),
                ],
              );
            } else if (isRowsV2) {
              cardSubtitle = episodeInfo ?? item.name;
              cardSubtitleWidget = null;
            } else if (_vjodTheme && episodeInfo != null) {
              // The mock-up's Continue line: where it is and what's left.
              final left = _vjodMinutesLeft(item);
              cardSubtitle = left == null
                  ? '$episodeInfo · ${item.name}'
                  : '$episodeInfo · ${l10n.vjodMinutesLeft(left)}';
              cardSubtitleWidget = null;
            } else {
              // Classic cards never expand, so their one subtitle line carries
              // the episode name alongside the numbers.
              cardSubtitle = episodeInfo != null
                  ? '$episodeInfo - ${item.name}'
                  : item.name;
              cardSubtitleWidget = null;
            }
          } else if (isRowsV2 && item.type == 'Season') {
            cardTitle = item.seriesName ?? item.name;
            cardSubtitle = item.name;
            cardSubtitleWidget = null;
          } else {
            cardTitle = item.name;
            final showUserRatings = item.rawData['ShowUserRatings'] == true;
            final userRating = item.rawData['UserRating'] as String? ?? '';
            final because =
                item.rawData[HomeViewModel.forYouReasonKey] as String?;
            final vjodWhy = item.rawData[HomeViewModel.vjodWhyKey] as String?;
            if (_vjodTheme && vjodWhy != null && vjodWhy.isNotEmpty) {
              // VJOD says why a title is in its row.
              cardSubtitle = vjodWhy;
            } else if (_vjodTheme && because != null && because.isNotEmpty) {
              // The mock-up says why under a suggestion, not its year.
              cardSubtitle = l10n.seerrForYouBecause(because);
            } else if (_vjodTheme &&
                item.type == 'Movie' &&
                _vjodMinutesLeft(item) != null) {
              cardSubtitle = l10n.vjodMinutesLeft(_vjodMinutesLeft(item)!);
            } else if (showUserRatings && userRating.isNotEmpty) {
              cardSubtitle = userRating;
            } else {
              cardSubtitle = (showsV2Details &&
                      row.id != 'radarr_calendar' &&
                      row.id != 'sonarr_calendar' &&
                      row.id != 'merged_calendar')
                  ? _v2MetadataLine(item)
                  : item.subtitle;
            }
            cardSubtitleWidget = null;
          }

                  // Seerr genre cards print their name across the artwork,
                  // the way the Jellyfin genre row does.
                  final isSeerrGenreCard =
                      (_isSeerrFilterRow(row) && item.type == 'Genre') ||
                      item.rawData[HomeViewModel.top10SwitchFlag] == true;
                  final kind = _vjodTheme && !isSeerrGenreCard
                      ? VjodTitleKind.of(item)
                      : null;
                  final card = MediaCard(
                    animeMarkerItemId: isSeerrGenreCard ? null : item.id,
                    kind: kind,
                    gameArt: kind == VjodTitleKind.game
                        ? VjodGameArt(
                            game: item.rawData[HomeViewModel.iptvResumeKey] as Map,
                            wide: ar > 1,
                            lit: effectiveV2Focused && ar <= 1,
                          )
                        : null,
                    plankScale: plankScale,
                    title: cardTitle,
                    imageOverlays: isSeerrGenreCard
                        ? [Positioned.fill(child: SeerrGenreLabel(name: item.name))]
                        : _highlightOverlays(context, row, item, idx),
                    subtitle: cardSubtitle,
                    subtitleWidget: cardSubtitleWidget,
                    imageUrl: imageUrl,
                    width: width,
                    aspectRatio: ar,
                    // Safe to compare doubles here, since ar is assigned
                    // this same constant and audio and Seerr filter rows
                    // already get a different ratio.
                    isBanner: ar == kBannerAspectRatio,
                    isFavorite: item.isFavorite,
                    isPlayed: item.isPlayed,
                    unplayedCount: item.unplayedItemCount,
                    playedPercentage: item.playedPercentage,
                    watchedBehavior: watchedBehavior,
                    itemType: item.type,
                    seerrMediaType: showMediaTypeBadges ? item.seerrMediaType : null,
                    // My Requests already says where each one stands, with
                    // the progress, so a second tag would only repeat it.
                    seerrStatus: row.id == HomeViewModel.myRequestsRowId
                        ? null
                        : item.seerrStatus,
                    seerrRequestable:
                        item.rawData[HomeViewModel.forYouFlag] == true,
                    isProviderStream: item.isProviderStream,
                    providerTmdbId: _iptvTmdb(item),
                    providerSeries: item.seerrMediaType == 'tv',
                    isGenreFallback: (row.rowType == HomeRowType.genres && row.id == 'genres') &&
                        (() {
                          final primaryAr = item.rawData['PrimaryImageAspectRatio'] as num?;
                          return primaryAr == null || primaryAr >= 1.0;
                        })(),
                    focusColor: (row.rowType == HomeRowType.genres && row.id == 'genres')
                        ? ThemeRegistry.active.borders.focusBorder.color
                        : focusColor,
                    cardFocusExpansion: _isHomeRowsStyleV2() && !(isRowsV2 && keepsUpright)
                        ? false
                        : cardExpansion && !showPreviewVideo,
                    externalIsFocused: effectiveV2Focused,
                    suppressImageFocusBorder: showPreviewVideo,
                    suppressFocusGlow: suppressFocusGlow,
                    onHoverStart: () {
                      unawaited(
                        _revealAndScrollToPinnedInfo(fromMouseHover: true),
                      );
                      widget.onItemSelected(item);
                      if (isRowsV2) {
                        _v2Expansion.hoveredKey.value = previewKey;
                        if (!row.isAudio) {
                          _primeV2FocusedRatings(item);
                        }
                      }
                      if (!PlatformDetection.useMobileUi && canPreview) {
                        _schedulePreview(item, delay: _previewStartDelay, rowIndex: rowIndex);
                      } else {
                        _finishSharedPreview();
                      }
                    },
                    onHoverEnd: () {
                      if (isRowsV2) {
                        if (_v2Expansion.hoveredKey.value == previewKey) {
                          _v2Expansion.hoveredKey.value = null;
                        }
                        _finishSharedPreview();
                      } else {
                        _stopPreviewFor(item, rowIndex);
                      }
                    },
                    onLongPress: () => _onItemLongPress(item),
                    onTap: () {
                      // VJOD: a title the library lacks opens its page (with
                      // « IPTV · … » first); watching it straight away is in
                      // the long press.
                      if (isV2MobileTouch) {
                        if (_v2Expansion.tapToOpen(previewKey)) {
                          _finishSharedPreview(releaseResources: true);
                          navigateToItem();
                        } else {
                          widget.onItemSelected(item);
                          _primeV2FocusedRatings(item);
                        }
                        return;
                      }

                      if (isRowsV2) _v2Expansion.clearPointer();
                      _finishSharedPreview(releaseResources: true);
                      navigateToItem();
                    },
                  );

                  final previewWrappedCard = !canPreview
                      ? card
                      : _PreviewCardShell(
                          card: card,
                          width: width,
                          aspectRatio: ar,
                          showVideo: showPreviewVideo,
                          useMedia3: showPreviewVideo && _previewUsingMedia3,
                          controller: _previewController,
                          appleTvTextureId: showPreviewVideo && _previewUsingAppleTv
                              ? _appleTvPreviewPlayer?.textureId
                              : null,
                          isFocused: isFocused,
                          focusColor: focusColor,
                        );

                  if (isRowsV2) {
                    return ModernExpandingCard(
                      card: previewWrappedCard,
                      prefs: prefs,
                      details: effectiveV2Focused
                          ? SelectorBuilder<bool>(
                              listenable: _v2Expansion.listenable,
                              select: () => !keepsUpright || _v2Expansion.showsDetails(previewKey),
                              builder: (_, shown) => !shown
                                  ? const SizedBox.shrink()
                                  : _buildV2ExtendedSection(
                              item,
                              // Ratings are cached under the global item key,
                              // so look them up without the row index.
                              _previewKeyFor(item),
                              cardWidth: width,
                              detailsWidth: modernDetailsWidth(
                                controller: _rowHorizontalController(rowIndex),
                                index: idx,
                                itemCount: row.items.length,
                                itemExtent: firstCardWidth,
                                itemSpacing: itemSpacing,
                                focusedWidth: width,
                                maxWidth: v2ExtendedWidth,
                                leadingInset: _kHomeRowLabelInset,
                                trailingInset: _kHomeRowTrailingInset,
                              ),
                              // Au bout de la rangée, le résumé garde la
                              // largeur qu'il aurait sous une carte large.
                              minWidth: keepsUpright ? v2FocusedWidth : 0,
                              isAudioRow: row.isAudio,
                            ),
                            )
                          : null,
                    );
                  }

                  return previewWrappedCard;
                },
              );
            },
          );
            },
          );
        },
      ),
      ),
    );
  }

  /// [child] posé sur une tablette, dont le dessus est à [top] ; sans échelle,
  /// [child] seul.
  static Widget _onPlank({required double scale, required double top, required Widget child}) =>
      Stack(
        clipBehavior: Clip.none,
        children: [
          if (scale > 0)
            Positioned(
              key: const ValueKey('tablette'),
              left: 0,
              right: 0,
              top: top - VjodPlank.behind * scale,
              child: VjodPlank(scale: scale),
            ),
          // Une clé fixe : la rangée garde sa sélection quand la tablette arrive.
          KeyedSubtree(key: const ValueKey('rangee'), child: child),
        ],
      );

  Widget _buildV2ExtendedSection(
    AggregatedItem item,
    String itemKey, {
    required double cardWidth,
    required double detailsWidth,
    required double minWidth,
    required bool isAudioRow,
  }) {
    return ValueListenableBuilder<Map<String, Map<String, double>>>(
      valueListenable: _v2AdditionalRatingsNotifier,
      builder: (context, ratingsByKey, _) => ModernCardDetails(
        prefs: widget.prefs,
        cardWidth: cardWidth,
        detailsWidth: detailsWidth,
        minDetailsWidth: minWidth,
        overview: isAudioRow ? null : item.overview,
        communityRating: item.communityRating,
        criticRating: item.criticRating,
        personalRating: item.personalRating,
        additionalRatings: ratingsByKey[itemKey] ?? const {},
      ),
    );
  }

  static String _v2MetadataLine(AggregatedItem item) {
    final parts = <String>[];
    if (item.type == 'MusicAlbum' || item.type == 'Audio') {
      final artist = (item.albumArtist ?? '').trim().isNotEmpty
          ? item.albumArtist!.trim()
          : (item.albumArtists.isNotEmpty
              ? (item.albumArtists.first['Name'] as String?)?.trim()
              : (item.artists.isNotEmpty ? item.artists.first.trim() : ''));
      final year = item.productionYear;
      if (artist != null && artist.isNotEmpty) {
        if (year != null) {
          parts.add('$artist ($year)');
        } else {
          parts.add(artist);
        }
      } else if (year != null) {
        parts.add('$year');
      }
    } else {
      final year = item.productionYear;
      if (year != null) {
        parts.add('$year');
      }
    }
    final genreLabel = item.displayGenres.take(2).join(' • ');
    if (genreLabel.isNotEmpty) {
      parts.add(genreLabel);
    }

    final runtimeLabel = _formatRuntime(item.runtime);
    if (runtimeLabel.isNotEmpty) {
      parts.add(runtimeLabel);
    }

    return parts.join(' • ');
  }

  static String _formatRuntime(Duration? runtime) {
    if (runtime == null || runtime <= Duration.zero) {
      return '';
    }

    final totalMinutes = runtime.inMinutes;
    if (totalMinutes <= 0) {
      return '';
    }

    final hours = totalMinutes ~/ 60;
    final minutes = totalMinutes % 60;
    if (hours <= 0) {
      return '${minutes}m';
    }
    if (minutes == 0) {
      return '${hours}h';
    }
    return '${hours}h ${minutes}m';
  }

  /// Minutes left of something started, or null when it isn't.
  static int? _vjodMinutesLeft(AggregatedItem item) {
    final runtime = item.runtime;
    final position = item.playbackPosition;
    if (runtime == null || position == null || position <= Duration.zero) {
      return null;
    }
    final left = (runtime - position).inMinutes;
    return left > 0 ? left : null;
  }

  Future<void> _showTop10({required bool series}) async {
    // Said late, it would land over the film started meanwhile.
    if (await widget.viewModel.showTop10(series: series) ||
        !mounted ||
        !_isHomeRouteActive()) {
      return;
    }
    FloatingNotification.show(
      context,
      'Top 10',
      series
          ? vjodText(
              context,
              fr: 'Pas de Top 10 des séries pour le moment. Réessaie plus tard.',
              en: 'No Top 10 series right now. Try again later.',
              ru: 'Топ-10 сериалов сейчас недоступен. Попробуй позже.',
              zh: '暂时没有剧集十佳榜单，请稍后再试。',
            )
          : vjodText(
              context,
              fr: 'Pas de Top 10 des films pour le moment. Réessaie plus tard.',
              en: 'No Top 10 films right now. Try again later.',
              ru: 'Топ-10 фильмов сейчас недоступен. Попробуй позже.',
              zh: '暂时没有电影十佳榜单，请稍后再试。',
            ),
      null,
      icon: Icons.cloud_off_rounded,
    );
  }

  /// What the mock-up puts in a row's head: the Top 10's Films and Series.
  Widget? _vjodRowTrailing(int rowIndex) {
    final rows = widget.viewModel.homeRows;
    final row = rows.elementAtOrNull(rowIndex);
    if (!_isTop10WithSwitch(row)) return null;
    final l10n = AppLocalizations.of(context);
    final series = widget.viewModel.top10ShowsSeries;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        final key = event.logicalKey;
        if (key == LogicalKeyboardKey.arrowDown) {
          unawaited(
            rowIndex == 0
                ? _focusAdjacentRowItem(rows, -1, 1)
                : _focusAdjacentRowItem(rows, rowIndex - 1, 1),
          );
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowUp) {
          if (rowIndex == 0) {
            if (_isMediaBarIncluded()) {
              unawaited(_moveFocusFromRowsToMediaBar());
            } else {
              _navigateFromMediaBarToNavbar();
            }
          } else {
            unawaited(_focusAdjacentRowItem(rows, rowIndex, -1));
          }
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowLeft ||
            key == LogicalKeyboardKey.arrowRight) {
          final target = key == LogicalKeyboardKey.arrowRight ? 1 : 0;
          _top10SwitchFocus[target].requestFocus();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: VjodSegmented(
        scale: _vjodRowScale,
        options: [l10n.vjodTabMovies, l10n.vjodTabSeries],
        selected: series ? 1 : 0,
        focusNodes: _top10SwitchFocus,
        onSelect: (i) => unawaited(_showTop10(series: i == 1)),
      ),
    );
  }

  Widget _buildTitledRow({
    Key? key,
    required String title,
    String? subtitle,
    required int rowIndex,
    required bool hasItems,
    required double height,
    required Widget child,
  }) {
    final isRowsV2 = _isHomeRowsStyleV2();
    final showHeaderControls =
        hasItems && PlatformDetection.useDesktopUi && !PlatformDetection.isTV;
    if (_vjodTheme) {
      return RepaintBoundary(
        child: Column(
          key: key,
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: _vjodRowHeaderPadding,
              child: VjodRowHeader(
                title: title,
                subtitle: subtitle,
                scale: _vjodRowScale,
                trailing: _vjodRowTrailing(rowIndex),
              ),
            ),
            child,
          ],
        ),
      );
    }
    return RepaintBoundary(
      child: SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        clipBehavior: Clip.none,
        child: Column(
          key: key,
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              _kHomeRowLabelInset,
              isRowsV2 ? 6 : 16,
              8,
              isRowsV2 ? 1 : 8,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          color: AppColorScheme.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (subtitle != null && subtitle.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: AppColorScheme.onSurface.withValues(
                              alpha: 0.5,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (showHeaderControls) ...[
                  Focus(
                    canRequestFocus: false,
                    skipTraversal: true,
                    descendantsAreFocusable: false,
                    child: IconButton(
                      icon: const Icon(Icons.chevron_left),
                      onPressed: () => _scrollHomeRowHorizontal(rowIndex, -480),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                  Focus(
                    canRequestFocus: false,
                    skipTraversal: true,
                    descendantsAreFocusable: false,
                    child: IconButton(
                      icon: const Icon(Icons.chevron_right),
                      onPressed: () => _scrollHomeRowHorizontal(rowIndex, 480),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ],
              ],
            ),
          ),
          child,
        ],
      ),
      ),
    );
  }

  static IconData _iconForCollectionType(String collectionType) {
    return switch (collectionType) {
      'movies' => Icons.movie,
      'tvshows' => Icons.tv,
      'music' => Icons.music_note,
      'books' => Icons.book,
      'photos' => Icons.photo,
      'homevideos' => Icons.videocam,
      'livetv' => Icons.live_tv,
      'playlists' => Icons.playlist_play,
      'boxsets' => Icons.collections_bookmark,
      _ => Icons.folder_rounded,
    };
  }

  static bool _isSeerrFilterRow(HomeRow row) =>
      row.id == 'seerr_shortcuts' ||
      row.id == 'seerr_movie_genres' ||
      row.id == 'seerr_series_genres' ||
      row.id == 'seerr_studios' ||
      row.id == 'seerr_networks';

  /// Rows whose artwork is a wide logo rather than cover art. The modern style
  /// draws every card portrait, which crops those, so these rows stay on the
  /// classic layout whichever style is picked.
  static bool _isWideArtworkRow(HomeRow row) =>
      _isSeerrFilterRow(row) ||
      (row.rowType == HomeRowType.studios && row.id == 'studios');

  static bool _isRowModern(HomeRow row, UserPreferences prefs) {
    if (prefs.get(UserPreferences.homeRowsStyle) != HomeRowsStyle.v2) {
      return false;
    }
    if (_isWideArtworkRow(row)) {
      return false;
    }
    return true;
  }

  static bool _isModernMyMediaStatic(HomeRow row, UserPreferences prefs) {
    return _isRowModern(row, prefs) &&
        (row.rowType == HomeRowType.libraryTiles ||
            row.rowType == HomeRowType.libraryTilesSmall) &&
        !prefs.get(UserPreferences.modernCardsOnMyMediaRow);
  }

  static String? _seerrTmdbImageUrl(String? path, int width) {
    if (path == null || path.isEmpty) return null;
    if (path.startsWith('http')) return path;
    return 'https://image.tmdb.org/t/p/w$width$path';
  }

  static String? _seerrThumbUrl(AggregatedItem item) => seerrThumbUrl(
        type: item.seerrMediaType,
        tmdbId: item.tmdbId ?? (int.tryParse(item.id) != null ? item.id : null),
        imdbId: item.imdbId,
      );

  static void _navigateToSeerrItem(
    BuildContext context,
    AggregatedItem item, {
    VoidCallback? onForYouRequested,
    Future<void> Function()? onNotInterested,
    VoidCallback? onEditTaste,
  }) {
    // VJOD: a press always opens the title's page (« Pour vous » included);
    // its quick choices moved to the long press, see _seerrLongPress.
    if (item.rawData[HomeViewModel.forYouFlag] == true) {
      _openSeerrMediaPage(context, item);
      return;
    }
    final shortcut = SeerrShortcut.fromName(
      item.rawData['SeerrShortcut'] as String?,
    );
    if (shortcut != null) {
      shortcut.open(context);
      return;
    }
    final filterType = item.rawData['FilterType'] as String?;
    if (filterType != null) {
      final mediaType = item.rawData['MediaType'] as String? ?? 'movie';
      final filterName = item.rawData['FilterName'] as String? ?? item.name;
      final uri = Uri(
        path: Destinations.seerrBrowse,
        queryParameters: {
          'filterId': item.id,
          'filterName': filterName,
          'mediaType': mediaType,
          'filterType': filterType,
        },
      );
      context.push(uri.toString());
    } else {
      _openSeerrMediaPage(context, item);
    }
  }

  /// Opens the taste questionnaire and rebuilds the suggestions once saved.
  Future<void> _openTasteQuestionnaire() async {
    if (!mounted) return;
    final saved = await openTasteQuestionnaire(context);
    if (!saved || !mounted) return;
    final l10n = AppLocalizations.of(context);
    FloatingNotification.show(
      context,
      l10n.tasteSaved,
      l10n.tasteSavedBody,
      null,
      icon: Icons.tune_rounded,
    );
    await widget.viewModel.refreshAfterTasteChange();
  }

  Future<void> _openTasteCheckIn() async {
    if (!mounted) return;
    final saved = await openTasteCheckIn(context);
    if (!saved || !mounted) return;
    final l10n = AppLocalizations.of(context);
    FloatingNotification.show(
      context,
      l10n.tasteSaved,
      l10n.tasteSavedBody,
      null,
      icon: Icons.tune_rounded,
    );
    await widget.viewModel.refreshAfterTasteChange();
  }

  /// The first time, the questionnaire opens by itself; after that a quiet
  /// reminder offers it.
  void _promptTaste({required bool firstTime}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (firstTime) {
        _openTasteQuestionnaire();
        return;
      }
      final l10n = AppLocalizations.of(context);
      FloatingNotification.show(
        context,
        l10n.tasteReminderTitle,
        l10n.tasteReminderBody,
        _openTasteCheckIn,
        icon: Icons.event_repeat_rounded,
      );
    });
  }

  /// Says which requested titles came into the library since the last look.
  void _announceReadyRequests(List<String> titles) {
    if (titles.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      FloatingNotification.show(
        context,
        l10n.requestReadyTitle,
        titles.length == 1
            ? l10n.requestReadyBody(titles.first)
            : l10n.requestReadyBodyMany(titles.length),
        null,
        icon: Icons.check_circle_outline_rounded,
      );
    });
  }

  /// The badge a My Requests card wears: where the request stands.
  static Widget? _myRequestPill(AppLocalizations l10n, AggregatedItem item) {
    final name = item.rawData[HomeViewModel.myRequestStateKey] as String?;
    final state = MyRequestState.values.asNameMap()[name];
    if (state == null) return null;
    final progress =
        (item.rawData[HomeViewModel.myRequestProgressKey] as num?)?.toDouble();
    return switch (state) {
      MyRequestState.ready => CardHighlightPill(
        label: l10n.requestStateReady,
        icon: Icons.play_arrow_rounded,
        color: const Color(0xFF2E7D32),
      ),
      MyRequestState.downloading => CardHighlightPill(
        label: progress == null
            ? l10n.requestStateDownloadingShort
            : l10n.requestStateDownloading((progress * 100).round()),
        icon: Icons.downloading_rounded,
        progress: progress,
      ),
      MyRequestState.approved => CardHighlightPill(
        label: l10n.requestStateApproved,
        icon: Icons.schedule_rounded,
        color: const Color(0xE6303036),
      ),
      MyRequestState.pending => CardHighlightPill(
        label: l10n.requestStatePending,
        icon: Icons.hourglass_empty_rounded,
        color: const Color(0xE6303036),
      ),
      MyRequestState.failed => CardHighlightPill(
        label: l10n.requestStateFailed,
        icon: Icons.error_outline_rounded,
        color: const Color(0xFFC62828),
      ),
      MyRequestState.declined => CardHighlightPill(
        label: l10n.requestStateDeclined,
        icon: Icons.block_rounded,
        color: const Color(0xFFC62828),
      ),
    };
  }

  /// Surprise cards skip the details page and start straight away.
  static void _playSurprise(BuildContext context, AggregatedItem item) {
    context.push(
      Destinations.item(item.id, serverId: item.serverId, autoPlay: true),
    );
  }

  /// The streaming-style marks a card can carry: its rank in the Top 10,
  /// a Play pill on Surprise cards, or New on something just added.
  static List<Widget> _highlightOverlays(
    BuildContext context,
    HomeRow row,
    AggregatedItem item,
    int index,
  ) {
    final l10n = AppLocalizations.of(context);
    return [
      if (row.id == HomeViewModel.myRequestsRowId)
        ?_myRequestPill(l10n, item)
      else if (row.id == HomeViewModel.sagaRowId)
        CardHighlightPill(
          label: l10n.sagaNextBadge,
          icon: Icons.skip_next_rounded,
        )
      else if (row.id == HomeViewModel.gemsRowId)
        CardHighlightPill(
          label: l10n.gemBadge,
          icon: Icons.diamond_outlined,
        )
      else if (HomeViewModel.isTop10Row(row))
        // The films-or-series switch, when it leads the row, has no rank.
        if (item.rawData[HomeViewModel.top10SwitchFlag] != true)
          RankNumberOverlay(
            rank: row.items.firstOrNull?.rawData[HomeViewModel.top10SwitchFlag] ==
                    true
                ? index
                : index + 1,
          )
      else if (row.id == HomeViewModel.surpriseRowId)
        CardHighlightPill(
          label: l10n.surprisePlayNow,
          icon: Icons.play_arrow_rounded,
        )
      else if (item.serverId != 'seerr' && isFreshlyAdded(item))
        CardHighlightPill(label: l10n.cardNewBadge),
    ];
  }

  /// A title the library lacks (not a shortcut or a filter tile).
  static bool _isSeerrTitle(AggregatedItem item) =>
      item.serverId == 'seerr' &&
      item.rawData['SeerrShortcut'] == null &&
      item.rawData['FilterType'] == null &&
      item.rawData[HomeViewModel.iptvResumeKey] == null &&
      item.rawData[HomeViewModel.replayKey] == null &&
      item.rawData[HomeViewModel.tvNowKey] == null;

  /// Long press on a title the library lacks: « Voir la fiche » first, then
  /// watching it now at the IPTV provider and asking for it (the « Pour
  /// vous » choices too on those cards). Library titles keep their menu.
  void _onItemLongPress(AggregatedItem item) {
    if (item.rawData[HomeViewModel.replayKey] is Map) {
      unawaited(_replayLongPress(context, item));
      return;
    }
    if (!_isSeerrTitle(item)) {
      showContextMenu(context, item, onChanged: () => setState(() {}));
      return;
    }
    final forYou = item.rawData[HomeViewModel.forYouFlag] == true;
    showSeerrForYouSheet(
      context: context,
      item: item,
      because: forYou ? item.rawData[HomeViewModel.forYouReasonKey] as String? : null,
      openDetails: () => _openSeerrMediaPage(context, item),
      detailsFirst: true,
      onRequested: forYou ? () => widget.viewModel.removeFromForYouRow(item) : null,
      onNotInterested: forYou ? () => widget.viewModel.markNotInterested(item) : null,
      onEditTaste: forYou ? _openTasteQuestionnaire : null,
    );
  }

  static void _openSeerrMediaPage(BuildContext context, AggregatedItem item) {
    final mediaType = item.type == 'Series' || item.type == 'tv'
        ? 'tv'
        : 'movie';
    // External rows key their items by IMDb id where they have one, which
    // Seerr can only resolve by searching, and a search can land on the
    // wrong title. The TMDB id these items also carry names exactly one.
    final tmdbId = item.tmdbId;
    context.push(
      Destinations.seerrMedia(
        tmdbId != null && tmdbId.isNotEmpty ? tmdbId : item.id,
        mediaType: mediaType,
        title: item.name,
        because: item.rawData[HomeViewModel.forYouReasonKey] as String?,
      ),
    );
  }

  static void _navigateToLibrary(BuildContext context, AggregatedItem item) {
    // Game libraries route to the EmulatorJS browser, everything else by its
    // collection type. Shared with the sidebar, toolbar and bottom nav.
    context.push(libraryRoute(
      item.id,
      item.rawData['CollectionType'] as String?,
      item.name,
      serverId: item.serverId,
    ));
  }

  static String? _resolveImageUrl(
    AggregatedItem item,
    ImageApi imageApi,
    double height,
    bool useSeriesThumbs,
    double requestScale,
  ) {
    final maxH = artworkRequestWidth(height, requestScale, ArtworkShape.poster);
    if (useSeriesThumbs && item.type == 'Episode') {
      final sId = item.seriesId ?? item.parentPrimaryImageItemId;
      final sTag = item.seriesPrimaryImageTag ?? item.parentPrimaryImageTag;
      if (sId != null) {
        return imageApi.getPrimaryImageUrl(sId, maxHeight: maxH, tag: sTag);
      }
    }
    return _resolvePrimaryImageUrl(item, imageApi, maxHeight: maxH);
  }

  static String? _resolvePrimaryImageUrl(
    AggregatedItem item,
    ImageApi imageApi, {
    int? maxHeight,
    int? maxWidth,
  }) {
    String? primary(String? id, String? tag) {
      if (id == null || tag == null) return null;
      return imageApi.getPrimaryImageUrl(
        id,
        maxHeight: maxHeight,
        maxWidth: maxWidth,
        tag: tag,
      );
    }

    if (item.type == 'Genre' || item.type == 'MusicGenre') {
      final primaryAr = item.rawData['PrimaryImageAspectRatio'] as num?;
      if (primaryAr == null || primaryAr >= 1.0) {
        final repUrl = primary(item.primaryImageItemId, item.primaryImageTagField);
        if (repUrl != null) return repUrl;
      }
    }

    return primary(item.id, item.primaryImageTag) ??
        primary(item.primaryImageItemId, item.primaryImageTagField) ??
        primary(item.parentPrimaryImageItemId, item.parentPrimaryImageTag);
  }

  static String? _resolveLandscapeImageUrl(
    AggregatedItem item,
    ImageApi imageApi,
    double height,
    double requestScale,
  ) {
    final maxW = artworkRequestWidth(
      height * 16 / 9,
      requestScale,
      ArtworkShape.landscape,
    );
    if (item.backdropImageTags.isNotEmpty) {
      return imageApi.getBackdropImageUrl(
        item.id,
        maxWidth: maxW,
        tag: item.backdropImageTags.first,
      );
    }
    if (item.type != 'Video' && item.type != 'MusicVideo') {
      final parentId = item.parentBackdropItemId;
      final parentTags = item.parentBackdropImageTags;
      if (parentId != null && parentTags.isNotEmpty) {
        return imageApi.getBackdropImageUrl(
          parentId,
          maxWidth: maxW,
          tag: parentTags.first,
        );
      }
    }
    return _resolvePrimaryImageUrl(item, imageApi, maxWidth: maxW);
  }

  /// Whether a stored path already points at artwork. External rows hold either
  /// a TMDB path or a full URL, and both mean there is nothing to look up.
  static bool _hasSeerrBackdrop(String? path) =>
      path != null && (path.startsWith('/') || path.startsWith('http'));

  void _fetchBackdropIfNeeded(AggregatedItem item) async {
    if (item.serverId != 'seerr') return;
    if (_hasSeerrBackdrop(item.rawData['BackdropPath'] as String?)) return;
    if (_dynamicBackdrops.containsKey(item.id)) return;
    if (!_fetchingBackdrops.add(item.id)) return;

    try {
      final repo = await GetIt.instance.getAsync<SeerrRepository>();
      await repo.ensureInitialized();

      final title = item.rawData['Name'] as String?;
      final searchPage = await repo.search(title != null && title.isNotEmpty ? title : item.id);
      if (searchPage.results.isNotEmpty) {
        final year = item.rawData['ProductionYear'] as int?;
        var matchedItem = searchPage.results.first;
        if (year != null) {
          for (final result in searchPage.results) {
            final resultYearStr = result.releaseDate ?? result.firstAirDate;
            if (resultYearStr != null && resultYearStr.length >= 4) {
              final resultYear = int.tryParse(resultYearStr.substring(0, 4));
              if (resultYear == year) {
                matchedItem = result;
                break;
              }
            }
          }
        }
        if (matchedItem.backdropPath != null && matchedItem.backdropPath!.isNotEmpty) {
          if (mounted) {
            setState(() {
              _dynamicBackdrops[item.id] = matchedItem.backdropPath!;
            });
          }
        }
      }
    } catch (e) {
      debugPrint('[HomeScreen] Failed to fetch backdrop for ${item.id}: $e');
    } finally {
      _fetchingBackdrops.remove(item.id);
    }
  }

  String? _resolveV2FocusedImageUrl(
    AggregatedItem item,
    ImageApi imageApi,
    double height,
    bool useSeriesThumbs,
    double requestScale, {
    bool isPrefetch = false,
  }) {
    if (item.type == 'Genre' || item.type == 'MusicGenre') {
      final parentBackdropItemId = item.parentBackdropItemId;
      final parentBackdropTags = item.parentBackdropImageTags;
      final maxW = artworkRequestWidth(
        height * 16 / 9,
        requestScale,
        ArtworkShape.landscape,
      );
      if (parentBackdropItemId != null && parentBackdropTags.isNotEmpty) {
        return imageApi.getBackdropImageUrl(
          parentBackdropItemId,
          maxWidth: maxW,
          tag: parentBackdropTags.first,
        );
      }
    }

    if (item.serverId == 'seerr') {
      final thumb = _seerrThumbUrl(item);
      if (thumb != null) return thumb;
      if (!isPrefetch) {
        _fetchBackdropIfNeeded(item);
      }
      final dynamicBackdrop = _dynamicBackdrops[item.id];
      if (dynamicBackdrop != null) {
        return _seerrTmdbImageUrl(dynamicBackdrop, 1280);
      }
      final backdrop = item.rawData['BackdropPath'] as String?;
      if (_hasSeerrBackdrop(backdrop)) {
        return _seerrTmdbImageUrl(backdrop, 1280);
      }
      return _seerrTmdbImageUrl(item.rawData['PosterPath'] as String?, 300);
    }
    final maxW = artworkRequestWidth(
      height * 16 / 9,
      requestScale,
      ArtworkShape.landscape,
    );
    final maxH = artworkRequestWidth(height, requestScale, ArtworkShape.poster);
    if (!useSeriesThumbs) {
      if (item.type == 'Episode') {
        final episodePrimary = _resolvePrimaryImageUrl(
          item,
          imageApi,
          maxHeight: maxH,
          maxWidth: maxW,
        );
        if (episodePrimary != null) {
          return episodePrimary;
        }
      }
    }
    final itemThumbTag = _tagForType(item, 'Thumb');
    if (itemThumbTag != null) {
      return imageApi.getThumbImageUrl(
        item.id,
        maxWidth: maxW,
        tag: itemThumbTag,
      );
    }

    final parentThumbItemId = item.rawData['ParentThumbItemId']?.toString();
    final parentThumbTag = item.rawData['ParentThumbImageTag'] as String?;
    if (parentThumbItemId != null && parentThumbTag != null) {
      return imageApi.getThumbImageUrl(
        parentThumbItemId,
        maxWidth: maxW,
        tag: parentThumbTag,
      );
    }

    if (item.backdropImageTags.isNotEmpty) {
      return imageApi.getBackdropImageUrl(
        item.id,
        maxWidth: maxW,
        tag: item.backdropImageTags.first,
      );
    }

    final parentBackdropItemId = item.parentBackdropItemId;
    final parentBackdropTags = item.parentBackdropImageTags;
    if (parentBackdropItemId != null && parentBackdropTags.isNotEmpty) {
      return imageApi.getBackdropImageUrl(
        parentBackdropItemId,
        maxWidth: maxW,
        tag: parentBackdropTags.first,
      );
    }

    return _resolvePrimaryImageUrl(
      item,
      imageApi,
      maxHeight: maxH,
      maxWidth: maxW,
    );
  }

  static ImageType _homeRowImageTypeForRow(HomeRow row, UserPreferences prefs) {
    if (row.isAudio) {
      return ImageType.poster;
    }
    if (_isSeerrFilterRow(row)) {
      return ImageType.thumb;
    }
    // The mock-up: what to continue in wide stills, everything else in
    // posters, whatever the per-row settings say.
    if (_vjodTheme) {
      // The rows looked at to pick something back up (what to resume, the
      // requests that came in) are wide, so they stand apart from the
      // posters of the rows that suggest.
      return row.id == 'resume' ||
              row.id == 'nextUp' ||
              row.id == HomeViewModel.myRequestsRowId
          ? ImageType.thumb
          : ImageType.poster;
    }
    if (row.rowType == HomeRowType.latestMedia && _isLatestMusicRow(row)) {
      return ImageType.poster;
    }

    if (prefs.get(UserPreferences.homeRowsUniversalOverride)) {
      return prefs.get(UserPreferences.homeRowsUniversalImageType);
    }

    final sectionType = _sectionTypeForRow(row, prefs);
    if (sectionType == null) {
      return ImageType.poster;
    }
    return prefs.get(UserPreferences.homeRowImageType(sectionType));
  }

  static HomeSectionType? _sectionTypeForRow(HomeRow row, UserPreferences prefs) =>
      HomeViewModel.sectionConfigForRow(row, prefs.homeSectionsConfig)?.type;

  static bool _isLatestMusicRow(HomeRow row) {
    if (row.rowType != HomeRowType.latestMedia || row.items.isEmpty) {
      return false;
    }
    return row.items.every(
      (item) =>
          item.type == 'Audio' ||
          item.type == 'MusicAlbum' ||
          item.type == 'MusicArtist',
    );
  }

  /// The image an unfocused card in [row] paints for [item], with the width
  /// it paints it at. The item builder and the row prefetch both read this,
  /// so the prefetch always warms the entry the card looks up.
  ({String? url, double width, double aspectRatio}) _unfocusedCardImage(
    HomeRow row,
    AggregatedItem item, {
    required UserPreferences prefs,
    required PosterSize posterSize,
    required bool useSeriesThumbs,
    required double requestScale,
  }) {
    final imageApi = widget.viewModel.imageApiForServer(item.serverId);
    final isRowsV2 = _isRowModern(row, prefs);
    final isModernMyMediaStatic = _isModernMyMediaStatic(row, prefs);
    final rowImageType = _isSeerrFilterRow(row)
        ? ImageType.thumb
        : (isRowsV2
              ? (isModernMyMediaStatic ? ImageType.thumb : ImageType.poster)
              : _homeRowImageTypeForRow(row, prefs));
    final platformScale = _rowPlatformScale(row, _desktopUiScaleFactor());
    final isMyMediaRow = row.rowType == HomeRowType.libraryTiles;
    if (isRowsV2 && !isModernMyMediaStatic) {
      final v2ImageHeight =
          modernImageHeight(posterSize, platformScale);
      final aspect = row.isAudio ? 1.0 : 2 / 3;
      final url = _cachedRowImageUrl(
        item,
        imageApi,
        v2ImageHeight,
        ImageType.poster,
        item.type == 'Episode' ? true : useSeriesThumbs,
        requestScale,
        isMyMediaRow: isMyMediaRow,
      );
      return (url: url, width: v2ImageHeight * aspect, aspectRatio: aspect);
    }
    final ar = _aspectRatioForRowItem(item, row, rowImageType);
    final height =
        (ar > 1
            ? posterSize.landscapeHeight.toDouble()
            : posterSize.portraitHeight.toDouble()) *
        platformScale;
    final url = _cachedRowImageUrl(
      item,
      imageApi,
      height,
      rowImageType,
      useSeriesThumbs,
      requestScale,
      isMyMediaRow: isMyMediaRow,
    );
    return (url: url, width: height * ar, aspectRatio: ar);
  }

  void _scheduleRowPrefetch() {
    if (!mounted || _isBackgrounded) return;
    _loadSectionsNearViewport();
    _rowPrefetchDebounce?.cancel();
    _rowPrefetchDebounce = Timer(_rowPrefetchDelay, _runRowPrefetch);
  }

  /// Loads the deferred sections of the rows from a screen above the viewport
  /// to two screens below it. Not debounced, so a held key or a fling keeps
  /// loading ahead instead of waiting for the list to stop.
  void _loadSectionsNearViewport() {
    final viewModel = widget.viewModel;
    if (!viewModel.hasDeferredSections || !_scrollController.hasClients) {
      return;
    }
    final position = _scrollController.position;
    final from = position.pixels - position.viewportDimension;
    final to = position.pixels + 2 * position.viewportDimension;
    final rows = viewModel.homeRows;
    final tops = _rowTopOffsets;
    final extents = _rowExtents;
    viewModel.loadSectionsNear([
      for (var i = 0; i < rows.length && i < tops.length; i++)
        if (tops[i] < to && tops[i] + extents[i] > from) rows[i],
    ]);
  }

  void _runRowPrefetch() {
    _rowPrefetchDebounce = null;
    if (!mounted) return;
    final prefs = widget.prefs;
    final connectivity = GetIt.instance.isRegistered<ConnectivityService>()
        ? GetIt.instance<ConnectivityService>()
        : null;
    final budget = rowPrefetchBudget(
      tier: prefs.resolveDevicePerformanceTier(),
      canReachServer: connectivity?.canReachServer ?? true,
      isBackgrounded: _isBackgrounded,
      cellularOnly: connectivity?.isCellularOnly ?? false,
    );
    if (budget == null) return;

    final rows = widget.viewModel.homeRows;
    if (rows.isEmpty) return;
    final posterSize = _homePosterSize();
    final useSeriesThumbs = prefs.get(UserPreferences.seriesThumbnailsEnabled);
    final requestScale = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0);
    final viewportWidth = MediaQuery.sizeOf(context).width;

    bool isMediaRow(HomeRow row) =>
        !row.isLoading &&
        row.items.isNotEmpty &&
        row.rowType != HomeRowType.liveTv &&
        row.rowType != HomeRowType.libraryTilesSmall;

    ({String? url, double width, double aspectRatio}) imageOf(
      HomeRow row,
      AggregatedItem item,
    ) => _unfocusedCardImage(
      row,
      item,
      prefs: prefs,
      posterSize: posterSize,
      useSeriesThumbs: useSeriesThumbs,
      requestScale: requestScale,
    );

    final targets = homeRowPrefetchTargets(
      rowCount: rows.length,
      fromRow: _activeFocusedRowIndex ?? 0,
      rowsAhead: budget.rowsAhead,
      visibleCards: (index) => visibleCardsFor(
        viewportWidth: viewportWidth,
        cardWidth: imageOf(rows[index], rows[index].items.first).width,
        spacing: _rowPrefetchCardSpacing,
      ),
      extraCards: budget.extraCards,
      isRowReady: (index) => isMediaRow(rows[index]),
      itemCount: (index) => rows[index].items.length,
    );
    if (_rowPrefetchedUrls.length > 800) _rowPrefetchedUrls.clear();

    for (final target in targets) {
      final row = rows[target.row];
      for (final item in row.items.take(target.count)) {
        final image = imageOf(row, item);
        final url = image.url;
        if (url == null || !_rowPrefetchedUrls.add(url)) continue;
        if (_rowPrefetchInFlight >= _rowPrefetchMaxInFlight) return;
        _rowPrefetchInFlight++;
        unawaited(
          ArtworkDecode.precache(
            context,
            url,
            // La même largeur que sur la carte : le cadre d'un film rentre
            // son affiche.
            layoutWidth: _vjodTheme &&
                    image.aspectRatio < 1 &&
                    VjodTitleKind.of(item) == VjodTitleKind.film
                ? image.width - 2 * MediaCard.frameInset
                : image.width,
            maxWidth: MediaCard.decodeMaxWidthFor(image.aspectRatio),
            priority: ImageFetchPriority.low,
          ).whenComplete(() => _rowPrefetchInFlight--).catchError((_) {
            _rowPrefetchedUrls.remove(url);
          }),
        );
      }
    }
  }

  /// What keeps a card's element across a page append. Server and id
  /// together, since a multi-server home can list the same id twice.
  static Object _rowItemIdentity(AggregatedItem item, int index) =>
      '${item.serverId}|${item.id}';

  static double _aspectRatioForRowItem(
    AggregatedItem item,
    HomeRow row,
    ImageType imageType,
  ) {
    if (row.isAudio) {
      return 1.0;
    }
    if (row.rowType == HomeRowType.liveTvFavorites) {
      return 1.0;
    }
    if (_isSeerrFilterRow(row)) {
      return 16 / 9;
    }
    double thumbAspectRatio() {
      return switch (item.type) {
        'MusicAlbum' || 'MusicArtist' || 'Audio' || 'Playlist' || 'Person' => 1,
        _ => 16 / 9,
      };
    }

    return switch (imageType) {
      ImageType.thumb => thumbAspectRatio(),
      ImageType.banner => kBannerAspectRatio,
      ImageType.poster => switch (item.type) {
        'MusicAlbum' ||
        'MusicArtist' ||
        'Audio' ||
        'Playlist' ||
        'Person' => 1.0,
        'Studio' || 'Network' => 16 / 9,
        _ => 2 / 3,
      },
    };
  }

  static String? _resolveRowImageUrl(
    AggregatedItem item,
    ImageApi imageApi,
    double height,
    ImageType imageType,
    bool useSeriesThumbs,
    double requestScale, {
    bool isMyMediaRow = false,
  }) {
    if (imageType == ImageType.poster && isMyMediaRow) {
      final primaryAr = item.rawData['PrimaryImageAspectRatio'] as num?;
      if (primaryAr != null && primaryAr >= 1.0) {
        return null;
      }
    }

    if (item.type == 'Studio' || item.type == 'Network') {
      final primaryUrl = _resolvePrimaryImageUrl(
        item,
        imageApi,
        maxHeight: artworkRequestWidth(
          height,
          requestScale,
          ArtworkShape.poster,
        ),
        maxWidth: artworkRequestWidth(
          height * 16 / 9,
          requestScale,
          ArtworkShape.landscape,
        ),
      );
      if (primaryUrl != null) return primaryUrl;
    }

    if (item.serverId == 'seerr') {
      final backdrop = _seerrTmdbImageUrl(
        item.rawData['BackdropPath'] as String?,
        1280,
      );
      final poster = _seerrTmdbImageUrl(
        item.rawData['PosterPath'] as String?,
        300,
      );
      if (imageType == ImageType.thumb) {
        return _seerrThumbUrl(item) ?? backdrop ?? poster;
      }
      if (imageType == ImageType.banner) return backdrop ?? poster;
      return poster ?? backdrop;
    }

    if (Destinations.isLiveTvChannelType(item.type)) {
      final logoTag = item.logoImageTag;
      if (logoTag != null) {
        return imageApi.getLogoImageUrl(
          item.id,
          maxWidth: artworkRequestWidth(
            height,
            requestScale,
            ArtworkShape.poster,
          ),
          tag: logoTag,
        );
      }
    }

    final itemThumbTag = _tagForType(item, 'Thumb');
    final itemBannerTag = _tagForType(item, 'Banner');
    final parentThumbItemId = item.rawData['ParentThumbItemId']?.toString();
    final parentThumbTag = item.rawData['ParentThumbImageTag'] as String?;

    // Episodes have no poster of their own, so a poster row falls back to the
    // series poster even when the series-thumb preference is off.
    if (item.type == 'Episode' &&
        (useSeriesThumbs || imageType == ImageType.poster)) {
      final seriesImage = _resolveSeriesImageForRowType(
        item,
        imageApi,
        height,
        imageType,
        requestScale,
      );
      if (seriesImage != null) {
        return seriesImage;
      }
    }

    if (imageType == ImageType.banner) {
      // Ask for the banner ratio. At 16/9 the artwork comes back about three
      // times too narrow for the card and has to be upscaled.
      final maxW = artworkRequestWidth(
        height * kBannerAspectRatio,
        requestScale,
        ArtworkShape.landscape,
      );
      if (isMyMediaRow) {
        final myMediaPrimary = _resolvePrimaryImageUrl(
          item,
          imageApi,
          maxWidth: maxW,
        );
        if (myMediaPrimary != null) {
          return myMediaPrimary;
        }
      }
      if (itemBannerTag != null) {
        return imageApi.getBannerImageUrl(
          item.id,
          maxWidth: maxW,
          tag: itemBannerTag,
        );
      }
      if (itemThumbTag != null) {
        return imageApi.getThumbImageUrl(
          item.id,
          maxWidth: maxW,
          tag: itemThumbTag,
        );
      }
      if (item.backdropImageTags.isNotEmpty) {
        return imageApi.getBackdropImageUrl(
          item.id,
          maxWidth: maxW,
          tag: item.backdropImageTags.first,
        );
      }
      return _resolveImageUrl(
        item,
        imageApi,
        height,
        useSeriesThumbs,
        requestScale,
      );
    }

    if (imageType == ImageType.thumb) {
      final maxW = artworkRequestWidth(
        height * 16 / 9,
        requestScale,
        ArtworkShape.landscape,
      );
      final maxH = artworkRequestWidth(
        height,
        requestScale,
        ArtworkShape.poster,
      );
      if (!useSeriesThumbs ||
          item.type == 'Video' ||
          item.type == 'MusicVideo') {
        if (item.type == 'Episode' ||
            item.type == 'Video' ||
            item.type == 'MusicVideo') {
          final videoPrimary = _resolvePrimaryImageUrl(
            item,
            imageApi,
            maxHeight: maxH,
            maxWidth: maxW,
          );
          if (videoPrimary != null) {
            return videoPrimary;
          }
        }
      }
      if (itemThumbTag != null) {
        return imageApi.getThumbImageUrl(
          item.id,
          maxWidth: maxW,
          tag: itemThumbTag,
        );
      }
      if (item.backdropImageTags.isNotEmpty) {
        return imageApi.getBackdropImageUrl(
          item.id,
          maxWidth: maxW,
          tag: item.backdropImageTags.first,
        );
      }
      if (useSeriesThumbs || item.type != 'Episode') {
        if (parentThumbItemId != null && parentThumbTag != null) {
          return imageApi.getThumbImageUrl(
            parentThumbItemId,
            maxWidth: maxW,
            tag: parentThumbTag,
          );
        }
        if (item.parentBackdropItemId != null &&
            item.parentBackdropImageTags.isNotEmpty) {
          return imageApi.getBackdropImageUrl(
            item.parentBackdropItemId!,
            maxWidth: maxW,
            tag: item.parentBackdropImageTags.first,
          );
        }
      }
      return _resolveLandscapeImageUrl(item, imageApi, height, requestScale);
    }

    return _resolveImageUrl(
      item,
      imageApi,
      height,
      useSeriesThumbs,
      requestScale,
    );
  }

  static String? _resolveSeriesImageForRowType(
    AggregatedItem item,
    ImageApi imageApi,
    double height,
    ImageType imageType,
    double requestScale,
  ) {
    // The banner branch below shares this width, so it has to account for the
    // banner ratio or that artwork comes back too narrow.
    final maxW =
        (height *
                (imageType == ImageType.banner ? kBannerAspectRatio : 16 / 9) *
                requestScale)
            .toInt();
    final maxH = artworkRequestWidth(height, requestScale, ArtworkShape.poster);
    final seriesId = item.seriesId;
    final seriesPrimaryTag = item.seriesPrimaryImageTag;
    final parentThumbItemId = item.rawData['ParentThumbItemId']?.toString();
    final parentThumbTag = item.rawData['ParentThumbImageTag'] as String?;
    final parentBackdropItemId = item.parentBackdropItemId;
    final parentBackdropTags = item.parentBackdropImageTags;

    if (imageType == ImageType.poster) {
      final sId = seriesId ?? item.parentPrimaryImageItemId;
      final sTag = seriesPrimaryTag ?? item.parentPrimaryImageTag;
      if (sId != null) {
        return imageApi.getPrimaryImageUrl(sId, maxHeight: maxH, tag: sTag);
      }
      return null;
    }

    if (imageType == ImageType.thumb) {
      if (parentThumbItemId != null && parentThumbTag != null) {
        return imageApi.getThumbImageUrl(
          parentThumbItemId,
          maxWidth: maxW,
          tag: parentThumbTag,
        );
      }
      if (parentBackdropItemId != null && parentBackdropTags.isNotEmpty) {
        return imageApi.getBackdropImageUrl(
          parentBackdropItemId,
          maxWidth: maxW,
          tag: parentBackdropTags.first,
        );
      }
      if (seriesId != null && seriesPrimaryTag != null) {
        return imageApi.getPrimaryImageUrl(
          seriesId,
          maxWidth: maxW,
          tag: seriesPrimaryTag,
        );
      }
      return null;
    }

    if (imageType == ImageType.banner) {
      final seriesBannerTag =
          (item.rawData['SeriesImageTags'] as Map?)?['Banner'] as String?;
      if (seriesId != null && seriesBannerTag != null) {
        return imageApi.getBannerImageUrl(
          seriesId,
          maxWidth: maxW,
          tag: seriesBannerTag,
        );
      }
      if (parentThumbItemId != null && parentThumbTag != null) {
        return imageApi.getThumbImageUrl(
          parentThumbItemId,
          maxWidth: maxW,
          tag: parentThumbTag,
        );
      }
      if (parentBackdropItemId != null && parentBackdropTags.isNotEmpty) {
        return imageApi.getBackdropImageUrl(
          parentBackdropItemId,
          maxWidth: maxW,
          tag: parentBackdropTags.first,
        );
      }
      if (seriesId != null && seriesPrimaryTag != null) {
        return imageApi.getPrimaryImageUrl(
          seriesId,
          maxWidth: maxW,
          tag: seriesPrimaryTag,
        );
      }
      return null;
    }

    return null;
  }

  static String? _tagForType(AggregatedItem item, String imageType) {
    final tags = item.rawData['ImageTags'];
    if (tags is! Map) return null;
    return tags[imageType] as String?;
  }
}

class _LiveTvAction {
  final IconData icon;
  final String label;
  final String destination;

  const _LiveTvAction(this.icon, this.label, this.destination);
}

class _OverlayTopClipper extends CustomClipper<Rect> {
  const _OverlayTopClipper(this.top);

  final double top;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(0, top.clamp(0.0, size.height), size.width, size.height);

  @override
  bool shouldReclip(_OverlayTopClipper oldClipper) => oldClipper.top != top;
}

class _PreviewCardShell extends StatelessWidget {
  final Widget card;
  final double width;
  final double aspectRatio;
  final bool showVideo;
  final bool useMedia3;
  final VideoController? controller;
  final int? appleTvTextureId;
  final bool isFocused;
  final Color focusColor;

  const _PreviewCardShell({
    required this.card,
    required this.width,
    required this.aspectRatio,
    required this.showVideo,
    required this.useMedia3,
    required this.controller,
    this.appleTvTextureId,
    required this.isFocused,
    required this.focusColor,
  });

  @override
  Widget build(BuildContext context) {
    if (!showVideo) {
      return card;
    }

    final Widget? previewSurface;
    if (useMedia3) {
      previewSurface = const Media3VideoView(fill: Colors.black, role: 'preview');
    } else if (appleTvTextureId != null) {
      previewSurface = FittedBox(
        fit: BoxFit.cover,
        clipBehavior: Clip.hardEdge,
        child: SizedBox(
          width: 1920,
          height: 1080,
          child: Texture(textureId: appleTvTextureId!),
        ),
      );
    } else if (controller != null) {
      previewSurface = Video(
        controller: controller!,
        controls: NoVideoControls,
        fit: BoxFit.cover,
        pauseUponEnteringBackgroundMode: false,
        fill: Colors.black,
      );
    } else {
      previewSurface = null;
    }

    if (previewSurface == null) {
      return card;
    }

    return SizedBox(
      width: width,
      child: Stack(
        children: [
          card,
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: SizedBox(
              height: width / aspectRatio,
              child: IgnorePointer(
                child: ClipRRect(
                  borderRadius: AppRadius.circular(8),
                  child: ColoredBox(
                    color: AppColorScheme.background,
                    child: previewSurface,
                  ),
                ),
              ),
            ),
          ),
          if (isFocused)
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: IgnorePointer(
                child: Container(
                  height: width / aspectRatio,
                  decoration: BoxDecoration(
                    borderRadius: AppRadius.circular(8),
                    border: Border.fromBorderSide(
                      ThemeRegistry.active.borders.focusBorder.copyWith(
                        color: focusColor,
                        width: 2,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// One family of the Explorer band: its name over a fan of three posters
/// from it, so the end of Home shows something to watch rather than a menu.
class _VjodFamilyTile extends StatelessWidget {
  final String title;
  final List<String> posters;
  final double width;
  final double height;
  final double scale;
  final bool focused;

  const _VjodFamilyTile({
    required this.title,
    required this.posters,
    required this.width,
    required this.height,
    required this.scale,
    required this.focused,
  });

  @override
  Widget build(BuildContext context) {
    final posterH = height * 0.78;
    final posterW = posterH * 2 / 3;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      width: width,
      height: height,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: const Color(0xFF24252B),
        borderRadius: BorderRadius.circular(6),
        boxShadow: vjodFocusRing(scale, on: focused),
      ),
      child: Stack(
        children: [
          // The posters lean in from the right, the last one on top.
          for (var i = 0; i < posters.length; i++)
            Positioned(
              right: 10 * scale + (posters.length - 1 - i) * posterW * 0.42,
              top: (height - posterH) / 2,
              child: Transform.rotate(
                angle: (i - (posters.length - 1) / 2) * 0.09,
                child: Container(
                  width: posterW,
                  height: posterH,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(4),
                    boxShadow: const [
                      BoxShadow(color: Color(0x99000000), blurRadius: 8),
                    ],
                  ),
                  child: OfflineAwareImage(
                    imageUrl: posters[i],
                    fit: BoxFit.cover,
                    errorWidget: (_, _, _) =>
                        const ColoredBox(color: Color(0xFF2D2E35)),
                  ),
                ),
              ),
            ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [
                    const Color(0xFF16171B),
                    const Color(0xFF16171B).withValues(alpha: 0.75),
                    const Color(0x0016171B),
                  ],
                  stops: const [0.0, 0.45, 0.8],
                ),
              ),
            ),
          ),
          Positioned(
            left: 14 * scale,
            right: width * 0.35,
            bottom: 12 * scale,
            child: Text(
              title.toUpperCase(),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: vjodDisplay(22 * scale).copyWith(height: 1.05),
            ),
          ),
        ],
      ),
    );
  }
}
