import 'dart:async';
import 'dart:ui' show PlatformDispatcher;
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:moonfin_design/moonfin_design.dart' show ThemeRegistry;
import 'package:path_provider/path_provider.dart';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:get_it/get_it.dart';
import 'package:server_core/server_core.dart';
import 'package:collection/collection.dart';

import '../../../data/models/aggregated_item.dart';
import '../../../data/models/aggregated_library.dart';
import '../../../data/models/home_row.dart';
import '../../../data/models/media_bar_slide_item.dart';
import '../../../data/repositories/mdblist_repository.dart';
import '../../../data/repositories/multi_server_repository.dart';
import '../../../data/repositories/user_views_repository.dart';
import '../../../data/utils/latest_media_row_normalizer.dart';
import '../../../data/services/connectivity_service.dart';
import '../../../data/services/home_row_cache_store.dart';
import '../../../data/services/row_data_source.dart';
import '../../../data/services/topshelf_service.dart';
import '../../../data/services/tv_channels_service.dart';
import '../../../data/services/watch_next_service.dart';
import '../../../data/services/user_data_sync.dart';
import '../../../data/viewmodels/media_bar_view_model.dart';
import '../../util/favorite_label.dart';
import '../../../l10n/app_localizations.dart';
import '../../../l10n/current_app_localizations.dart';
import '../../../preference/home_section_config.dart';
import '../../../preference/preference_constants.dart';
import '../../../preference/user_preferences.dart';
import '../../../data/repositories/seerr_repository.dart';
import '../../../data/services/plugin_sync_service.dart';
import '../../../data/services/seerr/seerr_api_models.dart';
import '../../../data/services/seerr/seerr_page_cache.dart';
import '../../../data/services/seerr/seerr_discover_sliders.dart';
import '../../../data/services/seerr/for_you_service.dart';
import '../../../data/services/seerr/my_requests.dart';
import '../../../data/services/seerr/for_you_ranker.dart';
import '../../../data/services/seerr/taste_profile.dart';
import '../../../data/services/seerr/taste_extras.dart';
import '../../../data/services/seerr/saga_service.dart';
import '../../../data/services/seerr/seed_recommendations.dart';
import '../../../data/services/seerr/seerr_age_gate.dart';
import '../../../data/services/seerr/upcoming_picks.dart';
import '../../../data/services/betaseries/betaseries_client.dart';
import '../../../data/services/chart_cards.dart';
import '../../../data/services/trakt/trakt_client.dart';
import '../../../data/services/vjod/vjod_collection_service.dart';
import '../../../data/services/vjod/iptv_progress.dart';
import '../../../data/services/sport/score_guard.dart';
import '../../../data/services/sport/sport_hub.dart';
import '../../../data/services/vjod/direct_hub.dart';
import '../../../data/services/vjod/ma_tv.dart';
import '../../../data/services/vjod/ma_tv_recordings.dart';
import '../../../data/services/vjod/ma_tv_replay.dart';
import '../../../data/services/vjod/ma_tv_sports.dart' as tv;
import '../../../util/game_library.dart';
import '../../../util/games/game_ready.dart';
import '../../../util/games/recent_games.dart';
import '../../../util/vjod_timings.dart';
import 'home_resume_key.dart';
import 'continue_merge.dart';
import '../../../data/services/vjod/replay_alerts.dart';
import '../../../data/services/vjod/ma_tv_reports.dart';
import '../../../data/services/vjod/vjod_collections.dart';
import '../../../data/services/vjod/vjod_personalizer.dart';
import '../../../data/services/tonight/evening_journal.dart';
import '../../../data/services/tonight/tonight_models.dart';
import '../../../data/services/tonight/tonight_service.dart';
import '../../../data/services/vjod/vjod_votes.dart';
import '../../../data/services/wikidata/film_awards_client.dart';
import '../../../data/services/french_box_office.dart';
import '../../../data/services/home_highlights.dart';
import '../../../data/services/home_row_tidy.dart';
import '../../../data/utils/bounded_concurrency.dart';
import '../../../util/platform_detection.dart';
import '../../../util/startup_timeline.dart';
import '../../../util/server_url.dart';
import '../../../preference/seerr_preferences.dart';
import '../../../data/viewmodels/seerr_discover_view_model.dart';
import '../../widgets/seerr/seerr_shortcuts.dart';
import '../../../data/services/custom_external_lists_service.dart';
import '../../../data/utils/blocked_ratings.dart';
import '../../../util/parental_filter.dart';
import '../../../util/seasonal_country.dart';
import '../../../util/seerr_genre_art.dart';
import '../../util/home_row_title_localizer.dart';
import '../../../util/vjod_light.dart';
import '../../../data/services/games/local_games.dart';
import '../../../util/games/game_pc_service.dart';
import '../../../util/games/romm_service.dart';
import '../../../util/games/local_games_nav.dart';
import 'home_arrange.dart';

class HomeViewModel extends ChangeNotifier {
  /// Cards in a merged row, matching what a single library row shows.
  static const _mergedRowItemLimit = 15;

  final RowDataSource _dataSource;
  final UserPreferences _prefs;
  final MediaServerClient _client;
  final MediaBarViewModel _mediaBarViewModel;
  final MultiServerRepository _multiServerRepo;
  final String _ownerUserId;
  final HomeRowCacheStore _cacheStore;
  final Set<String> _inFlightPagingRowIds = {};
  final Map<String, int> _rowOffsets = {};
  final Set<String> _rowsPagedThisLoad = {};

  /// How many items a row asks for per page, matching what RowDataSource
  /// requests so the offsets tracked here stay in step with it.
  static const _rowPageSize = 15;

  final TopShelfService _topShelf = TopShelfService();
  final WatchNextService _watchNext = WatchNextService();
  final TvChannelsService _tvChannels = TvChannelsService();

  List<HomeRow> _rows = [];

  /// The rows as drawn: without the placeholders of sections expected to be
  /// empty, and tidied by [tidyHomeRows]. Kept until the rows or the
  /// session's requests change, so the screen's layout caches see the same
  /// rows from one frame to the next.
  /// Whether the Replay row is built, shown or not (« À propos »).
  bool get replayBuilt => _rows.any((r) => r.id == replayRowId);

  List<HomeRow> get rows {
    final visible = _emptySectionIds.isEmpty
        ? _rows
        : _rows.where((row) => !_isEmptySectionPlaceholder(row)).toList();
    final requested = ForYouService.instance.requestedChanges.value;
    final gate = _ageGate;
    final gateVersion = gate?.version;
    final cached = _tidyRows;
    if (cached != null &&
        _tidyRequested == requested &&
        _tidyGateVersion == gateVersion &&
        identical(_tidyFilter, activeParentalFilter) &&
        listEquals(_tidySource, visible)) {
      return cached;
    }
    _tidySource = List.of(visible);
    _tidyRequested = requested;
    _tidyGateVersion = gateVersion;
    _tidyFilter = activeParentalFilter;
    // On a profile with ratings blocked, Seerr's titles wait for theirs.
    // One « Continuer » for the library, IPTV and the replay (VJOD 4.23).
    final folded = foldIntoContinue(visible, extraRowId: iptvResumeRowId);
    final allowed = gate == null || !activeParentalFilter.isActive
        ? folded
        : withAgeGate(folded, gate.allows);
    return _tidyRows = tidyHomeRows(
      allowed,
      keptRowIds: const {
        myRequestsRowId,
        sagaRowId,
        top10MoviesRowId,
        top10SeriesRowId,
        frenchMoviesRowId,
        frenchSeriesRowId,
        frenchClassicsRowId,
      },
      requestedKeys: ForYouService.instance.requestedKeys,
      unrequestedKeys: ForYouService.instance.unrequestedKeys,
      requestableFlag: forYouFlag,
    );
  }

  /// Les rangées telles que l'Accueil les montre : [rows] rangés par
  /// [arrangeHomeRows] (heure, rangées masquées ou montées, « Plus d'idées »).
  /// Sans celle que porte la bannière ([bannerRow]).
  List<HomeRow> get homeRows => _arranged(_allRows);

  /// Dit si la bannière porte une rangée sous « Ce soir ». Posé par l'écran :
  /// oui sur la télé et l'ordinateur, non au téléphone, où elle n'a pas la
  /// place.
  bool Function()? bannerTakesRow;

  /// La rangée portée par la bannière, retirée de [homeRows].
  HomeRow? get bannerRow => bannerTakesRow?.call() ?? false
      ? homeBannerRow(
          _allRows,
          hidden: {
            ..._hiddenRowIds,
            // Les extraits à la sélection ne se jouent que dans une carte
            // classique : « Reprendre » reste alors une rangée ordinaire.
            if (_prefs.get(UserPreferences.episodePreviewEnabled)) 'resume',
          },
        )
      : null;

  Set<String> get _hiddenRowIds => {
    for (final id in _prefs.get(UserPreferences.vjodHomeHidden).split('|'))
      if (id.isNotEmpty) id,
  };

  /// [rows] et « Aussi pour ce soir ». Gardés tant que ni les rangées ni les
  /// idées ne changent : l'écran compare les listes d'une image à l'autre.
  List<HomeRow> get _allRows {
    final source = rows;
    final ideas = _mediaBarViewModel.items;
    final cached = _withAlso;
    if (cached != null &&
        identical(_withAlsoSource, source) &&
        identical(_withAlsoIdeas, ideas)) {
      return cached;
    }
    _withAlsoSource = source;
    _withAlsoIdeas = ideas;
    return _withAlso = withAlsoTonight(source, alsoTonightRow(ideas));
  }

  List<HomeRow>? _withAlso;
  List<HomeRow>? _withAlsoSource;
  List<MediaBarSlideItem>? _withAlsoIdeas;

  // « Plus d'idées », rangées masquées ou montées, ordre selon l'heure.
  bool _allIdeas = false;
  List<HomeRow>? _arrangeSource;
  List<HomeRow>? _arrangeRows;
  String? _arrangeKey;

  List<HomeRow> _arranged(List<HomeRow> tidy) {
    final now = DateTime.now();
    final hidden = _prefs.get(UserPreferences.vjodHomeHidden);
    final raised = _prefs.get(UserPreferences.vjodHomeRaised);
    final banner = bannerRow?.id;
    final key = '${now.hour}|${now.weekday}|$_allIdeas|$hidden|$raised|$banner';
    if (identical(_arrangeSource, tidy) && _arrangeKey == key && _arrangeRows != null) {
      return _arrangeRows!;
    }
    _arrangeSource = tidy;
    _arrangeKey = key;
    return _arrangeRows = arrangeHomeRows(
      banner == null ? tidy : [for (final r in tidy) if (r.id != banner) r],
      now: now,
      hidden: _hiddenRowIds,
      order: _homeOrder,
      showAll: _allIdeas,
      bannerHolds: banner != null,
    );
  }

  /// Déplie « Plus d'idées ».
  void showAllIdeas() {
    if (_allIdeas) return;
    _allIdeas = true;
    notifyListeners();
  }

  /// Masque la rangée [id] de l'Accueil (Réglages ou appui long pour la
  /// rendre).
  Future<void> hideHomeRow(String id) async {
    final list = _prefs.get(UserPreferences.vjodHomeHidden).split('|').where((e) => e.isNotEmpty).toList();
    if (!list.contains(id)) list.add(id);
    await _prefs.set(UserPreferences.vjodHomeHidden, list.join('|'));
    notifyListeners();
  }

  List<String> get _homeOrder => [
    for (final id in _prefs.get(UserPreferences.vjodHomeRaised).split('|'))
      if (id.isNotEmpty) id,
  ];

  /// Déplace la rangée [id] d'un cran ([by] = -1 monte, +1 descend) dans
  /// l'ordre de l'Accueil. L'ordre entier est retenu, avec la place des
  /// rangées absentes en ce moment : il prime ensuite sur l'ordre selon
  /// l'heure.
  Future<void> moveHomeRow(String id, int by) async {
    final ids = [for (final r in homeRowsForArranging) r.id];
    final from = ids.indexOf(id);
    final to = from + by;
    // La rangée de la bannière reste en tête : rien ne passe au-dessus.
    final top = bannerRow == null ? 0 : 1;
    if (from < top || to < top || to >= ids.length) return;
    ids
      ..removeAt(from)
      ..insert(to, id);
    await _prefs.set(
      UserPreferences.vjodHomeRaised,
      withAbsentRows(ids, _homeOrder).join('|'),
    );
    notifyListeners();
  }

  /// Rend toutes les rangées masquées et l'ordre d'origine.
  Future<void> resetHomeArrangement() async {
    await _prefs.set(UserPreferences.vjodHomeHidden, '');
    await _prefs.set(UserPreferences.vjodHomeRaised, '');
    notifyListeners();
  }

  /// Toutes les rangées, dans l'ordre de l'Accueil, masquées et pas encore
  /// chargées comprises : tout se choisit. Celle de la bannière est en tête,
  /// comme à l'écran.
  List<HomeRow> get homeRowsForArranging {
    final banner = bannerRow;
    return [
      ?banner,
      for (final r in orderHomeRows(_allRows, now: DateTime.now(), order: _homeOrder))
        if (r.id != homeMoreRowId && r.id != banner?.id) r,
    ];
  }

  bool isHomeRowHidden(String id) => _prefs.get(UserPreferences.vjodHomeHidden).split('|').contains(id);

  /// Rend la rangée [id] masquée.
  Future<void> showHomeRow(String id) async {
    final list = _prefs.get(UserPreferences.vjodHomeHidden).split('|').where((e) => e.isNotEmpty && e != id);
    await _prefs.set(UserPreferences.vjodHomeHidden, list.join('|'));
    notifyListeners();
  }

  /// Des rangées sont masquées ou montées.
  bool get homeArranged =>
      _prefs.get(UserPreferences.vjodHomeHidden).isNotEmpty || _prefs.get(UserPreferences.vjodHomeRaised).isNotEmpty;

  List<HomeRow>? _tidySource;
  List<HomeRow>? _tidyRows;
  int? _tidyRequested;
  int? _tidyGateVersion;
  ParentalFilter? _tidyFilter;

  /// Placeholder ids of sections expected to come back empty, because their
  /// last load did or a cold start found nothing cached for them. Their
  /// placeholders still hold their place in the order, but aren't shown, so
  /// an empty section doesn't flash its title on every load.
  final Set<String> _emptySectionIds = {};

  bool _isEmptySectionPlaceholder(HomeRow row) =>
      row.isLoading && row.items.isEmpty && _emptySectionIds.contains(row.id);

  bool _isLoading = false;
  bool get isLoading => _isLoading;
  bool _bgMergeInFlight = false;
  bool _bgResumeRefreshInFlight = false;
  bool _reloadRequestedWhileLoading = false;
  bool _pendingReloadPreserveExisting = true;
  bool _pendingReloadForceRefresh = false;
  bool _pendingReloadNewSectionsOnly = true;
  bool _pendingReloadLazily = true;

  /// How many sections from the top load with Home. The single row sections
  /// below them, such as collections, genres and playlists, wait in
  /// [_deferredSections] until Home scrolls near their row, so a Home with
  /// hundreds of collections doesn't fetch them all up front.
  static const _eagerSectionCount = 8;

  /// Sections waiting to load, keyed by the id their row has on Home.
  final Map<String, HomeSectionConfig> _deferredSections = {};

  /// VJOD 5.11: on a small device, Home is redrawn at most once per
  /// [VjodLight.homeRowsBatch] while its rows arrive, not once per row (28
  /// redraws in ten seconds saturated the SFR box).
  Timer? _rowBatchTimer;

  void _notifyRowArrived() {
    if (!VjodLight.on) {
      notifyListeners();
      return;
    }
    _rowBatchTimer ??= Timer(VjodLight.homeRowsBatch, () {
      _rowBatchTimer = null;
      notifyListeners();
    });
  }

  /// Loads a section the way the last [load] did.
  Future<void> Function(HomeSectionConfig cfg)? _loadDeferredSection;

  /// The last seasonal answer, kept for the session so every Home reload doesn't
  /// ask Moonbase again. The daily refresh clears it, which is when the server's
  /// shuffle changes too.
  Map<String, dynamic>? _seasonalMemo;

  String get _serverId => _client.baseUrl;
  MediaBarViewModel get mediaBarViewModel => _mediaBarViewModel;

  // TV can't download, so it never enters offline browsing mode and keeps
  // rendering its cached rows instead.
  bool get _isOffline =>
      !PlatformDetection.isTV &&
      GetIt.instance.isRegistered<ConnectivityService>() &&
      !GetIt.instance<ConnectivityService>().canReachServer;

  bool get _multiServerEnabled =>
      !_isOffline && _prefs.get(UserPreferences.enableMultiServerLibraries);

  /// Whether a stored address is the server this client is on, ignoring the
  /// harmless ways the two spellings differ, such as a trailing slash or the
  /// `/web/index.html` the dashboard runs under.
  bool _isThisServer(String? storedServerId) {
    if (storedServerId == null || storedServerId.isEmpty) return false;
    return normalizeServerBaseUrl(storedServerId) ==
        normalizeServerBaseUrl(_serverId);
  }

  /// Whether a section should show on this server's home screen.
  ///
  /// The admin config page stamps dynamic rows with whatever address Moonbase
  /// was opened at, which is often not how users reach the server, so a LAN
  /// address against a public domain never matches however it is spelled. With
  /// one server there is nowhere else the row could belong, so keep it anyway.
  /// A collection picked from another signed-in server shows only while
  /// multi-server libraries are on.
  bool _belongsToThisServer(HomeSectionConfig cfg) {
    if (cfg.isBuiltin || cfg.pluginSource == HomeSectionPluginSource.custom) {
      return true;
    }
    if (_otherServerRows.containsKey(cfg.stableId)) return _multiServerEnabled;
    if (!_multiServerEnabled) return true;
    return _isThisServer(cfg.serverId);
  }

  /// The signed-in server each collection row picked from another server
  /// loads and pages from, by row id.
  Map<String, ServerUserSession> _otherServerRows = const {};

  Future<Map<String, ServerUserSession>> _findOtherServerRows(
    List<HomeSectionConfig> configs,
  ) async {
    final foreign = configs.where(
      (c) =>
          c.pluginSource == HomeSectionPluginSource.collections &&
          !_isThisServer(c.serverId),
    );
    if (foreign.isEmpty) return const {};
    try {
      final sessions = {
        for (final s in await _multiServerRepo.getLoggedInServers())
          normalizeServerBaseUrl(s.client.baseUrl): s,
      };
      return {
        for (final c in foreign)
          c.stableId: ?sessions[normalizeServerBaseUrl(c.serverId ?? '')],
      };
    } catch (_) {
      return const {};
    }
  }

  String _homeCacheKey() {
    final userId = _ownerUserId;
    final sections = _prefs.get(UserPreferences.homeSectionsJson);
    final multiServer = _prefs.get(UserPreferences.enableMultiServerLibraries);
    final merge = _prefs.effectiveMergeContinueWatchingNextUp;
    final blocked = _prefs.get(UserPreferences.blockedParentalRatings);
    // Offline rows are cached separately so cached online rows never hydrate
    // an offline home (and vice versa).
    final offline = _isOffline;
    final shape = RowDataSource.fieldShapeToken;
    // The rows saved before Kids Mode was turned on must not be painted in it.
    final kids = _prefs.get(UserPreferences.kidsModeEnabled) ? '|kids' : '';
    return '$_serverId|$userId|$sections|$multiServer|$merge|$blocked|offline:$offline|fields:$shape$kids';
  }

  /// A Home nothing was kept for is still loading the rows on screen. Saved
  /// now, by « Reprendre » arriving first, it would open next time on that row
  /// alone and take every other for an empty one.
  bool _firstRowsPending = false;

  /// Called again when the resume and next up rows refresh on their own, or
  /// the next cold start paints the ones from before the last episode
  /// finished.
  void _saveRowCache() {
    // The store keeps one Home: the next profile's, once this one has left.
    if (_disposedVjod || _firstRowsPending) return;
    unawaited(_cacheStore.write(_homeCacheKey(), _rows));
  }

  bool get _kidsMode => _prefs.get(UserPreferences.kidsModeEnabled);

  static bool _isFavoriteSectionType(HomeSectionType type) {
    return switch (type) {
      HomeSectionType.favoriteMovies ||
      HomeSectionType.favoriteSeries ||
      HomeSectionType.favoriteEpisodes ||
      HomeSectionType.favoritePeople ||
      HomeSectionType.favoriteArtists ||
      HomeSectionType.favoriteMusicVideos ||
      HomeSectionType.favoriteAlbums ||
      HomeSectionType.favoriteSongs => true,
      _ => false,
    };
  }

  static bool _isCollectionsSectionType(HomeSectionType type) {
    return type == HomeSectionType.collections;
  }

  static bool _isGenresSectionType(HomeSectionType type) {
    return type == HomeSectionType.genres;
  }

  static bool _isPlaylistsSectionType(HomeSectionType type) {
    return type == HomeSectionType.playlists;
  }

  static bool _isAudioSectionType(HomeSectionType type) {
    return switch (type) {
      HomeSectionType.audioArtists ||
      HomeSectionType.audioAlbums ||
      HomeSectionType.audioPlaylists => true,
      _ => false,
    };
  }

  /// Sections the offline downloads catalog can answer. Everything else
  /// (live TV, seerr/tmdb/arr externals, server plugin rows) is skipped when
  /// the server is unreachable.
  static bool _isOfflineCapableSection(HomeSectionConfig c) {
    if (!c.isBuiltin) return false;
    return switch (c.type) {
      HomeSectionType.liveTv ||
      HomeSectionType.onNow ||
      HomeSectionType.activeRecordings ||
      HomeSectionType.playlists ||
      HomeSectionType.audioPlaylists ||
      HomeSectionType.radarrCalendar ||
      HomeSectionType.sonarrCalendar ||
      HomeSectionType.seerrForYou ||
      HomeSectionType.seerrMyRequests ||
      HomeSectionType.seerrSagas ||
      HomeSectionType.seerrGems ||
      HomeSectionType.seerrUpcoming ||
      HomeSectionType.familyNight ||
      HomeSectionType.seerrBecause ||
      HomeSectionType.top10Movies ||
      HomeSectionType.top10Series ||
      HomeSectionType.frenchMovies ||
      HomeSectionType.frenchSeries ||
      HomeSectionType.frenchClassics ||
      HomeSectionType.surprise ||
      HomeSectionType.seasonal =>
        false,
      final t when _isSeerrSectionType(t) || _isTmdbSectionType(t) => false,
      final t when t.isVjodRow => false,
      _ => true,
    };
  }

  static bool _isSeerrSectionType(HomeSectionType type) {
    return type == HomeSectionType.seerrShortcuts ||
        type == HomeSectionType.seerrRecentRequests ||
        type == HomeSectionType.seerrWatchlist ||
        type == HomeSectionType.seerrRecentlyAdded ||
        type == HomeSectionType.seerrPopularMovies ||
        type == HomeSectionType.seerrUpcomingMovies ||
        type == HomeSectionType.seerrPopularSeries ||
        type == HomeSectionType.seerrUpcomingSeries ||
        type == HomeSectionType.seerrTrending ||
        type == HomeSectionType.seerrMovieGenres ||
        type == HomeSectionType.seerrStudios ||
        type == HomeSectionType.seerrSeriesGenres ||
        type == HomeSectionType.seerrNetworks;
  }

  /// Sections drawn from Seerr, so only shown by a server that has it.
  static bool _drawsFromSeerr(HomeSectionConfig c) =>
      c.type.drawsFromSeerr || isSeerrSliderSection(c);

  static bool _isTmdbSectionType(HomeSectionType type) =>
      UserPreferences.isTmdbSectionType(type);

  bool _isTmdbSectionEnabled(HomeSectionType type) {
    final pref = UserPreferences.tmdbSectionEnabled[type];
    return pref != null && _prefs.get(pref);
  }

  bool _isAnyTmdbSectionEnabled() =>
      UserPreferences.tmdbSectionEnabled.values.any(_prefs.get);

  static bool _isImdbSectionType(HomeSectionType type) {
    return type == HomeSectionType.imdbTop250Movies ||
        type == HomeSectionType.imdbTop250TvShows ||
        type == HomeSectionType.imdbMostPopularMovies ||
        type == HomeSectionType.imdbMostPopularTvShows ||
        type == HomeSectionType.imdbLowestRatedMovies ||
        type == HomeSectionType.imdbTopEnglishMovies;
  }

  bool _isImdbSectionEnabled(HomeSectionType type) {
    switch (type) {
      case HomeSectionType.imdbTop250Movies:
        return _prefs.get(UserPreferences.imdbTop250MoviesEnabled);
      case HomeSectionType.imdbTop250TvShows:
        return _prefs.get(UserPreferences.imdbTop250TvShowsEnabled);
      case HomeSectionType.imdbMostPopularMovies:
        return _prefs.get(UserPreferences.imdbMostPopularMoviesEnabled);
      case HomeSectionType.imdbMostPopularTvShows:
        return _prefs.get(UserPreferences.imdbMostPopularTvShowsEnabled);
      case HomeSectionType.imdbLowestRatedMovies:
        return _prefs.get(UserPreferences.imdbLowestRatedMoviesEnabled);
      case HomeSectionType.imdbTopEnglishMovies:
        return _prefs.get(UserPreferences.imdbTopEnglishMoviesEnabled);
      default:
        return false;
    }
  }

  bool _isAnyImdbSectionEnabled() {
    return _prefs.get(UserPreferences.imdbTop250MoviesEnabled) ||
        _prefs.get(UserPreferences.imdbTop250TvShowsEnabled) ||
        _prefs.get(UserPreferences.imdbMostPopularMoviesEnabled) ||
        _prefs.get(UserPreferences.imdbMostPopularTvShowsEnabled) ||
        _prefs.get(UserPreferences.imdbLowestRatedMoviesEnabled) ||
        _prefs.get(UserPreferences.imdbTopEnglishMoviesEnabled);
  }

  ImageApi imageApiForServer(String serverId) {
    if (!_multiServerEnabled) return _dataSource.imageApi;
    return _multiServerRepo.getImageApiForServer(serverId);
  }

  HomeViewModel({
    required RowDataSource dataSource,
    required UserPreferences prefs,
    required MediaServerClient client,
    required MediaBarViewModel mediaBarViewModel,
    required MultiServerRepository multiServerRepo,
    HomeRowCacheStore? cacheStore,
  }) : _dataSource = dataSource,
       _prefs = prefs,
       _client = client,
       _mediaBarViewModel = mediaBarViewModel,
       _multiServerRepo = multiServerRepo,
       _cacheStore = cacheStore ?? HomeRowCacheStore(),
       _ownerUserId = client.userId ?? '' {
    ForYouService.instance.requestedChanges.addListener(notifyListeners);
    _ageGate?.addListener(notifyListeners);
    _plugin?.addListener(_followPlugin);
    TonightService.instance.answersChanged.addListener(_onTonightAnswers);
  }

  /// One mood for the evening: a mood picked in the banner's "Ce soir" is
  /// also the one the mood chips tick, and tints the rows the same way.
  void _onTonightAnswers() {
    final prefs = GetIt.instance<SeerrPreferences>();
    if (!prefs.vjodPersonalize) return;
    final mood = TonightService.instance.suggestAnswers().mood;
    if (VjodMoodStore.read(prefs.vjodMood) == mood) return;
    unawaited(() async {
      await prefs.setVjodMood(VjodMoodStore.write(mood));
      await refreshVjodRows(currentAppLocalizations());
    }());
  }

  /// A profile change lets go of this model while a load may still be out, so
  /// what comes back then has nobody left to tell.
  @override
  void notifyListeners() {
    if (!_disposedVjod) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposedVjod = true;
    _emptyRetry?.cancel();
    _rowBatchTimer?.cancel();
    _vjodShownFlush?.cancel();
    _watchNext.cancelPending();
    ForYouService.instance.requestedChanges.removeListener(notifyListeners);
    _ageGate?.removeListener(notifyListeners);
    _plugin?.removeListener(_followPlugin);
    TonightService.instance.answersChanged.removeListener(_onTonightAnswers);
    super.dispose();
  }

  /// Keeps Seerr's titles behind the ratings blocked on this profile.
  final SeerrAgeGate? _ageGate = GetIt.instance.isRegistered<SeerrAgeGate>()
      ? GetIt.instance<SeerrAgeGate>()
      : null;

  final PluginSyncService? _plugin =
      GetIt.instance.isRegistered<PluginSyncService>()
      ? GetIt.instance<PluginSyncService>()
      : null;

  /// What the server's plugin let the last [load] show; null before the first.
  ({bool seasonal, bool seerr})? _offerAtLoad;

  /// The sections that [load] left as they were, because the server hadn't
  /// said yet what it has.
  Set<String> _awaitingPlugin = const {};

  ({bool seasonal, bool seerr}) _pluginOffer(PluginSyncService plugin) => (
    seasonal:
        plugin.pluginAvailable && _prefs.get(UserPreferences.seasonalRowEnabled),
    seerr: plugin.seerrAvailable,
  );

  /// On a slow connection the server only says what it has once Home is
  /// loading, or loaded, even before its screen is there. The rows left out,
  /// or left as they were, catch up then.
  void _followPlugin() {
    final plugin = _plugin;
    final atLoad = _offerAtLoad;
    if (plugin == null || plugin.answeredAt == null || atLoad == null) return;
    if (_pluginOffer(plugin) == atLoad && _awaitingPlugin.isEmpty) return;
    unawaited(refresh(newSectionsOnly: true));
  }

  /// Whether a section whose load threw keeps what is already on screen.
  ///
  /// A thrown load is a transient failure rather than an empty result, so a
  /// populated row stays, and rows the cache restored count too since a first
  /// load is exactly when the cache put them there. With nothing worth keeping
  /// the row clears, so a cold load still drops its placeholder.
  @visibleForTesting
  static bool keepsRowsOnFailure({
    required bool preserveExisting,
    required bool hydratedFromCache,
    required bool hasVisibleRow,
  }) => (preserveExisting || hydratedFromCache) && hasVisibleRow;

  /// VJOD: the rows where coming back empty means what it says (the viewer
  /// finished a series, emptied a list). Every other row (discovery, charts,
  /// Seerr, Trakt, IPTV) answers « nothing » when its source didn't answer in
  /// time, and must not vanish for that.
  static const _emptyIsMeaningful = {
    HomeSectionType.resume,
    HomeSectionType.resumeAudio,
    HomeSectionType.resumeBook,
    HomeSectionType.activeRecordings,
    HomeSectionType.nextUp,
    HomeSectionType.liveTv,
    HomeSectionType.onNow,
    HomeSectionType.seerrMyRequests,
    HomeSectionType.seerrRecentRequests,
    HomeSectionType.seerrWatchlist,
    HomeSectionType.favoriteMovies,
    HomeSectionType.favoriteSeries,
    HomeSectionType.favoriteEpisodes,
    HomeSectionType.favoritePeople,
    HomeSectionType.favoriteArtists,
    HomeSectionType.favoriteMusicVideos,
    HomeSectionType.favoriteAlbums,
    HomeSectionType.favoriteSongs,
  };

  /// Whether a row on screen stays when its section comes back empty: yes
  /// for the rows whose emptiness is most likely a source that didn't answer.
  @visibleForTesting
  static bool keepsRowsOnEmpty({
    required HomeSectionType type,
    required bool hasVisibleRow,
  }) => hasVisibleRow && !_emptyIsMeaningful.contains(type);

  /// Quiet new tries for what gave nothing, while Home is on screen: half a
  /// minute later, then further and further apart so the seedbox isn't
  /// hammered. They ask again for [_gaveNothing] alone, not for the whole
  /// Home.
  static const _retryAfter = [
    Duration(seconds: 30),
    Duration(minutes: 2),
    Duration(minutes: 10),
  ];
  Timer? _emptyRetry;
  DateTime? _lastEmptyRetry;
  int _retries = 0;

  /// Does the work given once Home is on screen. Set by its screen.
  void Function(VoidCallback work)? whenSeen;

  /// The sections whose source failed, or came back empty when that most
  /// likely means it didn't answer, since the last full [load].
  final Map<String, HomeSectionConfig> _gaveNothing = {};

  /// The sections already asked again for an empty answer that nothing on
  /// screen contradicts: once is enough, they may just have nothing to show.
  final Set<String> _emptyAskedAgain = {};

  /// Since when each section's source has been failing, without one answer.
  final Map<String, DateTime> _failingSince = {};

  /// Past this, the row says that it isn't up to date, and the household's
  /// admin hears of it. Sooner, it most likely mends itself.
  static const _failingTooLong = Duration(minutes: 10);

  /// Nothing is asked while the app sleeps, or while a film covers Home: a
  /// miss before and another after are no proof of a long failure, so the
  /// reports count from there.
  bool _asleep = false;
  DateTime? _awakeSince;
  DateTime? _retryOwedSince;

  void appHidden() => _asleep = true;

  void appShown() {
    if (!_asleep) return;
    _asleep = false;
    _awakeSince = clock.now();
  }

  /// The rows still showing the titles of a source that fails for too long.
  final Set<String> _outdatedRowIds = {};
  bool isOutdated(HomeRow row) => _outdatedRowIds.contains(row.id);

  /// Whether Ma TV didn't answer for what is on now.
  bool _liveUnanswered = false;

  /// Whether one of the two sources of « Continuer » didn't answer last time.
  bool _continueIncomplete = false;
  bool _disposedVjod = false;

  void _retryEmptySectionsSoon() {
    if (_emptyRetry != null || _disposedVjod) return;
    // The last try is a while back: this is another failure.
    final last = _lastEmptyRetry;
    if (last == null || clock.now().difference(last) >= _retryAfter[1]) {
      _retries = 0;
    }
    final wait = _retryAfter[math.min(_retries, _retryAfter.length - 1)];
    _emptyRetry = Timer(wait, () {
      _emptyRetry = null;
      final seen = whenSeen;
      if (seen == null) {
        _retryNow();
      } else {
        _retryOwedSince ??= clock.now();
        seen(_retryNow);
      }
    });
  }

  void _retryNow() {
    if (_disposedVjod) return;
    _noteBackOnHome();
    _lastEmptyRetry = clock.now();
    _retries++;
    final due = _gaveNothing.values.toList();
    _gaveNothing.clear();
    _loadDue(due, 2);
    if (_continueIncomplete) unawaited(_loadResumeAndNextUpInBackground());
    if (_liveUnanswered) unawaited(refreshLiveRows());
  }

  void _noteBackOnHome() {
    final owed = _retryOwedSince;
    if (owed == null) return;
    _retryOwedSince = null;
    final now = clock.now();
    if (now.difference(owed) > _retryAfter.first) _awakeSince = now;
  }

  void _noteAnswer(HomeSectionConfig cfg) {
    _gaveNothing.remove(cfg.stableId);
    _failingSince.remove(cfg.stableId);
    if (_outdatedRowIds.isEmpty) return;
    _outdatedRowIds.removeAll([
      for (final row in _rowsForConfig(_rows, cfg)) row.id,
    ]);
    notifyListeners();
  }

  /// Whether the source known as [key], which just gave nothing, hasn't given
  /// anything for [_failingTooLong].
  bool _silentTooLong(String key) {
    // With no server at all, the app says so itself.
    if (GetIt.instance.isRegistered<ConnectivityService>() &&
        !GetIt.instance<ConnectivityService>().canReachServer) {
      _failingSince.remove(key);
      return false;
    }
    final since = _failingSince.putIfAbsent(key, clock.now);
    return clock.now().difference(since) >= _failingTooLong;
  }

  void _markOutdated(Iterable<HomeRow> rows) {
    final known = _outdatedRowIds.length;
    _outdatedRowIds.addAll([
      for (final row in rows)
        if (row.items.isNotEmpty) row.id,
    ]);
    if (_outdatedRowIds.length != known) notifyListeners();
  }

  void _noteFailure(HomeSectionConfig cfg, Object error) {
    _gaveNothing[cfg.stableId] = cfg;
    _retryEmptySectionsSoon();
    if (!_silentTooLong(cfg.stableId)) return;
    final rows = _rowsForConfig(_rows, cfg).toList();
    _markOutdated(rows);
    final awake = _awakeSince;
    if (_asleep ||
        (awake != null && clock.now().difference(awake) < _failingTooLong)) {
      return;
    }
    // One word for all the rows of Seerr: it answers, it has no way in.
    final notConnected = error is _SeerrNotConnected;
    final name =
        rows.firstWhereOrNull((r) => r.items.isNotEmpty)?.title ??
        _placeholderForConfig(cfg)?.title ??
        cfg.type.serializedName;
    final reason = error.toString().replaceAll(
      RegExp(
        r"https?://\S+|(?<=host lookup: )'[^']*'|(?<=address = )[^,\s]+",
      ),
      '(adresse)',
    );
    MaTvReports.instance.report(
      MaTvReport(
        kind: 'error',
        where: 'accueil',
        message: notConnected
            ? 'Seerr : ce compte n\'est pas connecté'
            : '« $name » : pas de réponse depuis plus de 10 min\n$reason',
      ),
      key: notConnected
          ? 'accueil|seerr-connexion'
          : 'accueil|${cfg.stableId}',
    );
  }

  /// Whether a freshly fetched row gives way to the one already on screen.
  ///
  /// A section fetch only brings back the first page, so a row that paged while
  /// it was out would lose those pages and be handed straight back to the
  /// viewport to page in again. A row nobody paged takes the shorter answer,
  /// since that is how an item leaving a row reaches the screen.
  @visibleForTesting
  static bool keepsPagedRow({
    required bool pagedDuringLoad,
    required int existingItemCount,
    required int freshItemCount,
  }) => pagedDuringLoad && existingItemCount > freshItemCount;

  /// Whether the home has to load again because the server came back.
  ///
  /// Rows built while it was unreachable came from the downloads catalog, so
  /// they hold only what was downloaded. Connectivity reports every probe it
  /// runs, so only the crossing counts.
  /// When the last full load of every row started (null: never).
  DateTime? lastFullLoadAt;

  /// VJOD 5.3: coming back to the app reloads every row (a dozen seconds of
  /// work that slows the whole app down) only when the Home is older than
  /// [resumeFullRefreshAfter]; sooner, only « Continuer » and the next
  /// episodes are refreshed, the rows that can have changed.
  static const resumeFullRefreshAfter = Duration(minutes: 15);

  static bool resumeNeedsFullRefresh({DateTime? lastFullLoad, required DateTime now}) =>
      lastFullLoad == null || now.difference(lastFullLoad) >= resumeFullRefreshAfter;

  static bool reloadsOnReachability({
    required bool canReachServer,
    required bool couldReachServer,
  }) => canReachServer && !couldReachServer;

  /// [newSectionsOnly] loads just the sections that have no rows yet, such as
  /// the Seerr rows that show up once Seerr signs in, and leaves the others
  /// as they are.
  DateTime? _prewarmedAt;

  /// Loads home ahead of its screen, during the opening of a cold start.
  void prewarm() {
    _prewarmedAt = DateTime.now();
    unawaited(load());
  }

  /// True once when home was loaded ahead by [prewarm] within the last
  /// minute, so the screen doesn't start the same load again.
  bool consumePrewarm() {
    final at = _prewarmedAt;
    _prewarmedAt = null;
    return at != null &&
        DateTime.now().difference(at) < const Duration(minutes: 1);
  }

  /// Loads Home once as its screen opens. [asked] is what was asked for while
  /// the screen wasn't there: a [prewarm] already did the rest.
  Future<void> loadForScreen({({bool newSectionsOnly})? asked}) async {
    final prewarmed = consumePrewarm();
    if (prewarmed && asked == null) return;
    await load(
      preserveExisting: rows.isNotEmpty,
      newSectionsOnly: prewarmed && (asked?.newSectionsOnly ?? false),
    );
  }

  /// [lazily] leaves for later the sections whose row Home holds without
  /// showing it, as a Home painted from the disk always does
  /// ([_leaveUnseenForLater]).
  Future<void> load({
    bool preserveExisting = false,
    bool forceRefresh = false,
    bool newSectionsOnly = false,
    bool lazily = false,
  }) async {
    if (_disposedVjod) return;
    _checkAndTriggerDailyExternalRowsRefresh();
    if (_isLoading) {
      if (!preserveExisting && !newSectionsOnly && _rows.isNotEmpty) {
        // Kids Mode was just turned on: the rows of the load under way don't
        // stay on screen until it ends.
        _rows = const [];
        notifyListeners();
      }
      _reloadRequestedWhileLoading = true;
      _pendingReloadPreserveExisting =
          _pendingReloadPreserveExisting && preserveExisting;
      _pendingReloadForceRefresh =
          _pendingReloadForceRefresh || forceRefresh;
      _pendingReloadNewSectionsOnly =
          _pendingReloadNewSectionsOnly && newSectionsOnly;
      _pendingReloadLazily =
          _pendingReloadLazily && (lazily || newSectionsOnly);
      return;
    }
    newSectionsOnly = newSectionsOnly && _rows.isNotEmpty;
    if (newSectionsOnly) preserveExisting = true;
    _isLoading = true;
    if (!newSectionsOnly) {
      lastFullLoadAt = DateTime.now();
      _mediaBarViewModel.load(force: forceRefresh);
      _rowOffsets.clear();
      _multiServerRepo.clearOffsets();
      _rowsPagedThisLoad.clear();
      _emptyRetry?.cancel();
      _emptyRetry = null;
      _noteBackOnHome();
      _gaveNothing.clear();
      _emptyAskedAgain.clear();
    }
    notifyListeners();
    final kids = _kidsMode;
    try {
      var hydratedFromCache = false;
      if (_rows.isEmpty) {
        final cached = await _cacheStore.read(_homeCacheKey());
        if (cached != null && _rows.isEmpty && _kidsMode == kids) {
          // Nothing tells the age of what is on television: it never shows
          // under a filter, so no place waits for it there.
          _rows = activeParentalFilter.isActive
              ? [
                  for (final row in cached)
                    if (row.id != tvNowRowId) row,
                ]
              : cached;
          hydratedFromCache = true;
          StartupTimeline.mark('Rangées affichées (mémoire) : ${cached.length}');
          notifyListeners();
        }
        _firstRowsPending = !hydratedFromCache;
      }

      final activeConfigs = _prefs.activeHomeSectionConfigs;
      final fallbackUsed = activeConfigs.isEmpty;
      final configs = fallbackUsed
          ? const [
              HomeSectionConfig(
                type: HomeSectionType.resume,
                enabled: true,
                order: 0,
              ),
              HomeSectionConfig(
                type: HomeSectionType.nextUp,
                enabled: true,
                order: 1,
              ),
              HomeSectionConfig(
                type: HomeSectionType.latestMedia,
                enabled: true,
                order: 2,
              ),
            ]
          : activeConfigs;
      _otherServerRows = await _findOtherServerRows(configs);
      if (_disposedVjod) return;
      final showFavoritesRows = _prefs.get(
        UserPreferences.displayFavoritesRows,
      );
      final showCollectionsRows = _prefs.get(
        UserPreferences.displayCollectionsRows,
      );
      final showGenresRows = _prefs.get(UserPreferences.displayGenresRows);
      final showPlaylistsRows = _prefs.get(
        UserPreferences.displayPlaylistsRows,
      );
      final showAudioRows = _prefs.get(UserPreferences.displayAudioRows);
      final plugin = GetIt.instance<PluginSyncService>();
      final offer = _pluginOffer(plugin);
      // Right after a sign-in the server may not have said yet what it has.
      // What its plugin drew last time stays until it does: those rows used to
      // leave Home on a slow connection, and stay away until a full reload.
      final unanswered =
          plugin.answeredAt == null && (preserveExisting || hydratedFromCache);
      bool held(HomeSectionConfig c) =>
          unanswered &&
          (_drawsFromSeerr(c)
              ? !offer.seerr
              : c.type == HomeSectionType.seasonal &&
                    !offer.seasonal &&
                    _prefs.get(UserPreferences.seasonalRowEnabled)) &&
          _rowsForConfig(_rows, c).any((r) => r.items.isNotEmpty);
      final seerrPrefs = GetIt.instance<SeerrPreferences>();
      final showImdbRows = _isAnyImdbSectionEnabled();
      final showTmdbRows = _isAnyTmdbSectionEnabled();
      final showSinceYouWatched = _prefs.get(UserPreferences.displaySinceYouWatchedRows);
      final sinceYouWatchedNum = _prefs.get(UserPreferences.sinceYouWatchedNumRows).value;
      final showRewatch = _prefs.get(UserPreferences.displayRewatchRow);
      final showStudiosRows = _prefs.get(UserPreferences.displayStudiosRows);

      final offline = _isOffline;
      final visibleConfigsRaw = configs
          .where(
            (c) =>
                // When offline, only sections the downloads catalog can
                // answer are shown.
                (!offline || _isOfflineCapableSection(c)) &&
                _belongsToThisServer(c) &&
                (showFavoritesRows || !_isFavoriteSectionType(c.type)) &&
                (showCollectionsRows ||
                    !((c.isBuiltin && _isCollectionsSectionType(c.type)) ||
                        (c.isPluginDynamic &&
                            c.pluginSource ==
                                HomeSectionPluginSource.collections))) &&
                (showGenresRows ||
                    !((c.isBuiltin && _isGenresSectionType(c.type)) ||
                        (c.isPluginDynamic &&
                            c.pluginSource ==
                                HomeSectionPluginSource.genres))) &&
                (showStudiosRows || c.type != HomeSectionType.studios) &&
                (showPlaylistsRows ||
                    !((c.isBuiltin && _isPlaylistsSectionType(c.type)) ||
                        (c.isPluginDynamic &&
                            c.pluginSource ==
                                HomeSectionPluginSource.playlists))) &&
                (showAudioRows || !_isAudioSectionType(c.type)) &&
                (offer.seerr || !_drawsFromSeerr(c) || held(c)) &&
                (!_isSeerrSectionType(c.type) || seerrPrefs.isSeerrHomeRowEnabled(c.type)) &&
                (!_isImdbSectionType(c.type) || (showImdbRows && _isImdbSectionEnabled(c.type))) &&
                (!_isTmdbSectionType(c.type) || (showTmdbRows && _isTmdbSectionEnabled(c.type))) &&
                (c.type != HomeSectionType.radarrCalendar || _prefs.get(UserPreferences.enableRadarrCalendar)) &&
                (c.type != HomeSectionType.sonarrCalendar || _prefs.get(UserPreferences.enableSonarrCalendar)) &&
                (c.type.sinceYouWatchedRow == 0 || (showSinceYouWatched && c.type.sinceYouWatchedRow <= sinceYouWatchedNum)) &&
                (c.type != HomeSectionType.rewatch || showRewatch) &&
                (c.type != HomeSectionType.seasonal || offer.seasonal || held(c)),
          )
          .toList(growable: false);

      // Filter out plugin-dynamic rows that duplicate already-enabled built-ins
      // and collapse equivalent plugin-dynamic rows so only the first
      // configured plugin row in a duplicate group remains visible.
      final enabledBuiltinKeys = visibleConfigsRaw
          .where((c) => c.isBuiltin)
          .expand(_duplicateKeysForConfig)
          .toSet();
      final seenPluginKeys = <String>{};
      final visibleConfigs = visibleConfigsRaw
          .where((c) {
            if (!c.isPluginDynamic) return true;
            final duplicateKeys = _duplicateKeysForConfig(c);
            if (duplicateKeys.any(enabledBuiltinKeys.contains)) {
              return false;
            }
            final duplicatesExistingPlugin = duplicateKeys.any(
              seenPluginKeys.contains,
            );
            if (!duplicatesExistingPlugin) {
              seenPluginKeys.addAll(duplicateKeys);
            }
            return !duplicatesExistingPlugin;
          })
          .toList(growable: false);

      final sections = visibleConfigs
          .where((c) => c.isBuiltin)
          .map((c) => c.type)
          .toList();

      if (!sections.contains(HomeSectionType.mediaBar)) {
        _mediaBarViewModel.load(force: forceRefresh);
      }

      final merge = _prefs.effectiveMergeContinueWatchingNextUp;
      final effectiveConfigs = visibleConfigs
          .where(
            (c) => !(c.isBuiltin && merge && c.type == HomeSectionType.nextUp),
          )
          .toList();

      final nonResumeEffectiveConfigs = merge
          ? effectiveConfigs
                .where(
                  (c) => !(c.isBuiltin && c.type == HomeSectionType.resume),
                )
                .toList()
          : effectiveConfigs;

      // Without its own series row, the Top 10 switches between films and
      // series in place.
      _top10Switches = !effectiveConfigs.any(
        (c) => c.isBuiltin && c.type == HomeSectionType.top10Series,
      );

      final showMergedResume =
          merge &&
          effectiveConfigs.any(
            (c) => c.isBuiltin && c.type == HomeSectionType.resume,
          );
      _laidOutSections = effectiveConfigs;
      _offerAtLoad = offer;
      final waited = _awaitingPlugin;
      _awaitingPlugin = {
        for (final c in effectiveConfigs)
          if (held(c)) c.stableId,
      };

      final List<HomeSectionConfig> sectionsToLoad;
      if (newSectionsOnly) {
        sectionsToLoad = nonResumeEffectiveConfigs
            .where(
              (c) =>
                  !_awaitingPlugin.contains(c.stableId) &&
                  (waited.contains(c.stableId) ||
                      _gaveNothing.containsKey(c.stableId) ||
                      !_rows.any((r) => _rowBelongsToConfig(r, c))),
            )
            .toList();
      } else {
        _deferredSections.clear();
        sectionsToLoad = [];
        for (final (index, cfg) in nonResumeEffectiveConfigs.indexed) {
          if (_awaitingPlugin.contains(cfg.stableId)) continue;
          if (index >= _eagerSectionCount && _isDeferrable(cfg)) {
            _deferredSections[_deferKey(cfg)] = cfg;
          } else {
            sectionsToLoad.add(cfg);
          }
        }
      }

      if ((!preserveExisting && !hydratedFromCache) || _rows.isEmpty) {
        final placeholders = <HomeRow>[];
        for (final cfg in effectiveConfigs) {
          final placeholder = _placeholderForConfig(cfg);
          if (placeholder != null) {
            placeholders.add(placeholder);
          }
        }
        _rows = placeholders;
        notifyListeners();
      } else {
        final reconciledRows = _reconcilePreservedRows(
          effectiveConfigs,
          hydratedFromCache: hydratedFromCache,
        );
        if (!listEquals(_rows, reconciledRows)) {
          _rows = reconciledRows;
          notifyListeners();
        }
        if (lazily || hydratedFromCache || newSectionsOnly) {
          _leaveUnseenForLater(sectionsToLoad);
        }
      }
      // What was on when Home was saved is over: asked first, not after every
      // other row.
      unawaited(
        refreshLiveRows(
          olderThan: newSectionsOnly ? const Duration(minutes: 2) : null,
        ),
      );

      Future<void> loadConfigItem(HomeSectionConfig cfg) async {
        if (_disposedVjod) return;
        final kids = _kidsMode;
        List<HomeRow> sectionRows;
        var failed = false;
        try {
          sectionRows = await _loadConfig(cfg, forceRefresh: forceRefresh);
          if (_disposedVjod || _kidsMode != kids) return;
        } catch (e) {
          if (_disposedVjod || _kidsMode != kids) return;
          failed = true;
          debugPrint('[Home] Failed to load section $cfg: $e');
          _noteFailure(cfg, e);
          final hasVisibleRow = _rowsForConfig(
            _rows,
            cfg,
          ).any((r) => !r.isLoading);
          if (keepsRowsOnFailure(
            preserveExisting: preserveExisting,
            hydratedFromCache: hydratedFromCache,
            hasVisibleRow: hasVisibleRow,
          )) {
            return;
          }
          sectionRows = const <HomeRow>[];
        }
        // An empty answer from a discovery row that was showing titles is
        // most likely a source that didn't answer: the row stays, and the
        // section is asked again shortly.
        final empty = !failed && sectionRows.every((r) => r.items.isEmpty);
        final keepsRow =
            empty &&
            keepsRowsOnEmpty(
              type: cfg.type,
              hasVisibleRow: _rowsForConfig(_rows, cfg)
                  .any((r) => !r.isLoading && r.items.isNotEmpty),
            );
        if (!failed && !keepsRow) _noteAnswer(cfg);
        if (empty) {
          // The banner is drawn elsewhere: its section never has a row.
          if (!_emptyIsMeaningful.contains(cfg.type) &&
              cfg.type != HomeSectionType.mediaBar) {
            _gaveNothing[cfg.stableId] = cfg;
            if (keepsRow || _emptyAskedAgain.add(cfg.stableId)) {
              _retryEmptySectionsSoon();
            }
          }
          if (keepsRow) {
            // Nothing proves a failure: the row says it, the reports don't.
            if (_silentTooLong(cfg.stableId)) {
              _markOutdated(_rowsForConfig(_rows, cfg));
            }
            return;
          }
        }
        final currentConfigs = _prefs.activeHomeSectionConfigs;
        final isStillActive = currentConfigs.any((c) => c.stableId == cfg.stableId);
        if (!isStillActive) return;
        // Cleanup runs even when the load failed, so the section's loading
        // placeholder is cleared instead of spinning forever.
        final loadedRows = sectionRows
            .map(
              (r) => r.copyWith(
                items: _filterEmptyElements(r.items),
                fetchedAt: clock.now(),
              ),
            )
            .where(
              (r) => r.items.isNotEmpty || r.rowType == HomeRowType.liveTv,
            )
            .map((freshRow) {
              final existing = _rows.firstWhereOrNull(
                (r) => r.id == freshRow.id,
              );
              if (existing == null) return freshRow;
              if (keepsPagedRow(
                pagedDuringLoad: _rowsPagedThisLoad.contains(freshRow.id),
                existingItemCount: existing.items.length,
                freshItemCount: freshRow.items.length,
              )) {
                return existing;
              }
              return freshRow;
            })
            .toList();
        final placeholder = _placeholderForConfig(cfg);
        if (placeholder != null && !failed) {
          if (loadedRows.isEmpty) {
            _emptySectionIds.add(placeholder.id);
          } else {
            _emptySectionIds.remove(placeholder.id);
          }
        }
        final loadedIds = loadedRows.map((r) => r.id).toSet();
        // Find the row that immediately follows this section's placeholder /
        // existing rows, so we can re-anchor after removals.

        String? anchorId;
        {
          // Walk forward past the section's current rows to find the next
          // sibling row that won't be removed.
          bool pastSection = false;
          for (final r in _rows) {
            final willRemove =
                (placeholder != null && r.id == placeholder.id) ||
                loadedIds.contains(r.id) ||
                (_rowBelongsToConfig(r, cfg) && !_liveRowIds.contains(r.id));
            if (willRemove) {
              pastSection = true;
            } else if (pastSection) {
              anchorId = r.id;
              break;
            }
          }
          // It came back empty earlier, which took its place off Home too.
          if (!pastSection && placeholder != null) {
            final place = _placeFor(cfg);
            if (place != null && place < _rows.length) {
              anchorId = _rows[place].id;
            }
          }
        }
        // A row that wasn't already on screen with something in it is one
        // the viewer waited for.
        for (final r in loadedRows) {
          if (r.items.isEmpty) continue;
          final before = _rows.firstWhereOrNull((x) => x.id == r.id);
          if (before == null || before.items.isEmpty) {
            StartupTimeline.mark('Rangée arrivée : ${r.title}');
          }
        }
        final newRows = List<HomeRow>.from(_rows);
        newRows.removeWhere(
          (r) =>
              (placeholder != null && r.id == placeholder.id) ||
              loadedIds.contains(r.id) ||
              // Also clear any stale rows that belonged to this section from a
              // prior load but were not included in the fresh result. This
              // prevents phantom rows when the section's row-set changes
              // (e.g. library added/removed, latestItemsExcludes updated).
              // The live rows come and go on their own.
              (_rowBelongsToConfig(r, cfg) && !_liveRowIds.contains(r.id)),
        );

        if (loadedRows.isNotEmpty) {
          final insertIndex = anchorId != null
              ? newRows.indexWhere((r) => r.id == anchorId)
              : -1;
          if (insertIndex < 0) {
            newRows.addAll(loadedRows);
          } else {
            newRows.insertAll(insertIndex, loadedRows);
          }
        }
        _rows = newRows;
        _notifyRowArrived();
      }

      // The merged row is the one a viewer checks first, so it doesn't wait
      // behind every other section while its cached copy sits on screen.
      if (showMergedResume) {
        unawaited(
          _loadResumeAndNextUpInBackground()
              .then((_) => _refreshIptvResume())
              .then((_) => refreshReplay()),
        );
      }

      _loadDeferredSection = loadConfigItem;
      final (:seen, :rest) = _seenFirst(sectionsToLoad);
      await mapBounded<HomeSectionConfig, void>(seen, 3, loadConfigItem);
      if (_disposedVjod) return;
      if (rest.isNotEmpty) StartupTimeline.mark('Rangées à l’écran chargées');
      // Kept without waiting for the hidden rows: Home closed before them
      // would start from nothing again.
      if (_firstRowsPending) {
        _firstRowsPending = false;
        if (_kidsMode == kids) _saveRowCache();
      }
      await mapBounded<HomeSectionConfig, void>(rest, 3, loadConfigItem);
      if (_disposedVjod) return;

      // Otherwise these rows are the other side's, and a load follows.
      if (_kidsMode == kids) _saveRowCache();
      // The Replay row comes with « Continuer », whatever its form; without
      // it, it still finds its place.
      if (!showMergedResume && !_rows.any((r) => r.id == replayRowId)) {
        unawaited(refreshReplay());
      }
      unawaited(refreshLiveRows(olderThan: const Duration(minutes: 2)));
      unawaited(StartupTimeline.finish('Toutes les rangées chargées'));
      _topShelf.update(_rows);
      _watchNext.update(_rows);
      _tvChannels.update();
    } finally {
      _isLoading = false;
      _rowBatchTimer?.cancel();
      _rowBatchTimer = null;
      notifyListeners();
      if (_reloadRequestedWhileLoading) {
        final nextPreserveExisting = _pendingReloadPreserveExisting;
        final nextForceRefresh = _pendingReloadForceRefresh;
        final nextNewSectionsOnly = _pendingReloadNewSectionsOnly;
        final nextLazily = _pendingReloadLazily;
        _reloadRequestedWhileLoading = false;
        _pendingReloadPreserveExisting = true;
        _pendingReloadForceRefresh = false;
        _pendingReloadNewSectionsOnly = true;
        _pendingReloadLazily = true;
        await load(
          preserveExisting: nextPreserveExisting,
          forceRefresh: nextForceRefresh,
          newSectionsOnly: nextNewSectionsOnly,
          lazily: nextLazily,
        );
      }
    }
  }

  bool get hasDeferredSections => _deferredSections.isNotEmpty;

  /// Loads the deferred sections behind [nearRows], the rows on or near the
  /// screen.
  void loadSectionsNear(Iterable<HomeRow> nearRows) {
    if (_loadDeferredSection == null) return;
    _loadDue([
      for (final row in nearRows) ?_deferredSections.remove(row.id),
    ], 3);
  }

  /// Loads [due] alone, outside of a [load], [atOnce] at a time.
  void _loadDue(List<HomeSectionConfig> due, int atOnce) {
    final loadSection = _loadDeferredSection;
    if (due.isEmpty || loadSection == null || _disposedVjod) return;
    unawaited(
      mapBounded<HomeSectionConfig, void>(due, atOnce, loadSection)
          .then((_) => _saveRowCache()),
    );
  }

  /// Puts off the sections of [due] whose row nobody sees: hidden by the
  /// viewer, or behind « Plus d'idées ». The row keeps what it held, so
  /// neither the count on that card nor « Ranger l'Accueil » changes, and it
  /// loads once it comes near the screen.
  void _leaveUnseenForLater(List<HomeSectionConfig> due) {
    final shown = {?bannerRow?.id, for (final row in homeRows) row.id};
    final unseen = {
      for (final row in rows)
        if (row.items.isNotEmpty && !shown.contains(row.id)) row.id,
    };
    if (unseen.isEmpty) return;
    due.removeWhere((cfg) {
      if (_loadsUnseen.contains(cfg.type) ||
          _emptyIsMeaningful.contains(cfg.type)) {
        return false;
      }
      final held = _rowsForConfig(_rows, cfg);
      if (held.length != 1 || !unseen.contains(held.single.id)) return false;
      _deferredSections[held.single.id] = cfg;
      return true;
    });
  }

  /// [due] in the order Home shows their rows, split between those on screen
  /// and the rest: behind « Plus d'idées », or hidden by the viewer. On a
  /// first opening nothing is held back, and the twenty rows nobody sees
  /// loaded alongside the eight that are waited for. A section with no row to
  /// stand for it, or whose row waits unseen as it was empty last time, goes
  /// with the one it follows.
  ({List<HomeSectionConfig> seen, List<HomeSectionConfig> rest}) _seenFirst(
    List<HomeSectionConfig> due,
  ) {
    final onScreen = [?bannerRow, ...homeRows];
    var last = -1;
    final ranked = <({HomeSectionConfig cfg, int rank, int at})>[];
    for (final (at, cfg) in due.indexed) {
      // The banner claims rows it never builds.
      if (cfg.type != HomeSectionType.mediaBar &&
          _rows.any(
            (row) =>
                _rowBelongsToConfig(row, cfg) &&
                !_isEmptySectionPlaceholder(row),
          )) {
        final place = onScreen.indexWhere(
          (row) => _rowBelongsToConfig(row, cfg),
        );
        last = place < 0 ? onScreen.length : place;
      }
      ranked.add((cfg: cfg, rank: last, at: at));
    }
    ranked.sort((a, b) {
      final byRank = a.rank.compareTo(b.rank);
      return byRank != 0 ? byRank : a.at.compareTo(b.at);
    });
    return (
      seen: [
        for (final r in ranked)
          if (r.rank < onScreen.length) r.cfg,
      ],
      rest: [
        for (final r in ranked)
          if (r.rank >= onScreen.length) r.cfg,
      ],
    );
  }

  /// Sections that load whether or not their rows show. Some draw a row per
  /// library or per title, and one of those could be new; the others do more
  /// than fill their row, like « Pour toi » and its questionnaire.
  static const _loadsUnseen = {
    HomeSectionType.latestMedia,
    HomeSectionType.recentlyReleased,
    HomeSectionType.seerrBecause,
    HomeSectionType.seerrForYou,
    HomeSectionType.mediaBar,
    HomeSectionType.libraryTilesSmall,
    HomeSectionType.libraryButtons,
  };

  /// Single row sections, which a layout can hold hundreds of, and whose row
  /// takes the section's id. Only those: a section with no placeholder row
  /// (VJOD's, among others) would never be scrolled near, so never load.
  static bool _isDeferrable(HomeSectionConfig cfg) =>
      cfg.isPluginDynamic && (cfg.pluginSection?.isNotEmpty ?? false);

  /// The key a deferred section waits under: the id of the row standing in
  /// for it, which is what the screen reports when it nears that row.
  String _deferKey(HomeSectionConfig cfg) =>
      cfg.isPluginDynamic
      ? cfg.stableId
      : (_placeholderForSection(cfg.type)?.id ?? cfg.stableId);

  /// Repaints the watched ticks on the rows already built, without refetching
  /// them. The home screen drives this so the listener lives and dies with the
  /// widget rather than with this singleton.
  void applyUserDataChanges() {
    List<HomeRow>? rows;
    for (var i = 0; i < _rows.length; i++) {
      final patched = userDataSync.applyAll(_rows[i].items);
      if (identical(patched, _rows[i].items)) continue;
      rows ??= List<HomeRow>.of(_rows);
      rows[i] = _rows[i].copyWith(items: patched);
    }
    if (rows == null) return;
    _rows = rows;
    notifyListeners();
  }

  List<HomeRow> _reconcilePreservedRows(
    List<HomeSectionConfig> effectiveConfigs, {
    bool hydratedFromCache = false,
  }) {
    final currentRows = _rows;
    final reconciledRows = <HomeRow>[];

    for (final cfg in effectiveConfigs) {
      final existingRows = _rowsForConfig(currentRows, cfg);
      if (existingRows.isNotEmpty) {
        reconciledRows.addAll(existingRows);
        continue;
      }

      final placeholder = _placeholderForConfig(cfg);
      if (placeholder != null) {
        // The cache holds every section that had something to show, apart
        // from rows too short lived to keep. A deferred section may never
        // have loaded, and hiding it would keep Home from scrolling near it.
        if (hydratedFromCache &&
            !HomeRowCacheStore.isTimeBound(placeholder.rowType) &&
            !_deferredSections.containsKey(_deferKey(cfg))) {
          _emptySectionIds.add(placeholder.id);
        }
        reconciledRows.add(placeholder);
      }
    }

    // What is on now goes by « Continuer », but shows without it too: it
    // stays after the row it follows.
    String? above;
    for (final row in currentRows) {
      if (_liveRowIds.contains(row.id) &&
          row.items.isNotEmpty &&
          !reconciledRows.any((r) => r.id == row.id)) {
        final at = reconciledRows.indexWhere((r) => r.id == above);
        reconciledRows.insert(at + 1, row);
      }
      if (reconciledRows.any((r) => r.id == row.id)) above = row.id;
    }

    return reconciledRows;
  }

  List<HomeRow> _rowsForConfig(List<HomeRow> rows, HomeSectionConfig cfg) {
    return rows
        .where((row) => _rowBelongsToConfig(row, cfg))
        .toList(growable: false);
  }

  /// The sections the last [load] laid Home out with, in the viewer's order.
  List<HomeSectionConfig> _laidOutSections = const [];

  /// Where the main row of the section [type] goes when Home has none, as
  /// once « Continuer » came back empty: above what is left of the section,
  /// or above the sections that follow it. Null when Home doesn't show the
  /// section, so nothing brings back a row the viewer turned off.
  int? _placeForSection(HomeSectionType type) =>
      _placeFor(HomeSectionConfig(type: type));

  int? _placeFor(HomeSectionConfig section) {
    final at = _laidOutSections.indexWhere(
      (c) => c.stableId == section.stableId,
    );
    if (at < 0) return null;
    // The media bar claims rows without ever building one.
    final below = _laidOutSections
        .skip(at + 1)
        .where((c) => c.type != HomeSectionType.mediaBar);
    var place = _rows.indexWhere(
      (row) => below.any((c) => _rowBelongsToConfig(row, c)),
    );
    if (place < 0) place = _rows.length;
    while (place > 0 &&
        _rowBelongsToConfig(_rows[place - 1], _laidOutSections[at])) {
      place--;
    }
    return place;
  }

  List<AggregatedItem> _filterEmptyElements(List<AggregatedItem> items) {
    return items.where((item) {
      if (item.type == 'BoxSet' || item.type == 'Playlist') {
        if (item.childCount == 0 || item.recursiveItemCount == 0) {
          return false;
        }
      }
      return true;
    }).toList();
  }

  /// The section in [configs] that built [row], or null when none of them did.
  ///
  /// Built-in rows are keyed by what they show rather than by their section's
  /// stable id, so this asks each section the same question the row
  /// reconciliation asks.
  static HomeSectionConfig? sectionConfigForRow(
    HomeRow row,
    List<HomeSectionConfig> configs,
  ) {
    // The merged calendar comes from the Radarr section when that one is on
    // and from the Sonarr section otherwise, the way the two loaders split it.
    if (row.id == 'merged_calendar') {
      return configs.firstWhereOrNull(
            (c) =>
                c.isBuiltin &&
                c.enabled &&
                c.type == HomeSectionType.radarrCalendar,
          ) ??
          configs.firstWhereOrNull(
            (c) => c.isBuiltin && c.type == HomeSectionType.sonarrCalendar,
          );
    }
    // The media bar matches recently released rows too, but it never builds
    // a row of its own.
    return configs.firstWhereOrNull(
      (c) => c.type != HomeSectionType.mediaBar && _rowBelongsToConfig(row, c),
    );
  }

  static bool _rowBelongsToConfig(HomeRow row, HomeSectionConfig cfg) {
    if (cfg.isPluginDynamic) {
      return row.id == cfg.stableId;
    }

    switch (cfg.type) {
      case HomeSectionType.resume:
        return row.rowType == HomeRowType.resume ||
            row.id == iptvResumeRowId ||
            row.id == replayRowId ||
            row.id == tvNowRowId ||
            row.id == sportLiveRowId ||
            row.id == recordingsRowId;
      case HomeSectionType.resumeAudio:
        return row.rowType == HomeRowType.resumeAudio;
      case HomeSectionType.nextUp:
        return row.rowType == HomeRowType.nextUp;
      case HomeSectionType.latestMedia:
        // Only claim rows that belong to the built-in latest-media section.
        // Plugin-dynamic rows (per-collection, per-playlist, etc.) have IDs
        // starting with 'pluginDynamic:' and must NOT be claimed here.
        return row.rowType == HomeRowType.latestMedia &&
            !row.id.startsWith('pluginDynamic:') &&
            !row.id.startsWith('sinceYouWatched') &&
            row.id != 'rewatch';
      case HomeSectionType.favoriteMovies:
      case HomeSectionType.favoriteSeries:
      case HomeSectionType.favoriteEpisodes:
      case HomeSectionType.favoritePeople:
      case HomeSectionType.favoriteArtists:
      case HomeSectionType.favoriteMusicVideos:
      case HomeSectionType.favoriteAlbums:
      case HomeSectionType.favoriteSongs:
        return row.rowType == HomeRowType.favorites &&
            row.id == _favoriteRowIdForSection(cfg.type);
      case HomeSectionType.collections:
        // Only claim the single aggregated collections row (id == 'collections').
        // Individual per-collection plugin rows have stableId-based IDs and
        // must NOT be claimed by the built-in section.
        return row.rowType == HomeRowType.collections &&
            !row.id.startsWith('pluginDynamic:');
      case HomeSectionType.genres:
        return row.rowType == HomeRowType.genres &&
            !row.id.startsWith('pluginDynamic:');
      case HomeSectionType.studios:
        return row.rowType == HomeRowType.studios &&
            !row.id.startsWith('pluginDynamic:');
      case HomeSectionType.libraryTilesSmall:
        return row.rowType == HomeRowType.libraryTiles;
      case HomeSectionType.libraryButtons:
        return row.rowType == HomeRowType.libraryTilesSmall;
      case HomeSectionType.playlists:
        return row.rowType == HomeRowType.playlists &&
            !row.id.startsWith('pluginDynamic:');
      case HomeSectionType.audioArtists:
        return row.rowType == HomeRowType.audioArtists;
      case HomeSectionType.audioAlbums:
        return row.rowType == HomeRowType.audioAlbums;
      case HomeSectionType.audioPlaylists:
        return row.rowType == HomeRowType.audioPlaylists;
      case HomeSectionType.liveTv:
        return row.rowType == HomeRowType.liveTv ||
            (row.rowType == HomeRowType.liveTvOnNow && row.id != 'onNow') ||
            row.rowType == HomeRowType.liveTvFavorites;
      case HomeSectionType.onNow:
        return row.rowType == HomeRowType.liveTvOnNow && row.id == 'onNow';
      case HomeSectionType.activeRecordings:
        return row.rowType == HomeRowType.activeRecordings;
      case HomeSectionType.seerrForYou:
        return row.id == forYouRowId;
      case HomeSectionType.seerrMyRequests:
        return row.id == myRequestsRowId;
      case HomeSectionType.seerrSagas:
        return row.id == sagaRowId;
      case HomeSectionType.seerrGems:
        return row.id == gemsRowId;
      case HomeSectionType.vjodUnwatchedGems:
      case HomeSectionType.vjodShortGems:
      case HomeSectionType.vjodMindBenders:
      case HomeSectionType.vjodThemeOfDay:
      case HomeSectionType.vjodMiniSeries:
      case HomeSectionType.vjodFeelGood:
      case HomeSectionType.vjodEpic:
      case HomeSectionType.vjodBinge:
      case HomeSectionType.vjodMood:
      case HomeSectionType.vjodOutsideHabits:
      case HomeSectionType.vjodAmbianceOfDay:
        return row.id == cfg.type.serializedName;
      case HomeSectionType.seerrUpcoming:
        return row.id == upcomingRowId;
      case HomeSectionType.familyNight:
        return row.id == familyRowId;
      case HomeSectionType.seerrBecause:
        return row.id.startsWith(becauseRowIdPrefix);
      case HomeSectionType.top10Movies:
        return row.id == top10MoviesRowId;
      case HomeSectionType.top10Series:
        return row.id == top10SeriesRowId;
      case HomeSectionType.frenchMovies:
        return row.id == frenchMoviesRowId;
      case HomeSectionType.frenchSeries:
        return row.id == frenchSeriesRowId;
      case HomeSectionType.frenchClassics:
        return row.id == frenchClassicsRowId;
      case HomeSectionType.surprise:
        return row.id == surpriseRowId;
      case HomeSectionType.seerrShortcuts:
        return row.id == 'seerr_shortcuts';
      case HomeSectionType.seerrRecentRequests:
        return row.id == 'seerr_recent_requests';
      case HomeSectionType.seerrWatchlist:
        return row.id == 'seerr_watchlist';
      case HomeSectionType.seerrRecentlyAdded:
        return row.id == 'seerr_recently_added';
      case HomeSectionType.seerrPopularMovies:
        return row.id == 'seerr_popular_movies';
      case HomeSectionType.seerrUpcomingMovies:
        return row.id == 'seerr_upcoming_movies';
      case HomeSectionType.seerrPopularSeries:
        return row.id == 'seerr_popular_series';
      case HomeSectionType.seerrUpcomingSeries:
        return row.id == 'seerr_upcoming_series';
      case HomeSectionType.seerrTrending:
        return row.id == 'seerr_trending';
      case HomeSectionType.seerrMovieGenres:
        return row.id == 'seerr_movie_genres';
      case HomeSectionType.seerrStudios:
        return row.id == 'seerr_studios';
      case HomeSectionType.seerrSeriesGenres:
        return row.id == 'seerr_series_genres';
      case HomeSectionType.seerrNetworks:
        return row.id == 'seerr_networks';
      case HomeSectionType.imdbTop250Movies:
        return row.id == 'imdb_top_250_movies';
      case HomeSectionType.imdbTop250TvShows:
        return row.id == 'imdb_top_250_tv_shows';
      case HomeSectionType.imdbMostPopularMovies:
        return row.id == 'imdb_most_popular_movies';
      case HomeSectionType.imdbMostPopularTvShows:
        return row.id == 'imdb_most_popular_tv_shows';
      case HomeSectionType.imdbLowestRatedMovies:
        return row.id == 'imdb_lowest_rated_movies';
      case HomeSectionType.imdbTopEnglishMovies:
        return row.id == 'imdb_top_english_movies';
      case HomeSectionType.tmdbPopularMovies:
        return row.id == 'tmdb_popular_movies';
      case HomeSectionType.tmdbTopRatedMovies:
        return row.id == 'tmdb_top_rated_movies';
      case HomeSectionType.tmdbNowPlayingMovies:
        return row.id == 'tmdb_now_playing_movies';
      case HomeSectionType.tmdbUpcomingMovies:
        return row.id == 'tmdb_upcoming_movies';
      case HomeSectionType.tmdbPopularTv:
        return row.id == 'tmdb_popular_tv';
      case HomeSectionType.tmdbTopRatedTv:
        return row.id == 'tmdb_top_rated_tv';
      case HomeSectionType.tmdbAiringTodayTv:
        return row.id == 'tmdb_airing_today_tv';
      case HomeSectionType.tmdbOnTheAirTv:
        return row.id == 'tmdb_on_the_air_tv';
      case HomeSectionType.tmdbTrendingMovieDaily:
        return row.id == 'tmdb_trending_movie_daily';
      case HomeSectionType.tmdbTrendingMovieWeekly:
        return row.id == 'tmdb_trending_movie_weekly';
      case HomeSectionType.tmdbTrendingTvDaily:
        return row.id == 'tmdb_trending_tv_daily';
      case HomeSectionType.tmdbTrendingTvWeekly:
        return row.id == 'tmdb_trending_tv_weekly';
      case HomeSectionType.tmdbTrendingAllWeekly:
        return row.id == 'tmdb_trending_all_weekly';
      case HomeSectionType.radarrCalendar:
        return row.id == 'radarr_calendar';
      case HomeSectionType.sonarrCalendar:
        return row.id == 'sonarr_calendar';
      case HomeSectionType.seasonal:
        return row.id == 'seasonal';
      case HomeSectionType.mediaBar:
      case HomeSectionType.recentlyReleased:
        return row.rowType == HomeRowType.recentlyReleased;
      case HomeSectionType.sinceYouWatched1:
      case HomeSectionType.sinceYouWatched2:
      case HomeSectionType.sinceYouWatched3:
      case HomeSectionType.sinceYouWatched4:
      case HomeSectionType.sinceYouWatched5:
        final idx = cfg.type.sinceYouWatchedRow;
        return row.rowType == HomeRowType.latestMedia && row.id == 'sinceYouWatched$idx';
      case HomeSectionType.rewatch:
        return row.rowType == HomeRowType.latestMedia && row.id == 'rewatch';
      case HomeSectionType.resumeBook:
      case HomeSectionType.none:
        return false;
    }
  }

  Future<void> refresh({
    bool preserveExisting = true,
    bool newMediaBar = false,
    bool newSectionsOnly = false,
    bool lazily = false,
  }) async {
    if (newMediaBar) unawaited(_mediaBarViewModel.load(force: true));
    await load(
      preserveExisting: preserveExisting,
      newSectionsOnly: newSectionsOnly,
      lazily: lazily,
    );
  }

  /// Lightweight refresh for returning to home from a pushed route. Viewing or
  /// playing an item only changes the resume and next-up rows, so this refetches
  /// just those and updates them in place, leaving every other row (and its
  /// pagination, scroll, and focus state) untouched. A full [refresh] still runs
  /// on the Home button, pull-to-refresh, cold start, and periodic refresh.
  Future<void> refreshResumeAndNextUp() async {
    // A full load already covers these rows, so don't compete with it.
    if (_isLoading) return;
    unawaited(_refreshIptvResume().then((_) => refreshReplay()));

    if (_prefs.effectiveMergeContinueWatchingNextUp) {
      await _loadResumeAndNextUpInBackground();
      return;
    }

    if (_bgResumeRefreshInFlight) return;
    _bgResumeRefreshInFlight = true;
    try {
      await Future.wait([
        _refreshRowInPlace(
          HomeSectionType.resume,
          () => _multiServerEnabled
              ? _multiServerRepo.getAggregatedResume()
              : _dataSource.loadResume(_serverId),
          _prefs.filterContinueWatching,
        ),
        _refreshRowInPlace(
          HomeSectionType.nextUp,
          () => _multiServerEnabled
              ? _multiServerRepo.getAggregatedNextUp()
              : _dataSource.loadNextUp(_serverId),
          _prefs.filterNextUp,
        ),
        _refreshRowInPlace(
          HomeSectionType.resumeAudio,
          () => _multiServerEnabled
              ? _multiServerRepo.getAggregatedResumeAudio()
              : _dataSource.loadResumeAudio(_serverId),
          _prefs.filterContinueWatching,
        ),
      ]);
    } finally {
      _bgResumeRefreshInFlight = false;
    }
    if (_disposedVjod) return;
    _saveRowCache();
    _topShelf.update(_rows);
    _watchNext.update(_rows);
    _tvChannels.update();
  }

  static const iptvResumeRowId = 'iptv_resume';

  /// On an IPTV card of the row: what to open (`kind`, `id`, `name`,
  /// `poster`, `tmdb`, `ext`).
  static const iptvResumeKey = homeResumeKey;

  /// What Kids Mode lets a child carry on with. The provider's catalogue has
  /// no ratings, so none of its films or series; of the replays, only those
  /// on the children's page, since any other may be the parent's.
  static Future<List<IptvProgress>> _fitForKids(List<IptvProgress> list) async {
    final replays = [
      for (final p in list)
        if (p.kind == 'replay') p,
    ];
    if (replays.isEmpty) return const [];
    final page = await MaTvReplay().pageSaved(kids: true);
    if (page == null) return const [];
    final ids = {
      for (final item in [
        ...page.hero,
        ...page.selection,
        for (final row in page.rows) ...row.items,
      ])
        item.id,
    };
    return [
      for (final p in replays)
        if (ids.contains(p.id)) p,
    ];
  }

  /// Ma TV efface un enregistrement au bout de quelques jours, pas sa place :
  /// [list] sans ceux qui n'existent plus. [ask] n'est appelé que s'il y en
  /// a ; sans réponse rapide, tout reste. [forget] : ceux dont la place ne
  /// sert plus, et prendrait celle d'un vrai titre dans la liste de Ma TV.
  @visibleForTesting
  static Future<List<IptvProgress>> withoutDeletedRecordings(
    List<IptvProgress> list,
    Future<MaTvRecordings?> Function() ask, {
    void Function(IptvProgress place)? forget,
  }) async {
    if (list.every((p) => p.recording == null)) return list;
    final recs = await ask().timeout(const Duration(milliseconds: 1500), onTimeout: () => null);
    if (recs == null) return list;
    // Une liste vide peut être un accroc de Ma TV : rien n'est oublié.
    if (recs.items.isNotEmpty) {
      final known = {for (final r in recs.items) r.id};
      for (final p in list) {
        if (p.recording != null && !known.contains(p.recording)) forget?.call(p);
      }
    }
    final there = {for (final r in recs.items) if (r.playable) r.id};
    return [
      for (final p in list)
        if (p.recording == null || there.contains(p.recording)) p,
    ];
  }

  /// « Replay · reste 12 min » ; un enregistrement en cours n'a pas de reste.
  @visibleForTesting
  static String resumeReplayLine(IptvProgress p) {
    final what = p.recording == null ? 'Replay' : 'Enregistrement';
    if (p.duration <= Duration.zero) return what;
    return '$what · reste ${(p.duration - p.position).inMinutes.clamp(1, 999)} min';
  }

  /// The IPTV films and series this profile has under way (Ma TV keeps them
  /// on the seedbox), as cards; a press picks up where it was left.
  Future<HomeRow?> _loadIptvResumeRow() async {
    final List<IptvProgress> list;
    try {
      final all = await IptvProgressStore.list().timeout(
        const Duration(seconds: 6),
        onTimeout: () => const <IptvProgress>[],
      );
      list = _prefs.get(UserPreferences.kidsModeEnabled)
          ? await _fitForKids(all)
          : await withoutDeletedRecordings(
              all,
              () => MaTvRecorder().list(),
              forget: (p) => unawaited(IptvProgressStore.remove(p.kind, p.id)),
            );
    } catch (_) {
      return null;
    }
    AggregatedItem replayCard(IptvProgress p) => AggregatedItem(
      id: 'iptv-replay-${p.id}',
      serverId: 'seerr',
      rawData: {
        'Name': p.name,
        'Type': 'Folder',
        'Overview': '',
        'BackdropPath': p.poster,
        vjodWhyKey: resumeReplayLine(p),
        'UserData': {'PlayedPercentage': p.fraction * 100, 'LastPlayedDate': p.at.toUtc().toIso8601String()},
        iptvResumeKey: {'kind': 'replay', 'id': p.id, 'name': p.name, 'poster': p.poster},
      },
    );
    final cards = [
      for (final p in list)
        if (p.kind == 'replay')
          if (p.resumable) replayCard(p) else ...const <AggregatedItem>[]
        else
          AggregatedItem(
            id: p.tmdb.isNotEmpty ? p.tmdb : 'iptv-${p.kind}-${p.id}',
            serverId: 'seerr',
            rawData: {
              'Name': p.isSeries && p.season > 0
                  ? '${p.name} · S${p.season} É${p.episode}'
                  : p.name,
              'Type': p.isSeries ? 'Series' : 'Movie',
              'PosterPath': p.poster,
              'SeerrMediaType': p.isSeries ? 'tv' : 'movie',
              'UserData': {
                if (!p.done) 'PlayedPercentage': p.fraction * 100,
                'LastPlayedDate': p.at.toUtc().toIso8601String(),
              },
              iptvResumeKey: {
                'kind': p.kind,
                'id': p.id,
                'name': p.name,
                'poster': p.poster,
                'tmdb': p.tmdb,
                'ext': p.ext,
              },
            },
          ),
    ];
    // VJOD 5.50 : les parties de jeux de la semaine rejoignent la même
    // rangée, et donc « Continuer » (pas en mode enfant, comme l'onglet Jeux).
    final games = _prefs.get(UserPreferences.kidsModeEnabled)
        ? const <RecentGame>[]
        : recentGamesForHome(readRecentGames(), DateTime.now());
    for (final g in games) {
      final ids = gameIdsFromRoute(g.route);
      String cover = '';
      if (ids != null) {
        try {
          cover = gamesApiForLibrary(ids.$1)?.thumbUrl(libraryId: ids.$1, gameId: ids.$2) ?? '';
        } catch (_) {}
      }
      cards.add(AggregatedItem(
        id: 'jeu-${g.route}',
        serverId: 'seerr',
        rawData: {
          'Name': g.title,
          'Type': 'Folder',
          'Overview': '',
          'PosterPath': cover,
          vjodWhyKey: 'Jeu · reprendre la partie',
          'UserData': {'LastPlayedDate': g.at!.toUtc().toIso8601String()},
          iptvResumeKey: {
            'kind': 'game',
            'route': g.route,
            'name': g.title,
            'poster': cover,
            'system': g.system,
          },
        },
      ));
    }
    final replays = list.where((p) => p.kind == 'replay' && p.resumable).length;
    if (cards.isEmpty) return null;
    return _seerrRow(
      iptvResumeRowId,
      games.length == cards.length
          ? 'Reprendre une partie'
          : replays == 0
          ? 'Reprendre (IPTV)'
          : replays == cards.length
          ? 'Reprendre (replay)'
          : 'Reprendre (IPTV et replay)',
      cards,
      totalCount: cards.length,
    );
  }

  static const replayRowId = 'vjod_replay';

  /// VJOD 5.33, from the mock-up: « En ce moment à la télé » (Ma TV, the
  /// favourite and recent channels' programmes on now) and « Sport en
  /// direct » (only while a followed team plays). A card carries the
  /// channels of its row and its place, so a press zaps among them.
  static const tvNowRowId = 'vjod_tv_now';
  static const sportLiveRowId = 'vjod_sport_live';
  static const tvNowKey = 'VjodTvNow';

  /// Ce que dessine la carte « en direct » de l'Accueil.
  static const liveImageKey = 'VjodLiveImage';
  static const liveLogoKey = 'VjodLiveLogo';
  static const liveChannelKey = 'VjodLiveChannel';
  static const liveStatusKey = 'VjodLiveStatus';

  Future<HomeRow?> _loadTvNowRow() async {
    if (_prefs.get(UserPreferences.kidsModeEnabled)) return null;
    final client = MaTvClient();
    if (!client.isConfigured) return null;
    try {
      final ids = <String>{...MaTvMemory.favorites, ...MaTvMemory.recent}.toList();
      List<MaTvChannel>? chans;
      var answered = true;
      if (ids.isNotEmpty) {
        chans = await client.channelsByIds(ids).timeout(const Duration(seconds: 8), onTimeout: () => null);
        answered = chans != null;
      }
      final now = DateTime.now();
      // Tes chaînes d'abord ; s'il y en a peu, le premier thème complète.
      if (directNowRow(chans ?? const [], now).length < 6) {
        final cats = await client.categories().timeout(const Duration(seconds: 8), onTimeout: () => null);
        answered = answered && cats != null;
        final themes = directThemes(cats ?? const [], hasFavorites: false, hasRecent: false);
        if (themes.isNotEmpty) {
          final more = await client.channels(themes.first.id).timeout(const Duration(seconds: 8), onTimeout: () => null);
          answered = answered && more != null;
          final seen = {for (final c in chans ?? const <MaTvChannel>[]) c.id};
          chans = [...?chans, for (final c in more ?? const <MaTvChannel>[]) if (seen.add(c.id)) c];
        }
      }
      final row = directNowRow(chans ?? const [], now, limit: 12);
      if (row.isEmpty && !answered) throw StateError('Ma TV ne répond pas');
      if (row.isEmpty) return null;
      final rowIds = [for (final c in row) c.id];
      final cards = [
        for (final (i, c) in row.indexed)
          AggregatedItem(
            id: 'tv-now-${c.id}',
            serverId: 'seerr',
            rawData: {
              'Name': c.now!.title,
              'Type': 'Folder',
              'Overview': c.now!.description,
              'BackdropPath': c.now!.image.isNotEmpty ? c.now!.image : c.logo,
              liveImageKey: c.now!.image,
              liveLogoKey: c.logo,
              liveChannelKey: c.name,
              liveStatusKey: directRemaining(c.now!, now),
              vjodWhyKey: '● ${c.name} · ${directRemaining(c.now!, now)}',
              'UserData': {'PlayedPercentage': directProgress(c.now!, now) * 100},
              tvNowKey: {'ids': rowIds, 'index': i},
            },
          ),
      ];
      return _seerrRow(tvNowRowId, 'En ce moment à la télé', cards, totalCount: cards.length);
    } catch (e) {
      debugPrint('[Home] En ce moment : $e');
      rethrow;
    }
  }

  Future<HomeRow?> _loadSportLiveRow() async {
    if (_prefs.get(UserPreferences.kidsModeEnabled) || !sportTabVisible()) return null;
    final choices = tv.SportsChoices.read();
    if (!choices.on || choices.teams.isEmpty) return null;
    try {
      final data = await MaTvClient()
          .sports(kinds: choices.kinds, teams: tv.sportServerTeams(choices.teams), limit: 60)
          .timeout(const Duration(seconds: 8), onTimeout: () => null);
      if (data == null) throw StateError('Ma TV ne répond pas');
      final now = DateTime.now();
      // VJOD 5.77 : le score d'un match enregistré reste caché tant qu'il n'est pas vu.
      if (MaTvRecorder.last == null) await MaTvRecorder().list();
      final guard = ScoreGuard.read();
      final live = [
        for (final e in sportLiveRow(data.events, now)) if (e.live && e.channels.isNotEmpty) guard.safe(e),
      ];
      if (live.isEmpty) return null;
      final cards = [
        for (final e in live)
          AggregatedItem(
            id: 'sport-live-${e.id}',
            serverId: 'seerr',
            rawData: {
              'Name': e.away.isEmpty ? e.home : '${e.home} – ${e.away}',
              'Type': 'Folder',
              'Overview': e.competition,
              'BackdropPath': '',
              liveChannelKey: e.channels.first.name,
              liveStatusKey: sportLiveLine(e, now),
              vjodWhyKey: '● ${sportLiveLine(e, now)} · ${e.channels.first.name}',
              // The same match on every one of them.
              tvNowKey: {'ids': [for (final c in e.channels) c.id], 'index': 0, 'same': true},
            },
          ),
      ];
      return _seerrRow(sportLiveRowId, 'Sport en direct', cards, totalCount: cards.length);
    } catch (e) {
      debugPrint('[Home] Sport en direct : $e');
      rethrow;
    }
  }

  /// Puts [row] in place of the row [id], else just after « Continuer »
  /// (or first), or takes it away when there is nothing on.
  void _placeLiveRow(String id, HomeRow? row) {
    final index = _rows.indexWhere((r) => r.id == id);
    if (index >= 0 &&
        _rows[index].items.isNotEmpty &&
        rowInUse?.call() == id &&
        !_kidsMode &&
        !(id == tvNowRowId && activeParentalFilter.isActive) &&
        !sameCards(_rows[index], row)) {
      final fresh = {
        for (final item in row?.items ?? const <AggregatedItem>[])
          item.id: item,
      };
      if (!_rows[index].items.any((item) => fresh.containsKey(item.id))) return;
      _rows = List.of(_rows);
      _rows[index] = _rows[index].copyWith(
        items: [for (final item in _rows[index].items) fresh[item.id] ?? item],
      );
      notifyListeners();
      return;
    }
    if (row == null) {
      if (index >= 0) {
        _rows = List.of(_rows)..removeAt(index);
        notifyListeners();
      }
      return;
    }
    if (index >= 0) {
      _rows = List.of(_rows);
      _rows[index] = row;
    } else {
      var after = _rows.lastIndexWhere((r) => r.id == sportLiveRowId || r.id == tvNowRowId);
      if (after < 0) after = _rows.indexWhere((r) => r.id == iptvResumeRowId);
      if (after < 0) after = _rows.indexWhere((r) => r.rowType == HomeRowType.resume);
      // Sport first when both are there: it only shows when it matters.
      if (id == sportLiveRowId) {
        final tvAt = _rows.indexWhere((r) => r.id == tvNowRowId);
        if (tvAt >= 0) after = tvAt - 1;
      }
      _rows = List.of(_rows)..insert(after + 1, row);
    }
    notifyListeners();
  }

  /// The row the remote or the pointer is on, as the screen knows it. A live
  /// row in use may tell what is on now, but its cards don't become others,
  /// and it doesn't go, until the viewer has left it.
  String? Function()? rowInUse;

  /// Whether [after] holds the cards of [before], in the same places.
  static bool sameCards(HomeRow before, HomeRow? after) =>
      after != null &&
      listEquals(
        [for (final item in before.items) item.id],
        [for (final item in after.items) item.id],
      );

  static const _liveRowIds = {sportLiveRowId, tvNowRowId, recordingsRowId};
  DateTime? _liveAskedAt;
  final Map<String, DateTime> _liveAnsweredAt = {};

  /// The live rows, brought up to date: as the rows load, then every few
  /// minutes while Home is on screen, and when it is come back to. Nothing is
  /// asked if that was done less than [olderThan] ago.
  Future<void> refreshLiveRows({Duration? olderThan}) async {
    final asked = _liveAskedAt;
    final now = DateTime.now();
    if (olderThan != null && asked != null && now.difference(asked) < olderThan) {
      return;
    }
    // Its address may still be on its way, right after a sign-in: the next
    // call asks then, however soon.
    _liveAskedAt = MaTvClient().isConfigured ? now : null;
    Future<(HomeRow?, bool)> ask(Future<HomeRow?> Function() load) async {
      try {
        return (await load(), true);
      } catch (_) {
        return (null, false);
      }
    }

    // The place kept from last time doesn't wait long for its cards: when it
    // comes first, the remote's focus waits with it.
    bool placeWaits() =>
        _rows.any((r) => r.id == tvNowRowId && r.items.isEmpty);
    final kids = _kidsMode;
    final giveUp = placeWaits()
        ? Timer(const Duration(seconds: 4), () {
            if (placeWaits()) _placeLiveRow(tvNowRowId, null);
          })
        : null;
    final answers = await Future.wait([
      ask(_loadSportLiveRow),
      ask(_loadTvNowRow),
      ask(_loadRecordingsRow),
    ]);
    giveUp?.cancel();
    if (_disposedVjod || _kidsMode != kids) return;
    // Seen or not, an answer that is missing is asked for again soon.
    _liveUnanswered = _liveAskedAt != null && !(answers[0].$2 && answers[1].$2);
    if (_liveUnanswered) {
      _liveAskedAt = null;
      _retryEmptySectionsSoon();
    }
    for (final (i, id) in const [sportLiveRowId, tvNowRowId, recordingsRowId].indexed) {
      final (row, answered) = answers[i];
      if (answered) {
        _liveAnsweredAt[id] = DateTime.now();
      } else if (_liveRowStillHolds(id)) {
        continue;
      }
      _placeLiveRow(id, row);
    }
  }

  /// Whether the row [id] can stay when Ma TV didn't answer: a slow moment
  /// shouldn't take it away, nor should it tell of programmes long over.
  bool _liveRowStillHolds(String id) {
    if (!_rows.any((r) => r.id == id && r.items.isNotEmpty)) return false;
    if (id == recordingsRowId) return true;
    final at = _liveAnsweredAt[id];
    return at != null &&
        DateTime.now().difference(at) < const Duration(minutes: 10);
  }

  /// VJOD 5.37 : « Mes enregistrements », ce que la seedbox a enregistré
  /// (ou enregistre en ce moment), le plus récent d'abord. La rangée n'est
  /// là que quand il y a quelque chose à regarder.
  static const recordingsRowId = 'vjod_recordings';

  Future<HomeRow?> _loadRecordingsRow() async {
    if (_prefs.get(UserPreferences.kidsModeEnabled)) return null;
    final client = MaTvClient();
    if (!client.isConfigured) return null;
    try {
      final recorder = MaTvRecorder(client: client);
      final recs = await recorder.list().timeout(const Duration(seconds: 8), onTimeout: () => null);
      if (recs == null) throw StateError('Ma TV ne répond pas');
      final ready = [for (final r in recs.items) if (r.playable) r]
        ..sort((a, b) => b.start.compareTo(a.start));
      if (ready.isEmpty) return null;
      final cards = [
        for (final r in ready.take(12))
          AggregatedItem(
            id: 'rec-${r.id}',
            serverId: 'seerr',
            rawData: {
              'Name': r.title,
              'Type': 'Folder',
              'Overview': r.subtitle,
              'BackdropPath': '',
              liveChannelKey: r.channelName,
              liveStatusKey: recordingCardStatus(r),
              vjodWhyKey: '${r.channelName} · ${recordingCardStatus(r)}',
              tvNowKey: {
                'rec': recorder.playUri(r)?.toString() ?? '',
                'title': r.subtitle.isNotEmpty ? '${r.title} · ${r.subtitle}' : r.title,
              },
            },
          ),
      ];
      return _seerrRow(recordingsRowId, 'Mes enregistrements', cards, totalCount: cards.length);
    } catch (e) {
      debugPrint('[Home] Enregistrements : $e');
      rethrow;
    }
  }

  /// Off since VJOD 4.30 (the Replay tab).
  static final replayRowOnHome = false;
  bool _replayRetried = false;

  /// On a card of the Replay row: `kind` (`mine` or `chan`), `chan`, `name`.
  static const replayKey = 'VjodReplay';

  /// VJOD 4.23, for the row drawn like the mock-up: the channel's logo,
  /// its new episodes, how many it has, whether it is pinned; on « Mes
  /// émissions », the followed shows' names.
  static const replayLogoKey = 'VjodReplayLogo';
  static const replayFreshKey = 'VjodReplayFresh';
  static const replayCountKey = 'VjodReplayCount';
  static const replayPinnedKey = 'VjodReplayPinned';
  static const replayNamesKey = 'VjodReplayNames';

  /// The channels' replay, in one row (VJOD 4.18): « Mes émissions » first,
  /// then a tile per channel with its new episodes, in this week's order.
  /// Nothing when Ma TV has no replay (older than 3.62, or none reachable).
  Future<HomeRow?> _loadReplayRow() async {
    // VJOD 4.30: the replay has its own tab now; the Home keeps « Continuer »
    // (replays started are in it).
    if (!replayRowOnHome) {
      ReplayTrace.note('rangée retirée de l\u2019Accueil : le replay a son onglet');
      return null;
    }
    try {
      return await _loadReplayRowOrFail();
    } catch (e, st) {
      // VJOD 4.21: never silent again, the Ma TV page says why.
      ReplayTrace.note('erreur : $e');
      MaTvReports.instance.report(
        MaTvReport(kind: 'error', message: 'Replay : la rangée de l\u2019Accueil n\u2019a pas pu se faire : $e', stack: '$st'.split('\n').take(12).join('\n'), where: 'replay'),
        key: 'replay|row|$e',
      );
      return null;
    }
  }

  Future<HomeRow?> _loadReplayRowOrFail() async {
    final client = MaTvReplay();
    ReplayTrace.note('demandé à Ma TV (${client.server == null ? 'aucune adresse' : 'adresse connue'})');
    final home = await client.home().timeout(const Duration(seconds: 15), onTimeout: () => null);
    if (home == null || home.isEmpty) {
      final why = home == null
          ? (client.lastError.isEmpty ? 'pas de réponse de Ma TV en 15 s' : client.lastError)
          : 'Ma TV n\u2019a aucun épisode au replay';
      ReplayTrace.note('rien : $why');
      MaTvReports.instance.report(
        MaTvReport(kind: 'error', message: 'Replay : rien sur l\u2019Accueil, $why', where: 'replay'),
        key: 'replay|empty|$why',
      );
      return null;
    }
    unawaited(ReplayAlerts.note(home));
    // Kids Mode (VJOD 4.28): the children's channels only, no « Mes émissions ».
    final kids = _prefs.get(UserPreferences.kidsModeEnabled);
    final chans = await ReplayOrder.sort([
      for (final c in home.channels)
        if (c.count > 0 && (!kids || replayIsKidsChannel(c.name))) c,
    ]);
    if (kids && chans.isEmpty) {
      ReplayTrace.note('mode enfant : aucune chaîne jeunesse au replay');
      return null;
    }
    ReplayTrace.note('reçu : ${home.channels.length} chaînes (${chans.length} avec du replay), ${home.mine.length} émissions suivies');
    final logos = replayLogos(await replayLiveChannels(chans) ?? const {});
    final pins = await ReplayOrder.pins();
    final names = <String>{for (final e in home.mine) e.show}.take(3).join(', ');
    String fresh(int n) => '$n nouveau${n > 1 ? 'x' : ''}';
    String imageOf(String chan) {
      for (final e in [...home.mine, ...home.featured]) {
        if (e.chan == chan && e.image.isNotEmpty) return e.image;
      }
      return '';
    }
    final mineImage = home.mine.isNotEmpty ? home.mine.first.image : (home.featured.isNotEmpty ? home.featured.first.image : '');
    final cards = [
      if (!kids) AggregatedItem(
        id: 'replay-mine',
        serverId: 'seerr',
        rawData: {
          'Name': 'Mes émissions',
          'Type': 'Folder',
          'Overview': '',
          'BackdropPath': mineImage,
          vjodWhyKey: home.mine.isEmpty
              ? 'Rien de suivi · choisis en un appui'
              : [if (home.mineNew > 0) fresh(home.mineNew), names].join(' · '),
          replayKey: {'kind': 'mine'},
          replayFreshKey: home.mineNew,
          replayNamesKey: names,
        },
      ),
      for (final c in chans)
        AggregatedItem(
          id: 'replay-${c.chan}',
          serverId: 'seerr',
          rawData: {
            'Name': c.name,
            'Type': 'Folder',
            'Overview': '',
            'BackdropPath': logos[c.chan] ?? imageOf(c.chan),
            vjodWhyKey: [
              if (pins.contains(c.chan)) '● épinglée',
              c.fresh > 0 ? fresh(c.fresh) : '${c.count} en replay',
            ].join(' · '),
            replayKey: {'kind': 'chan', 'chan': c.chan, 'name': c.name},
            replayLogoKey: logos[c.chan] ?? '',
            replayFreshKey: c.fresh,
            replayCountKey: c.count,
            replayPinnedKey: pins.contains(c.chan),
          },
        ),
    ];
    return _seerrRow(replayRowId, 'Replay', cards, totalCount: cards.length);
  }

  /// The Replay row put in place (badges after the replay, or a merged
  /// « Continuer », which builds its row by another road): replaced where it
  /// is, else added after the IPTV row or the library's Continue row.
  Future<void> refreshReplay() async {
    // VJOD 5.52: the row lives in its own tab; no retry, no noise.
    if (!replayRowOnHome) return;
    final kids = _kidsMode;
    final row = await _loadReplayRow();
    if (_kidsMode != kids) return;
    final index = _rows.indexWhere((r) => r.id == replayRowId);
    if (row == null && index < 0 && !_replayRetried) {
      // Just after launch Ma TV's address may still be on its way from
      // Jellyfin: one more try a little later.
      _replayRetried = true;
      Timer(const Duration(seconds: 12), () => unawaited(refreshReplay()));
    }
    if (row == null) {
      if (index >= 0) {
        ReplayTrace.note('retirée de l\u2019Accueil (rien reçu)');
        _rows = List.of(_rows)..removeAt(index);
        notifyListeners();
      } else {
        ReplayTrace.note('pas posée (rien reçu)');
      }
      return;
    }
    if (index >= 0) {
      _rows = List.of(_rows);
      _rows[index] = row;
      ReplayTrace.note('mise à jour, rangée ${index + 1} sur ${_rows.length}');
    } else {
      var after = _rows.indexWhere((r) => r.id == iptvResumeRowId);
      if (after < 0) after = _rows.indexWhere((r) => r.rowType == HomeRowType.resume);
      // No « Continuer » on this Home: first of the rows.
      _rows = List.of(_rows)..insert(after + 1, row);
      ReplayTrace.note('posée, rangée ${after + 2} sur ${_rows.length} (${row.items.length} tuiles)');
    }
    notifyListeners();
  }

  /// Back from a film: the IPTV row follows, added after the library's own
  /// Continue row when it wasn't there, removed when nothing is left.
  Future<void> _refreshIptvResume() async {
    final kids = _kidsMode;
    final row = await _loadIptvResumeRow();
    if (_kidsMode != kids) return;
    final index = _rows.indexWhere((r) => r.id == iptvResumeRowId);
    if (row == null) {
      if (index >= 0) {
        _rows = List.of(_rows)..removeAt(index);
        notifyListeners();
      }
      return;
    }
    if (index >= 0) {
      _rows = List.of(_rows);
      _rows[index] = row;
    } else {
      final after = _rows.indexWhere((r) => r.rowType == HomeRowType.resume);
      // Nothing under way in the library: the row stands in for « Continuer ».
      final place = after >= 0
          ? after + 1
          : _placeForSection(HomeSectionType.resume);
      if (place == null) return;
      _rows = List.of(_rows)..insert(place, row);
    }
    notifyListeners();
  }

  /// Refetches the row of [section] and replaces it in place, removes it when
  /// it becomes empty, or brings it back when it was. Does nothing when Home
  /// doesn't show the section, so it never disturbs the rest of the list.
  Future<void> _refreshRowInPlace(
    HomeSectionType section,
    Future<HomeRow> Function() fetch,
    List<AggregatedItem> Function(List<AggregatedItem>) filter,
  ) async {
    final blank = _placeholderForSection(section);
    if (blank == null) return;
    final rowId = blank.id;
    if (!_rows.any((r) => r.id == rowId) && _placeForSection(section) == null) {
      return;
    }
    final HomeRow fresh;
    try {
      fresh = await fetch();
    } catch (_) {
      // Transient failure: keep the existing row rather than wiping it.
      return;
    }
    final items = _filterEmptyElements(filter(fresh.items));
    final index = _rows.indexWhere((r) => r.id == rowId);
    if (index < 0) {
      final place = items.isEmpty ? null : _placeForSection(section);
      if (place == null) return;
      _emptySectionIds.remove(rowId);
      _rows = List.of(_rows)
        ..insert(place, fresh.copyWith(items: items, isLoading: false));
      notifyListeners();
      return;
    }
    _rows = List.of(_rows);
    if (items.isEmpty) {
      _emptySectionIds.add(rowId);
      _rows.removeAt(index);
    } else {
      _emptySectionIds.remove(rowId);
      _rows[index] = _rows[index].copyWith(items: items, isLoading: false);
    }
    notifyListeners();
  }

  /// Loads the next page of the row called [rowId]. By id rather than by
  /// position: hidden rows, placeholders and the order the viewer chose make a
  /// position on screen differ from the one the paging loaders use.
  Future<void> loadMoreForRow(String rowId) async {
    final rowIndex = _rows.indexWhere((row) => row.id == rowId);
    if (rowIndex < 0) return;
    final row = _rows[rowIndex];
    if (!row.hasMore || _inFlightPagingRowIds.contains(row.id)) return;

    _inFlightPagingRowIds.add(row.id);
    _rowsPagedThisLoad.add(row.id);
    try {
      final seerrType = _seerrRowTypeForId(row.id);
      if (seerrType != null) {
        await _loadMoreSeerrRow(rowIndex, seerrType);
        return;
      }
      final slider = _seerrSliderRows[row.id];
      if (slider != null) {
        await _loadMoreSeerrSliderRow(rowIndex, slider);
        return;
      }

      // The aggregated multi-server rows take no offset, so they keep the
      // paging they already had.
      if (row.id == 'resume' &&
          !_multiServerEnabled &&
          _prefs.effectiveMergeContinueWatchingNextUp) {
        await _loadMoreMergedResume(rowIndex);
        return;
      }

      final int currentOffset = _rowOffsets[row.id] ?? row.items.length;
      final (List<AggregatedItem> items, int totalCount) result;
      if (_multiServerEnabled && !row.id.startsWith('pluginDynamic:')) {
        result = await _multiServerRepo.loadMore(row: row);
      } else {
        final other = _otherServerRows[row.id];
        result = await _dataSourceFor(other).loadMore(
          row: row,
          serverId: other?.server.id ?? _serverId,
          offset: currentOffset,
        );
      }
      _rowOffsets[row.id] = currentOffset + _rowPageSize;

      final filteredItems = _filterEmptyElements(result.$1);
      final newTotalCount = filteredItems.length <= row.items.length
          ? filteredItems.length
          : (result.$2 - (result.$1.length - filteredItems.length));
      _replaceRowById(
        row.copyWith(items: filteredItems, totalCount: newTotalCount),
      );
    } catch (_) {
    } finally {
      _inFlightPagingRowIds.remove(row.id);
    }
  }

  /// Puts a paged [row] back wherever its id sits now. A section that
  /// finished loading during the page request can have moved it.
  void _replaceRowById(HomeRow row) {
    final index = _rows.indexWhere((r) => r.id == row.id);
    if (index < 0) return;
    if (_rows[index].items.isEmpty && row.items.isNotEmpty) {
      StartupTimeline.mark('Rangée arrivée : ${row.title}');
    }
    _rows = List.of(_rows)..[index] = row;
    notifyListeners();
  }

  Future<List<HomeRow>> _loadConfig(HomeSectionConfig cfg, {bool forceRefresh = false}) async {
    if (isSeerrSliderSection(cfg)) return _loadSeerrSliderRow(cfg);
    if (cfg.isPluginDynamic) {
      final section = cfg.pluginSection;
      if (section == null || section.isEmpty) return const [];
      final other = _otherServerRows[cfg.stableId];
      final row = await _dataSourceFor(other).loadDynamicSection(
        rowId: cfg.stableId,
        section: section,
        title: cfg.pluginDisplayText ?? section,
        serverId: other?.server.id ?? _serverId,
        additionalData: cfg.pluginAdditionalData,
        pluginSource: cfg.pluginSource,
        forceRefresh: forceRefresh,
      );
      return [row];
    }
    return _loadSection(cfg.type, forceRefresh: forceRefresh);
  }

  /// Kept per server so a collection the user can't open isn't asked for
  /// again on every load.
  final Map<String, RowDataSource> _otherServerSources = {};

  RowDataSource _dataSourceFor(ServerUserSession? other) => other == null
      ? _dataSource
      : _otherServerSources.putIfAbsent(
          other.server.id,
          () => RowDataSource(other.client),
        );

  HomeRow? _placeholderForConfig(HomeSectionConfig cfg) {
    if (cfg.isPluginDynamic) {
      final section = cfg.pluginSection;
      if (section == null || section.isEmpty) return null;
      return HomeRow(
        id: cfg.stableId,
        title: cfg.pluginDisplayText ?? section,
        rowType: HomeRowType.pluginDynamic,
        isLoading: true,
      );
    }
    return _placeholderForSection(cfg.type);
  }

  static Set<String> _duplicateKeysForConfig(HomeSectionConfig cfg) {
    if (cfg.isBuiltin) {
      return _duplicateKeysForBuiltin(cfg.type);
    }
    return const <String>{};
  }

  static Set<String> _duplicateKeysForBuiltin(HomeSectionType type) {
    switch (type) {
      case HomeSectionType.latestMedia:
        return const {'latestMedia'};
      case HomeSectionType.recentlyReleased:
        return const {'recentlyReleased'};
      case HomeSectionType.resume:
        return const {'resume'};
      case HomeSectionType.resumeAudio:
        return const {'resumeAudio'};
      case HomeSectionType.resumeBook:
        return const {'resumeBook'};
      case HomeSectionType.nextUp:
        return const {'nextUp'};
      case HomeSectionType.liveTv:
        return const {'liveTv'};
      case HomeSectionType.onNow:
        return const {'onNow'};
      case HomeSectionType.libraryTilesSmall:
        return const {'libraryTiles'};
      case HomeSectionType.libraryButtons:
        return const {'libraryButtons'};
      case HomeSectionType.playlists:
        return const {'playlists'};
      case HomeSectionType.favoriteMovies:
        return const {'favoriteMovies'};
      case HomeSectionType.favoriteSeries:
        return const {'favoriteSeries'};
      case HomeSectionType.favoriteEpisodes:
        return const {'favoriteEpisodes'};
      case HomeSectionType.favoritePeople:
        return const {'favoritePeople'};
      case HomeSectionType.favoriteArtists:
        return const {'favoriteArtists'};
      case HomeSectionType.favoriteMusicVideos:
        return const {'favoriteMusicVideos'};
      case HomeSectionType.favoriteAlbums:
        return const {'favoriteAlbums'};
      case HomeSectionType.favoriteSongs:
        return const {'favoriteSongs'};
      case HomeSectionType.collections:
        return const {'collections'};
      case HomeSectionType.genres:
        return const {'genres'};
      case HomeSectionType.studios:
        return const {'studios'};
      case HomeSectionType.activeRecordings:
        return const {'activeRecordings'};
      case HomeSectionType.seerrForYou:
        return const {'seerrForYou'};
      case HomeSectionType.seerrMyRequests:
        return const {'seerrMyRequests'};
      case HomeSectionType.seerrSagas:
        return const {'seerrSagas'};
      case HomeSectionType.seerrGems:
        return const {'seerrGems'};
      case HomeSectionType.vjodUnwatchedGems:
      case HomeSectionType.vjodShortGems:
      case HomeSectionType.vjodMindBenders:
      case HomeSectionType.vjodThemeOfDay:
      case HomeSectionType.vjodMiniSeries:
      case HomeSectionType.vjodFeelGood:
      case HomeSectionType.vjodEpic:
      case HomeSectionType.vjodBinge:
      case HomeSectionType.vjodMood:
      case HomeSectionType.vjodOutsideHabits:
      case HomeSectionType.vjodAmbianceOfDay:
        return {type.serializedName};
      case HomeSectionType.seerrUpcoming:
        return const {'seerrUpcoming'};
      case HomeSectionType.familyNight:
        return const {'familyNight'};
      case HomeSectionType.seerrBecause:
        return const {'seerrBecause'};
      case HomeSectionType.top10Movies:
        return const {'top10Movies'};
      case HomeSectionType.top10Series:
        return const {'top10Series'};
      case HomeSectionType.frenchMovies:
        return const {'frenchMovies'};
      case HomeSectionType.frenchSeries:
        return const {'frenchSeries'};
      case HomeSectionType.frenchClassics:
        return const {'frenchClassics'};
      case HomeSectionType.surprise:
        return const {'surprise'};
      case HomeSectionType.seerrShortcuts:
        return const {'seerrShortcuts'};
      case HomeSectionType.seerrRecentRequests:
        return const {'seerrRecentRequests'};
      case HomeSectionType.seerrWatchlist:
        return const {'seerrWatchlist'};
      case HomeSectionType.seerrRecentlyAdded:
        return const {'seerrRecentlyAdded'};
      case HomeSectionType.seerrPopularMovies:
        return const {'seerrPopularMovies'};
      case HomeSectionType.seerrUpcomingMovies:
        return const {'seerrUpcomingMovies'};
      case HomeSectionType.seerrPopularSeries:
        return const {'seerrPopularSeries'};
      case HomeSectionType.seerrUpcomingSeries:
        return const {'seerrUpcomingSeries'};
      case HomeSectionType.seerrTrending:
        return const {'seerrTrending'};
      case HomeSectionType.seerrMovieGenres:
        return const {'seerrMovieGenres'};
      case HomeSectionType.seerrStudios:
        return const {'seerrStudios'};
      case HomeSectionType.seerrSeriesGenres:
        return const {'seerrSeriesGenres'};
      case HomeSectionType.seerrNetworks:
        return const {'seerrNetworks'};
      case HomeSectionType.audioArtists:
        return const {'audioArtists'};
      case HomeSectionType.audioAlbums:
        return const {'audioAlbums'};
      case HomeSectionType.audioPlaylists:
        return const {'audioPlaylists'};
      case HomeSectionType.imdbTop250Movies:
        return const {'imdbTop250Movies'};
      case HomeSectionType.imdbTop250TvShows:
        return const {'imdbTop250TvShows'};
      case HomeSectionType.imdbMostPopularMovies:
        return const {'imdbMostPopularMovies'};
      case HomeSectionType.imdbMostPopularTvShows:
        return const {'imdbMostPopularTvShows'};
      case HomeSectionType.imdbLowestRatedMovies:
        return const {'imdbLowestRatedMovies'};
      case HomeSectionType.imdbTopEnglishMovies:
        return const {'imdbTopEnglishMovies'};
      case HomeSectionType.tmdbPopularMovies:
        return const {'tmdbPopularMovies'};
      case HomeSectionType.tmdbTopRatedMovies:
        return const {'tmdbTopRatedMovies'};
      case HomeSectionType.tmdbNowPlayingMovies:
        return const {'tmdbNowPlayingMovies'};
      case HomeSectionType.tmdbUpcomingMovies:
        return const {'tmdbUpcomingMovies'};
      case HomeSectionType.tmdbPopularTv:
        return const {'tmdbPopularTv'};
      case HomeSectionType.tmdbTopRatedTv:
        return const {'tmdbTopRatedTv'};
      case HomeSectionType.tmdbAiringTodayTv:
        return const {'tmdbAiringTodayTv'};
      case HomeSectionType.tmdbOnTheAirTv:
        return const {'tmdbOnTheAirTv'};
      case HomeSectionType.tmdbTrendingMovieDaily:
        return const {'tmdbTrendingMovieDaily'};
      case HomeSectionType.tmdbTrendingMovieWeekly:
        return const {'tmdbTrendingMovieWeekly'};
      case HomeSectionType.tmdbTrendingTvDaily:
        return const {'tmdbTrendingTvDaily'};
      case HomeSectionType.tmdbTrendingTvWeekly:
        return const {'tmdbTrendingTvWeekly'};
      case HomeSectionType.tmdbTrendingAllWeekly:
        return const {'tmdbTrendingAllWeekly'};
      case HomeSectionType.radarrCalendar:
        return const {'radarrCalendar'};
      case HomeSectionType.sonarrCalendar:
        return const {'sonarrCalendar'};
      case HomeSectionType.seasonal:
        return const {'seasonal'};
      case HomeSectionType.sinceYouWatched1:
        return const {'sinceYouWatched1'};
      case HomeSectionType.sinceYouWatched2:
        return const {'sinceYouWatched2'};
      case HomeSectionType.sinceYouWatched3:
        return const {'sinceYouWatched3'};
      case HomeSectionType.sinceYouWatched4:
        return const {'sinceYouWatched4'};
      case HomeSectionType.sinceYouWatched5:
        return const {'sinceYouWatched5'};
      case HomeSectionType.rewatch:
        return const {'rewatch'};
      case HomeSectionType.mediaBar:
      case HomeSectionType.none:
        return const <String>{};
    }
  }

  Future<List<HomeRow>> _loadSection(HomeSectionType section, {bool forceRefresh = false}) async {
    final l10n = currentAppLocalizations();
    final favoritesSortBy = _prefs
        .get(UserPreferences.favoritesRowSortBy)
        .apiValue;
    final favoritesSortOrder = _prefs
        .get(UserPreferences.favoritesRowSortOrder)
        .apiValue;
    final collectionsSortBy = _prefs
        .get(UserPreferences.collectionsRowSortBy)
        .apiValue;
    final collectionsSortOrder = _prefs
        .get(UserPreferences.collectionsRowSortOrder)
        .apiValue;
    final genresSortBy = _prefs.get(UserPreferences.genresRowSortBy).apiValue;
    final genresSortOrder = _prefs
        .get(UserPreferences.genresRowSortOrder)
        .apiValue;
    final genresItemFilter = _prefs
        .get(UserPreferences.genresRowItemFilter)
        .includeItemTypes;
    switch (section) {
      case HomeSectionType.resume:
        final (row, iptv, replay) = await (
          _multiServerEnabled
              ? _multiServerRepo.getAggregatedResume()
              : _dataSource.loadResume(_serverId),
          _loadIptvResumeRow(),
          _loadReplayRow(),
        ).wait;
        ReplayTrace.note(replay == null ? 'Continuer chargé, sans replay' : 'Continuer chargé avec le replay');
        return [
          row.copyWith(items: _prefs.filterContinueWatching(row.items)),
          ?iptv,
          ?replay,
        ];
      case HomeSectionType.resumeAudio:
        final row = _multiServerEnabled
            ? await _multiServerRepo.getAggregatedResumeAudio()
            : await _dataSource.loadResumeAudio(_serverId);
        return [row.copyWith(items: _prefs.filterContinueWatching(row.items))];
      case HomeSectionType.nextUp:
        final row = _multiServerEnabled
            ? await _multiServerRepo.getAggregatedNextUp()
            : await _dataSource.loadNextUp(_serverId);
        return [row.copyWith(items: _prefs.filterNextUp(row.items))];
      case HomeSectionType.latestMedia:
        return _multiServerEnabled
            ? await _multiServerRepo.getAggregatedLatestMediaRows()
            : _loadLatestMediaRows();
      case HomeSectionType.playlists:
        final playlistsSortBy = _prefs
            .get(UserPreferences.playlistsRowSortBy)
            .apiValue;
        final playlistsSortOrder = _prefs
            .get(UserPreferences.playlistsRowSortOrder)
            .apiValue;
        return [
          _multiServerEnabled
              ? await _multiServerRepo.getAggregatedPlaylists(
                  sortBy: playlistsSortBy,
                  sortOrder: playlistsSortOrder,
                )
              : await _dataSource.loadPlaylists(
                  _serverId,
                  sortBy: playlistsSortBy,
                  sortOrder: playlistsSortOrder,
                ),
        ];
      case HomeSectionType.audioArtists:
        final audioSortBy = _prefs
            .get(UserPreferences.audioRowsSortBy)
            .apiValue;
        final audioSortOrder = _prefs
            .get(UserPreferences.audioRowsSortOrder)
            .apiValue;
        return [
          _multiServerEnabled
              ? await _multiServerRepo.getAggregatedAudioArtists(
                  sortBy: audioSortBy,
                  sortOrder: audioSortOrder,
                )
              : await _dataSource.loadAudioArtists(
                  _serverId,
                  sortBy: audioSortBy,
                  sortOrder: audioSortOrder,
                ),
        ];
      case HomeSectionType.audioAlbums:
        final audioSortBy = _prefs
            .get(UserPreferences.audioRowsSortBy)
            .apiValue;
        final audioSortOrder = _prefs
            .get(UserPreferences.audioRowsSortOrder)
            .apiValue;
        return [
          _multiServerEnabled
              ? await _multiServerRepo.getAggregatedAudioAlbums(
                  sortBy: audioSortBy,
                  sortOrder: audioSortOrder,
                )
              : await _dataSource.loadAudioAlbums(
                  _serverId,
                  sortBy: audioSortBy,
                  sortOrder: audioSortOrder,
                ),
        ];
      case HomeSectionType.audioPlaylists:
        final audioSortBy = _prefs
            .get(UserPreferences.audioRowsSortBy)
            .apiValue;
        final audioSortOrder = _prefs
            .get(UserPreferences.audioRowsSortOrder)
            .apiValue;
        return [
          _multiServerEnabled
              ? await _multiServerRepo.getAggregatedAudioPlaylists(
                  sortBy: audioSortBy,
                  sortOrder: audioSortOrder,
                )
              : await _dataSource.loadAudioPlaylists(
                  _serverId,
                  sortBy: audioSortBy,
                  sortOrder: audioSortOrder,
                ),
        ];
      case HomeSectionType.favoriteMovies:
      case HomeSectionType.favoriteSeries:
      case HomeSectionType.favoriteEpisodes:
      case HomeSectionType.favoritePeople:
      case HomeSectionType.favoriteArtists:
      case HomeSectionType.favoriteMusicVideos:
      case HomeSectionType.favoriteAlbums:
      case HomeSectionType.favoriteSongs:
        final favoriteFilter = _favoriteFilterForSection(section);
        final rowId = _favoriteRowIdForSection(section);
        final title = _favoriteTitleForSection(section, l10n);
        return [
          _multiServerEnabled
              ? await _multiServerRepo.getAggregatedFavorites(
                  rowId: rowId,
                  title: title,
                  includeItemTypes: favoriteFilter.itemTypes,
                  sortBy: favoritesSortBy,
                  sortOrder: favoritesSortOrder,
                )
              : await _dataSource.loadFavorites(
                  _serverId,
                  rowId: rowId,
                  title: title,
                  includeItemTypes: favoriteFilter.itemTypes,
                  sortBy: favoritesSortBy,
                  sortOrder: favoritesSortOrder,
                ),
        ];
      case HomeSectionType.collections:
        return [
          _multiServerEnabled
              ? await _multiServerRepo.getAggregatedCollections(
                  sortBy: collectionsSortBy,
                  sortOrder: collectionsSortOrder,
                )
              : await _dataSource.loadCollections(
                  _serverId,
                  sortBy: collectionsSortBy,
                  sortOrder: collectionsSortOrder,
                ),
        ];
      case HomeSectionType.genres:
        return [
          _multiServerEnabled
              ? await _multiServerRepo.getAggregatedGenres(
                  sortBy: genresSortBy,
                  sortOrder: genresSortOrder,
                  includeItemTypes: genresItemFilter,
                )
              : await _dataSource.loadGenres(
                  _serverId,
                  sortBy: genresSortBy,
                  sortOrder: genresSortOrder,
                  includeItemTypes: genresItemFilter,
                ),
        ];
      case HomeSectionType.studios:
        final studiosSortBy = _prefs.get(UserPreferences.studiosRowSortBy).apiValue;
        final studiosSortOrder = _prefs.get(UserPreferences.studiosRowSortOrder).apiValue;
        final selectedIds = _prefs.get(UserPreferences.studiosRowSelectedIds);
        return [
          _multiServerEnabled
              ? await _multiServerRepo.getAggregatedStudios(
                  sortBy: studiosSortBy,
                  sortOrder: studiosSortOrder,
                  selectedIds: selectedIds,
                  title: l10n.studios,
                )
              : await _dataSource.loadStudios(
                  _serverId,
                  sortBy: studiosSortBy,
                  sortOrder: studiosSortOrder,
                  selectedIds: selectedIds,
                  title: l10n.studios,
                ),
        ];
      case HomeSectionType.libraryTilesSmall:
        await _loadLocalGamesQuickly();
        return [
          withLocalGamesTile(_multiServerEnabled
              ? await _multiServerRepo.getAggregatedLibraryTiles(
                  rowType: HomeRowType.libraryTiles,
                )
              : await _dataSource.loadLibraryTiles(
                  _serverId,
                  HomeRowType.libraryTiles,
                ),
          ),
        ];
      case HomeSectionType.libraryButtons:
        await _loadLocalGamesQuickly();
        return [
          withLocalGamesTile(_multiServerEnabled
              ? await _multiServerRepo.getAggregatedLibraryTiles(
                  rowType: HomeRowType.libraryTilesSmall,
                )
              : await _dataSource.loadLibraryTiles(
                  _serverId,
                  HomeRowType.libraryTilesSmall,
                ),
          ),
        ];
      case HomeSectionType.liveTv:
        // A server that didn't answer is not a server without channels: the
        // error goes up, and the row already on Home stays.
        if (!await _dataSource.hasLiveTvChannels()) return [];
        final rows = <HomeRow>[
          HomeRow(
            id: 'liveTv',
            title: l10n.liveTv,
            rowType: HomeRowType.liveTv,
            items: const [],
          ),
        ];
        try {
          // The standalone On Now section shows this row in its own spot.
          if (!_prefs.activeHomeSections.contains(HomeSectionType.onNow)) {
            final onNow = await _dataSource.loadOnNow(_serverId);
            if (onNow.items.isNotEmpty) rows.add(onNow);
          }
          final favorites = await _dataSource.loadFavoritesChannels(_serverId);
          if (favorites.items.isNotEmpty) rows.add(favorites);
        } catch (_) {}
        return rows;
      case HomeSectionType.onNow:
        if (!await _dataSource.hasLiveTvChannels()) return [];
        return [(await _dataSource.loadOnNow(_serverId)).copyWith(id: 'onNow')];
      case HomeSectionType.activeRecordings:
        return [
          HomeRow(
            id: 'activeRecordings',
            title: l10n.activeRecordings,
            rowType: HomeRowType.activeRecordings,
          ),
        ];
      case HomeSectionType.mediaBar:
        _mediaBarViewModel.load();
        return [];
      case HomeSectionType.seerrForYou:
        return _loadSeerrForYouRow(l10n, forceRefresh: forceRefresh);
      case HomeSectionType.seerrMyRequests:
        return _loadMyRequestsRow(l10n);
      case HomeSectionType.seerrSagas:
        return _loadSagaRow(l10n, forceRefresh: forceRefresh);
      case HomeSectionType.seerrGems:
        return _loadGemsRow(l10n, forceRefresh: forceRefresh);
      case HomeSectionType.vjodUnwatchedGems:
      case HomeSectionType.vjodShortGems:
      case HomeSectionType.vjodMindBenders:
      case HomeSectionType.vjodThemeOfDay:
      case HomeSectionType.vjodMiniSeries:
      case HomeSectionType.vjodFeelGood:
      case HomeSectionType.vjodEpic:
      case HomeSectionType.vjodBinge:
      case HomeSectionType.vjodMood:
      case HomeSectionType.vjodOutsideHabits:
      case HomeSectionType.vjodAmbianceOfDay:
        return _loadVjodRow(section, l10n);
      case HomeSectionType.seerrUpcoming:
        return _loadUpcomingRow(l10n, forceRefresh: forceRefresh);
      case HomeSectionType.familyNight:
        return _loadFamilyRow(l10n);
      case HomeSectionType.seerrBecause:
        return _loadBecauseRows(l10n, forceRefresh: forceRefresh);
      case HomeSectionType.top10Movies:
        return _loadTop10Row(l10n, 'movie', forceRefresh: forceRefresh);
      case HomeSectionType.top10Series:
        return _loadTop10Row(l10n, 'tv', forceRefresh: forceRefresh);
      case HomeSectionType.frenchMovies:
      case HomeSectionType.frenchSeries:
      case HomeSectionType.frenchClassics:
        return _loadFrenchRow(l10n, section, forceRefresh: forceRefresh);
      case HomeSectionType.surprise:
        return _loadSurpriseRow(l10n);
      case HomeSectionType.seerrShortcuts:
        return [await _loadSeerrShortcutsRow(l10n)];
      case HomeSectionType.seerrRecentRequests:
        return _loadSeerrRow(
          SeerrRowType.recentRequests,
          l10n.recentRequests,
          'seerr_recent_requests',
        );
      case HomeSectionType.seerrWatchlist:
        return _loadSeerrRow(
          SeerrRowType.yourWatchlist,
          l10n.yourWatchlist,
          'seerr_watchlist',
        );
      case HomeSectionType.seerrRecentlyAdded:
        return _loadSeerrRow(
          SeerrRowType.recentlyAdded,
          l10n.recentlyAdded,
          'seerr_recently_added',
        );
      case HomeSectionType.seerrPopularMovies:
        return _loadSeerrRow(
          SeerrRowType.popularMovies,
          l10n.popularMovies,
          'seerr_popular_movies',
        );
      case HomeSectionType.seerrUpcomingMovies:
        return _loadSeerrRow(
          SeerrRowType.upcomingMovies,
          l10n.upcomingMovies,
          'seerr_upcoming_movies',
        );
      case HomeSectionType.seerrPopularSeries:
        return _loadSeerrRow(
          SeerrRowType.popularSeries,
          l10n.popularSeries,
          'seerr_popular_series',
        );
      case HomeSectionType.seerrUpcomingSeries:
        return _loadSeerrRow(
          SeerrRowType.upcomingSeries,
          l10n.upcomingSeries,
          'seerr_upcoming_series',
        );
      case HomeSectionType.seerrTrending:
        return _loadSeerrRow(
          SeerrRowType.trending,
          l10n.trending,
          'seerr_trending',
        );
      case HomeSectionType.seerrMovieGenres:
        return _loadSeerrRow(
          SeerrRowType.movieGenres,
          l10n.movieGenres,
          'seerr_movie_genres',
        );
      case HomeSectionType.seerrStudios:
        return _loadSeerrRow(
          SeerrRowType.studios,
          l10n.studios,
          'seerr_studios',
        );
      case HomeSectionType.seerrSeriesGenres:
        return _loadSeerrRow(
          SeerrRowType.seriesGenres,
          l10n.seriesGenres,
          'seerr_series_genres',
        );
      case HomeSectionType.seerrNetworks:
        return _loadSeerrRow(
          SeerrRowType.networks,
          l10n.networks,
          'seerr_networks',
        );
      case HomeSectionType.radarrCalendar:
        return _loadRadarrCalendarRow(forceRefresh: forceRefresh);
      case HomeSectionType.sonarrCalendar:
        return _loadSonarrCalendarRow(forceRefresh: forceRefresh);
      case HomeSectionType.imdbTop250Movies:
        return _loadImdbRow(
          HomeSectionType.imdbTop250Movies,
          l10n.imdbTop250Movies,
          'imdb_top_250_movies',
        );
      case HomeSectionType.imdbTop250TvShows:
        return _loadImdbRow(
          HomeSectionType.imdbTop250TvShows,
          l10n.imdbTop250TvShows,
          'imdb_top_250_tv_shows',
        );
      case HomeSectionType.imdbMostPopularMovies:
        return _loadImdbRow(
          HomeSectionType.imdbMostPopularMovies,
          l10n.imdbMostPopularMovies,
          'imdb_most_popular_movies',
        );
      case HomeSectionType.imdbMostPopularTvShows:
        return _loadImdbRow(
          HomeSectionType.imdbMostPopularTvShows,
          l10n.imdbMostPopularTvShows,
          'imdb_most_popular_tv_shows',
        );
      case HomeSectionType.imdbLowestRatedMovies:
        return _loadImdbRow(
          HomeSectionType.imdbLowestRatedMovies,
          l10n.imdbLowestRatedMovies,
          'imdb_lowest_rated_movies',
        );
      case HomeSectionType.imdbTopEnglishMovies:
        return _loadImdbRow(
          HomeSectionType.imdbTopEnglishMovies,
          l10n.imdbTopEnglishMovies,
          'imdb_top_english_movies',
        );
      case HomeSectionType.tmdbPopularMovies:
        return _loadTmdbChartRow(HomeSectionType.tmdbPopularMovies, 'Popular Movies', 'tmdb_popular_movies');
      case HomeSectionType.tmdbTopRatedMovies:
        return _loadTmdbChartRow(HomeSectionType.tmdbTopRatedMovies, 'Top Rated Movies', 'tmdb_top_rated_movies');
      case HomeSectionType.tmdbNowPlayingMovies:
        return _loadTmdbChartRow(HomeSectionType.tmdbNowPlayingMovies, 'Now Playing Movies', 'tmdb_now_playing_movies');
      case HomeSectionType.tmdbUpcomingMovies:
        return _loadTmdbChartRow(HomeSectionType.tmdbUpcomingMovies, 'Upcoming Movies', 'tmdb_upcoming_movies');
      case HomeSectionType.tmdbPopularTv:
        return _loadTmdbChartRow(HomeSectionType.tmdbPopularTv, 'Popular TV', 'tmdb_popular_tv');
      case HomeSectionType.tmdbTopRatedTv:
        return _loadTmdbChartRow(HomeSectionType.tmdbTopRatedTv, 'Top Rated TV', 'tmdb_top_rated_tv');
      case HomeSectionType.tmdbAiringTodayTv:
        return _loadTmdbChartRow(HomeSectionType.tmdbAiringTodayTv, 'Airing Today TV', 'tmdb_airing_today_tv');
      case HomeSectionType.tmdbOnTheAirTv:
        return _loadTmdbChartRow(HomeSectionType.tmdbOnTheAirTv, 'On The Air TV', 'tmdb_on_the_air_tv');
      case HomeSectionType.tmdbTrendingMovieDaily:
        return _loadTmdbChartRow(HomeSectionType.tmdbTrendingMovieDaily, 'Trending Movies (Daily)', 'tmdb_trending_movie_daily');
      case HomeSectionType.tmdbTrendingMovieWeekly:
        return _loadTmdbChartRow(HomeSectionType.tmdbTrendingMovieWeekly, 'Trending Movies (Weekly)', 'tmdb_trending_movie_weekly');
      case HomeSectionType.tmdbTrendingTvDaily:
        return _loadTmdbChartRow(HomeSectionType.tmdbTrendingTvDaily, 'Trending TV (Daily)', 'tmdb_trending_tv_daily');
      case HomeSectionType.tmdbTrendingTvWeekly:
        return _loadTmdbChartRow(HomeSectionType.tmdbTrendingTvWeekly, 'Trending TV (Weekly)', 'tmdb_trending_tv_weekly');
      case HomeSectionType.tmdbTrendingAllWeekly:
        return _loadTmdbChartRow(HomeSectionType.tmdbTrendingAllWeekly, 'Trending All (Weekly)', 'tmdb_trending_all_weekly');
      case HomeSectionType.recentlyReleased:
        return _loadRecentlyReleasedRow();
      case HomeSectionType.seasonal:
        return _loadSeasonalRow(l10n, forceRefresh: forceRefresh);
      case HomeSectionType.sinceYouWatched1:
      case HomeSectionType.sinceYouWatched2:
      case HomeSectionType.sinceYouWatched3:
      case HomeSectionType.sinceYouWatched4:
      case HomeSectionType.sinceYouWatched5:
        final rowIndex = section.sinceYouWatchedRow;
        final row = await _dataSource.loadSinceYouWatchedRow(_serverId, rowIndex);
        return [row];
      case HomeSectionType.rewatch:
        final row = await _dataSource.loadRewatchRow(_serverId);
        return [row];
      case HomeSectionType.resumeBook:
      case HomeSectionType.none:
        return [];
    }
  }

  Future<List<HomeRow>> _loadLatestMediaRows() {
    return _loadRecentRows(
      load: (lib, type) =>
          _dataSource.loadLatestMedia(lib.id, lib.name, _serverId, type),
      sortKey: (item) => _parseDate(item.rawData['DateCreated']),
      idPrefix: 'latest',
      rowType: HomeRowType.latestMedia,
      mergedTitle: (l10n, descriptor) => l10n.latestLibraryName(descriptor.trim()),
    );
  }

  Future<List<HomeRow>> _loadRecentlyReleasedRow() {
    return _loadRecentRows(
      load: (lib, type) =>
          _dataSource.loadRecentlyReleased(lib.id, lib.name, _serverId, type),
      sortKey: _premiereDateOf,
      idPrefix: 'recently_released',
      rowType: HomeRowType.recentlyReleased,
      mergedTitle: (l10n, descriptor) =>
          l10n.recentlyReleasedLibraryName(descriptor),
    );
  }

  /// One row per library, or one row per media kind when the user has asked for
  /// libraries of a kind to be merged.
  Future<List<HomeRow>> _loadRecentRows({
    required Future<HomeRow> Function(AggregatedLibrary lib, String type) load,
    required DateTime? Function(AggregatedItem item) sortKey,
    required String idPrefix,
    required HomeRowType rowType,
    required String Function(AppLocalizations l10n, String descriptor)
        mergedTitle,
  }) async {
    final viewsRepo = GetIt.instance<UserViewsRepository>();
    final viewsFuture = viewsRepo.getAllViewsIncludingHidden();
    final configFuture = viewsRepo
        .cachedUserConfiguration()
        .then<Set<String>>((config) => config.latestItemsExcludes.toSet())
        .catchError((_) => const <String>{});

    final views = await viewsFuture;
    final Set<String> latestExcludes = await configFuture;

    final filteredViews = views.where((lib) {
      final collectionType = lib.collectionType.toLowerCase();
      if (collectionType == 'playlists' ||
          collectionType == 'boxsets' ||
          collectionType == 'livetv') {
        return false;
      }
      return !latestExcludes.contains(lib.id);
    }).toList();

    Future<HomeRow?> rowFor(AggregatedLibrary lib) async {
      try {
        return await load(lib, lib.collectionType.toLowerCase());
      } catch (_) {
        return null;
      }
    }

    if (!_prefs.get(UserPreferences.mergeRecentRowsByType)) {
      final resolved = await Future.wait(filteredViews.map(rowFor));
      return resolved
          .whereType<HomeRow>()
          .where((row) => row.items.isNotEmpty)
          .toList();
    }

    final grouped = <String, List<AggregatedLibrary>>{};
    for (final lib in filteredViews) {
      grouped.putIfAbsent(lib.collectionType.toLowerCase(), () => []).add(lib);
    }

    final l10n = currentAppLocalizations();
    final mergedRows = <HomeRow>[];
    for (final entry in grouped.entries) {
      final collectionType = entry.key;
      final loadedRows = (await Future.wait(entry.value.map(rowFor)))
          .whereType<HomeRow>();

      // The same title can sit in more than one library, so it is kept once.
      final seenIds = <String>{};
      final allItems = [
        for (final row in loadedRows)
          for (final item in row.items)
            if (seenIds.add(item.id)) item,
      ];
      if (allItems.isEmpty) continue;

      allItems.sort((a, b) {
        final da = sortKey(a);
        final db = sortKey(b);
        if (da != null && db != null) return db.compareTo(da);
        if (da != null) return -1;
        if (db != null) return 1;
        return 0;
      });

      // Trimmed to the same length a single library row gets, so merging
      // changes what a row holds rather than how big it is.
      final items = normalizeLatestMediaItems(
        allItems,
        collectionType: collectionType,
        limit: _mergedRowItemLimit,
      );
      if (items.isEmpty) continue;

      mergedRows.add(
        HomeRow(
          id: '$mergedTypeRowIdPrefix${idPrefix}_$collectionType',
          title: mergedTitle(
            l10n,
            genericDescriptorForCollectionType(l10n, collectionType),
          ),
          items: items,
          rowType: rowType,
          // Everything the row will ever hold is already here.
          totalCount: items.length,
          isAudio: collectionType == 'music',
        ),
      );
    }

    return mergedRows;
  }

  static DateTime? _parseDate(dynamic value) =>
      value is String ? DateTime.tryParse(value) : null;

  /// Release date, falling back to the production year and then to when the
  /// item was added, so an item missing one still lands somewhere sensible.
  static DateTime? _premiereDateOf(AggregatedItem item) {
    final premiere = _parseDate(item.rawData['PremiereDate']);
    if (premiere != null) return premiere;
    final year = item.rawData['ProductionYear'];
    if (year is int) return DateTime(year);
    return _parseDate(item.rawData['DateCreated']);
  }

  HomeRow? _placeholderForSection(HomeSectionType section) {
    final l10n = currentAppLocalizations();
    switch (section) {
      case HomeSectionType.resume:
        return HomeRow(
          id: 'resume',
          title: l10n.continueWatching,
          rowType: HomeRowType.resume,
          isLoading: true,
        );
      case HomeSectionType.resumeAudio:
        return HomeRow(
          id: 'resumeAudio',
          title: l10n.continueListening,
          rowType: HomeRowType.resumeAudio,
          isLoading: true,
        );
      case HomeSectionType.nextUp:
        return HomeRow(
          id: 'nextUp',
          title: l10n.nextUp,
          rowType: HomeRowType.nextUp,
          isLoading: true,
        );
      case HomeSectionType.latestMedia:
        return HomeRow(
          id: 'latestMedia',
          title: l10n.latestMedia,
          rowType: HomeRowType.latestMedia,
          isLoading: true,
        );
      case HomeSectionType.playlists:
        return HomeRow(
          id: 'playlists',
          title: l10n.playlists,
          rowType: HomeRowType.playlists,
          isLoading: true,
        );
      case HomeSectionType.audioArtists:
        return HomeRow(
          id: 'audioArtists',
          title: l10n.artists,
          rowType: HomeRowType.audioArtists,
          isLoading: true,
          isAudio: true,
        );
      case HomeSectionType.audioAlbums:
        return HomeRow(
          id: 'audioAlbums',
          title: l10n.albums,
          rowType: HomeRowType.audioAlbums,
          isLoading: true,
          isAudio: true,
        );
      case HomeSectionType.audioPlaylists:
        return HomeRow(
          id: 'audioPlaylists',
          title: l10n.audioPlaylists,
          rowType: HomeRowType.audioPlaylists,
          isLoading: true,
          isAudio: true,
        );
      case HomeSectionType.favoriteMovies:
      case HomeSectionType.favoriteSeries:
      case HomeSectionType.favoriteEpisodes:
      case HomeSectionType.favoritePeople:
      case HomeSectionType.favoriteArtists:
      case HomeSectionType.favoriteMusicVideos:
      case HomeSectionType.favoriteAlbums:
      case HomeSectionType.favoriteSongs:
        return HomeRow(
          id: _favoriteRowIdForSection(section),
          title: _favoriteTitleForSection(section, l10n),
          rowType: HomeRowType.favorites,
          isLoading: true,
        );
      case HomeSectionType.collections:
        return HomeRow(
          id: 'collections',
          title: l10n.collections,
          rowType: HomeRowType.collections,
          isLoading: true,
        );
      case HomeSectionType.genres:
        return HomeRow(
          id: 'genres',
          title: l10n.genres,
          rowType: HomeRowType.genres,
          isLoading: true,
        );
      case HomeSectionType.studios:
        return HomeRow(
          id: 'studios',
          title: l10n.studios,
          rowType: HomeRowType.studios,
          isLoading: true,
        );
      case HomeSectionType.libraryTilesSmall:
        return HomeRow(
          id: 'libraryTiles',
          title: l10n.myMedia,
          rowType: HomeRowType.libraryTiles,
          isLoading: true,
        );
      case HomeSectionType.libraryButtons:
        return HomeRow(
          id: 'libraryTilesSmall',
          title: l10n.myMedia,
          rowType: HomeRowType.libraryTilesSmall,
          isLoading: true,
        );
      case HomeSectionType.seerrRecentRequests:
        return HomeRow(
          id: 'seerr_recent_requests',
          title: l10n.recentRequests,
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.seerrWatchlist:
        return HomeRow(
          id: 'seerr_watchlist',
          title: l10n.yourWatchlist,
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.seerrRecentlyAdded:
        return HomeRow(
          id: 'seerr_recently_added',
          title: l10n.recentlyAdded,
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.seerrPopularMovies:
        return HomeRow(
          id: 'seerr_popular_movies',
          title: l10n.popularMovies,
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.seerrUpcomingMovies:
        return HomeRow(
          id: 'seerr_upcoming_movies',
          title: l10n.upcomingMovies,
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.seerrPopularSeries:
        return HomeRow(
          id: 'seerr_popular_series',
          title: l10n.popularSeries,
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.seerrUpcomingSeries:
        return HomeRow(
          id: 'seerr_upcoming_series',
          title: l10n.upcomingSeries,
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.seerrMyRequests:
        return HomeRow(
          id: myRequestsRowId,
          title: l10n.myRequestsRow,
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      // How many rows this brings, and their titles, depend on the history.
      case HomeSectionType.seerrBecause:
        return null;
      // These only show when they have something, so no empty shell first.
      case HomeSectionType.seerrSagas:
      case HomeSectionType.seerrGems:
      case HomeSectionType.seerrUpcoming:
      case HomeSectionType.familyNight:
      case HomeSectionType.vjodUnwatchedGems:
      case HomeSectionType.vjodShortGems:
      case HomeSectionType.vjodMindBenders:
      case HomeSectionType.vjodThemeOfDay:
      case HomeSectionType.vjodMiniSeries:
      case HomeSectionType.vjodFeelGood:
      case HomeSectionType.vjodEpic:
      case HomeSectionType.vjodBinge:
      case HomeSectionType.vjodMood:
      case HomeSectionType.vjodOutsideHabits:
      case HomeSectionType.vjodAmbianceOfDay:
        return null;
      case HomeSectionType.seerrForYou:
        return HomeRow(
          id: forYouRowId,
          title: l10n.seerrForYouRow,
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.top10Movies:
        return HomeRow(
          id: top10MoviesRowId,
          title: l10n.top10MoviesRow,
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.top10Series:
        return HomeRow(
          id: top10SeriesRowId,
          title: l10n.top10SeriesRow,
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.frenchMovies:
        return HomeRow(
          id: frenchMoviesRowId,
          title: l10n.frenchMoviesRow,
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.frenchSeries:
        return HomeRow(
          id: frenchSeriesRowId,
          title: l10n.frenchSeriesRow,
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.frenchClassics:
        return HomeRow(
          id: frenchClassicsRowId,
          title: l10n.frenchClassicsRow,
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.surprise:
        return HomeRow(
          id: surpriseRowId,
          title: l10n.surpriseRow,
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.seerrShortcuts:
        return _seerrShortcutsRow(l10n);
      case HomeSectionType.seerrTrending:
        return HomeRow(
          id: 'seerr_trending',
          title: l10n.trending,
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.seerrMovieGenres:
        return HomeRow(
          id: 'seerr_movie_genres',
          title: l10n.movieGenres,
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.seerrStudios:
        return HomeRow(
          id: 'seerr_studios',
          title: l10n.studios,
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.seerrSeriesGenres:
        return HomeRow(
          id: 'seerr_series_genres',
          title: l10n.seriesGenres,
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.seerrNetworks:
        return HomeRow(
          id: 'seerr_networks',
          title: l10n.networks,
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.radarrCalendar:
        return HomeRow(
          id: 'radarr_calendar',
          title: 'Upcoming Movies (Radarr)',
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.sonarrCalendar:
        return HomeRow(
          id: 'sonarr_calendar',
          title: 'Upcoming TV Shows (Sonarr)',
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.imdbTop250Movies:
        return HomeRow(
          id: 'imdb_top_250_movies',
          title: l10n.imdbTop250Movies,
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.imdbTop250TvShows:
        return HomeRow(
          id: 'imdb_top_250_tv_shows',
          title: l10n.imdbTop250TvShows,
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.imdbMostPopularMovies:
        return HomeRow(
          id: 'imdb_most_popular_movies',
          title: l10n.imdbMostPopularMovies,
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.imdbMostPopularTvShows:
        return HomeRow(
          id: 'imdb_most_popular_tv_shows',
          title: l10n.imdbMostPopularTvShows,
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.imdbLowestRatedMovies:
        return HomeRow(
          id: 'imdb_lowest_rated_movies',
          title: l10n.imdbLowestRatedMovies,
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.imdbTopEnglishMovies:
        return HomeRow(
          id: 'imdb_top_english_movies',
          title: l10n.imdbTopEnglishMovies,
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.tmdbPopularMovies:
        return HomeRow(
          id: 'tmdb_popular_movies',
          title: 'Popular Movies',
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.tmdbTopRatedMovies:
        return HomeRow(
          id: 'tmdb_top_rated_movies',
          title: 'Top Rated Movies',
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.tmdbNowPlayingMovies:
        return HomeRow(
          id: 'tmdb_now_playing_movies',
          title: 'Now Playing Movies',
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.tmdbUpcomingMovies:
        return HomeRow(
          id: 'tmdb_upcoming_movies',
          title: 'Upcoming Movies',
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.tmdbPopularTv:
        return HomeRow(
          id: 'tmdb_popular_tv',
          title: 'Popular TV',
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.tmdbTopRatedTv:
        return HomeRow(
          id: 'tmdb_top_rated_tv',
          title: 'Top Rated TV',
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.tmdbAiringTodayTv:
        return HomeRow(
          id: 'tmdb_airing_today_tv',
          title: 'Airing Today TV',
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.tmdbOnTheAirTv:
        return HomeRow(
          id: 'tmdb_on_the_air_tv',
          title: 'On The Air TV',
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.tmdbTrendingMovieDaily:
        return HomeRow(
          id: 'tmdb_trending_movie_daily',
          title: 'Trending Movies (Daily)',
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.tmdbTrendingMovieWeekly:
        return HomeRow(
          id: 'tmdb_trending_movie_weekly',
          title: 'Trending Movies (Weekly)',
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.tmdbTrendingTvDaily:
        return HomeRow(
          id: 'tmdb_trending_tv_daily',
          title: 'Trending TV (Daily)',
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.tmdbTrendingTvWeekly:
        return HomeRow(
          id: 'tmdb_trending_tv_weekly',
          title: 'Trending TV (Weekly)',
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.tmdbTrendingAllWeekly:
        return HomeRow(
          id: 'tmdb_trending_all_weekly',
          title: 'Trending All (Weekly)',
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.seasonal:
        return HomeRow(
          id: 'seasonal',
          title: l10n.seasonalRow,
          rowType: HomeRowType.pluginDynamic,
          isLoading: true,
        );
      case HomeSectionType.onNow:
        return HomeRow(
          id: 'onNow',
          title: l10n.onNow,
          rowType: HomeRowType.liveTvOnNow,
          isLoading: true,
        );
      case HomeSectionType.liveTv:
      case HomeSectionType.activeRecordings:
      case HomeSectionType.mediaBar:
      case HomeSectionType.recentlyReleased:
        return HomeRow(
          id: 'recentlyReleased',
          title: l10n.recentlyReleased,
          rowType: HomeRowType.recentlyReleased,
          isLoading: true,
        );
      case HomeSectionType.sinceYouWatched1:
      case HomeSectionType.sinceYouWatched2:
      case HomeSectionType.sinceYouWatched3:
      case HomeSectionType.sinceYouWatched4:
      case HomeSectionType.sinceYouWatched5:
        final index = section.sinceYouWatchedRow;
        return HomeRow(
          id: 'sinceYouWatched$index',
          title: 'Since you watched',
          rowType: HomeRowType.latestMedia,
          isLoading: true,
        );
      case HomeSectionType.rewatch:
        return HomeRow(
          id: 'rewatch',
          title: 'Rewatch',
          rowType: HomeRowType.latestMedia,
          isLoading: true,
        );
      case HomeSectionType.resumeBook:
      case HomeSectionType.none:
        return null;
    }
  }

  static FavoriteTypeFilter _favoriteFilterForSection(HomeSectionType type) {
    return switch (type) {
      HomeSectionType.favoriteMovies => FavoriteTypeFilter.movie,
      HomeSectionType.favoriteSeries => FavoriteTypeFilter.series,
      HomeSectionType.favoriteEpisodes => FavoriteTypeFilter.episode,
      HomeSectionType.favoritePeople => FavoriteTypeFilter.person,
      HomeSectionType.favoriteArtists => FavoriteTypeFilter.musicArtist,
      HomeSectionType.favoriteMusicVideos => FavoriteTypeFilter.musicVideo,
      HomeSectionType.favoriteAlbums => FavoriteTypeFilter.musicAlbum,
      HomeSectionType.favoriteSongs => FavoriteTypeFilter.audio,
      _ => FavoriteTypeFilter.all,
    };
  }

  static String _favoriteRowIdForSection(HomeSectionType type) {
    return switch (type) {
      HomeSectionType.favoriteMovies => 'favorites_movies',
      HomeSectionType.favoriteSeries => 'favorites_series',
      HomeSectionType.favoriteEpisodes => 'favorites_episodes',
      HomeSectionType.favoritePeople => 'favorites_people',
      HomeSectionType.favoriteArtists => 'favorites_artists',
      HomeSectionType.favoriteMusicVideos => 'favorites_musicvideos',
      HomeSectionType.favoriteAlbums => 'favorites_albums',
      HomeSectionType.favoriteSongs => 'favorites_songs',
      _ => 'favorites',
    };
  }

  static String _favoriteTitleForSection(
    HomeSectionType type,
    AppLocalizations l10n,
  ) {
    return favoriteRowLabel(_favoriteFilterForSection(type), l10n);
  }

  Future<void> _loadResumeAndNextUpInBackground() {
    if (_bgMergeInFlight) return Future<void>.value();
    _bgMergeInFlight = true;
    return () async {
      try {
        // Fetched side by side but tolerated separately. A server that is
        // slow to answer one of these must not take the other down with it,
        // which would leave the merged row empty and drop it from the home
        // screen.
        if (_multiServerEnabled) {
          final resumeFuture = _loadRowOrNull(
            'resume',
            () => _multiServerRepo.getAggregatedResume(),
          );
          final nextUpFuture = _loadRowOrNull(
            'next up',
            () => _multiServerRepo.getAggregatedNextUp(),
          );
          _applyMergedResumeRows(await resumeFuture, await nextUpFuture);
        } else {
          final resumeFuture = _loadRowOrNull(
            'resume',
            () => _dataSource.loadResume(_serverId),
          );
          final nextUpFuture = _loadRowOrNull(
            'next up',
            () => _dataSource.loadNextUp(_serverId),
          );
          _applyMergedResumeRows(await resumeFuture, await nextUpFuture);
        }
      } catch (e) {
        debugPrint('[Home] Merged resume and next up load failed: $e');
      } finally {
        _bgMergeInFlight = false;
      }
    }();
  }

  /// Newest first by when the user last played the item.
  static int _byLastPlayedDate(AggregatedItem a, AggregatedItem b) {
    final aDate = a.rawData['UserData']?['LastPlayedDate'] as String? ?? '';
    final bDate = b.rawData['UserData']?['LastPlayedDate'] as String? ?? '';
    return bDate.compareTo(aDate);
  }

  /// [existing] with the unseen items of [incoming] appended. The first id
  /// wins, so Continue Watching keeps an episode Next Up also offers.
  ///
  /// The row is never sorted as a whole. A Next Up episode carries the last
  /// played date of its series, so it would sort in among items the viewer
  /// has already scrolled past and slide the row under them.
  @visibleForTesting
  static List<AggregatedItem> appendNewArrivals(
    List<AggregatedItem> existing,
    List<AggregatedItem> incoming,
  ) {
    final seen = {for (final item in existing) item.id};
    final added = <AggregatedItem>[];
    for (final item in incoming) {
      if (seen.add(item.id)) added.add(item);
    }
    added.sort(_byLastPlayedDate);
    return [...existing, ...added];
  }

  /// Returns null rather than throwing, so a caller merging several sources
  /// can keep the ones that answered. The failure is logged because a merged
  /// row that quietly loses one of its sources looks the same as a server with
  /// nothing to offer, which makes the difference impossible to report.
  static Future<HomeRow?> _loadRowOrNull(
    String label,
    Future<HomeRow> Function() load,
  ) async {
    try {
      return await load();
    } catch (e) {
      debugPrint('[Home] Failed to load $label for the merged row: $e');
      return null;
    }
  }

  /// Merges a fresh first page of Continue Watching and Next Up into the
  /// resume row. Resume items win the dedupe.
  void _applyMergedResumeRows(HomeRow? resumeRow, HomeRow? nextUpRow) {
    if (_disposedVjod) return;
    final existing = _rows.firstWhereOrNull((r) => r.id == 'resume');
    _continueIncomplete = resumeRow == null || nextUpRow == null;
    if (_continueIncomplete) _retryEmptySectionsSoon();
    if (resumeRow != null || nextUpRow != null) {
      _failingSince.remove('resume');
      if (_outdatedRowIds.remove('resume')) notifyListeners();
    }
    if (resumeRow == null && nextUpRow == null) {
      if (_silentTooLong('resume') && existing != null) {
        _markOutdated([existing]);
      }
      // A place that never had a title in it would spin until the next visit.
      if (existing != null && existing.items.isEmpty) {
        _rows = List.of(_rows)..remove(existing);
        notifyListeners();
      }
      return;
    }
    // A source that didn't answer keeps what it has on screen: the titles
    // under way are Continue Watching's, the others Next Up's.
    List<AggregatedItem> onScreen({required bool underWay}) => [
      for (final item in existing?.items ?? const <AggregatedItem>[])
        if ((item.playbackPositionTicks ?? 0) > 0
            ? underWay
            : !underWay && !item.isPlayed)
          item,
    ];
    final resumeItems = resumeRow?.items ?? onScreen(underWay: true);
    final nextUpItems = nextUpRow?.items ?? onScreen(underWay: false);
    final merged = <String, AggregatedItem>{};
    for (final item in _prefs.filterContinueWatching(resumeItems)) {
      merged[item.id] = item;
    }
    for (final item in _prefs.filterNextUp(nextUpItems)) {
      merged.putIfAbsent(item.id, () => item);
    }
    final sorted = merged.values.toList()..sort(_byLastPlayedDate);
    if (existing != null &&
        keepsPagedRow(
          pagedDuringLoad: _rowsPagedThisLoad.contains('resume'),
          existingItemCount: existing.items.length,
          freshItemCount: sorted.length,
        )) {
      return;
    }
    // Each source contributed its first page, and the merged item count can't
    // stand in for a per source offset, so the paging cursor starts at one
    // page no matter how many unique items the merge kept.
    _rowOffsets['resume'] = _rowPageSize;
    _applyMergedResumeResult(
      sorted,
      totalCount:
          (resumeRow?.totalCount ?? resumeItems.length) +
          (nextUpRow?.totalCount ?? nextUpItems.length),
    );
  }

  void _applyMergedResumeResult(
    List<AggregatedItem> mergedItems, {
    int? totalCount,
  }) {
    var resumeIndex = _rows.indexWhere((r) => r.id == 'resume');
    if (resumeIndex < 0) {
      // It came back empty earlier, which took it off Home: a film started
      // since brings it back.
      final place = mergedItems.isEmpty
          ? null
          : _placeForSection(HomeSectionType.resume);
      final blank = _placeholderForSection(HomeSectionType.resume);
      if (place == null || blank == null) return;
      _rows = List.of(_rows)..insert(place, blank);
      resumeIndex = place;
    }
    _rows = List.of(_rows);
    if (mergedItems.isEmpty) {
      _emptySectionIds.add('resume');
      _rows.removeAt(resumeIndex);
    } else {
      _emptySectionIds.remove('resume');
      _rows[resumeIndex] = _rows[resumeIndex].copyWith(
        items: mergedItems,
        isLoading: false,
        totalCount: totalCount ?? _rows[resumeIndex].totalCount,
      );
    }
    notifyListeners();
    _saveRowCache();
    _watchNext.update(_rows);
    _tvChannels.update();
  }

  /// The merged row draws on two endpoints, so it pages both at the same offset
  /// and appends what comes back. Each source is walked in full and the dedupe
  /// only drops what is already on screen, so nothing gets skipped. The counts
  /// the two report overlap, so a page that adds nothing new closes the row.
  Future<void> _loadMoreMergedResume(int rowIndex) async {
    final row = _rows[rowIndex];
    final offset = _rowOffsets[row.id] ?? row.items.length;

    final resumeFuture = _loadRowOrNull(
      'resume',
      () => _dataSource.loadResume(_serverId, startIndex: offset),
    );
    final nextUpFuture = _loadRowOrNull(
      'next up',
      () => _dataSource.loadNextUp(_serverId, startIndex: offset),
    );
    final resumeRow = await resumeFuture;
    final nextUpRow = await nextUpFuture;
    if (resumeRow == null && nextUpRow == null) return;
    _rowOffsets[row.id] = offset + _rowPageSize;

    final appended = appendNewArrivals(row.items, [
      ..._prefs.filterContinueWatching(resumeRow?.items ?? const []),
      ..._prefs.filterNextUp(nextUpRow?.items ?? const []),
    ]);
    final addedNothing = appended.length == row.items.length;

    final items = _filterEmptyElements(appended);
    final index = _rows.indexWhere((r) => r.id == row.id);
    if (index < 0) return;
    _rows = List.of(_rows);
    _rows[index] = _rows[index].copyWith(
      items: items,
      totalCount: addedNothing ? items.length : null,
    );
    notifyListeners();
  }

  static const _seerrEnrichConcurrency = 5;
  static const _seerrRowIdPrefix = 'seerr_';

  /// Last page fetched per Seerr row. Seerr counts in pages where the rest of
  /// the home rows count in items, so this can't share `_rowOffsets`.
  final Map<String, int> _seerrRowPages = {};

  /// The live slider behind each Seerr slider row, kept for paging.
  final Map<String, SeerrDiscoverSlider> _seerrSliderRows = {};

  /// A row for a slider an admin set up on Seerr's discover page. One Seerr
  /// no longer has, or has switched off, is left off Home rather than shown
  /// empty.
  Future<List<HomeRow>> _loadSeerrSliderRow(HomeSectionConfig cfg) async {
    try {
      final repo = await GetIt.instance.getAsync<SeerrRepository>();
      await repo.ensureInitialized();
      if (!repo.isAvailable) return const [];

      final slider = findSeerrSliderFor(cfg, await repo.getDiscoverSliders());
      if (slider == null || !slider.isSupported) return const [];

      final page = await repo.getSliderPage(slider);
      final items = _seerrAggregatedItems(
        page.results,
        null,
        GetIt.instance<SeerrPreferences>().blockNsfw,
      );
      _seerrRowPages[cfg.stableId] = 1;
      _seerrSliderRows[cfg.stableId] = slider;
      return [
        _seerrRow(
          cfg.stableId,
          slider.title,
          items,
          totalCount: page.totalPages > 1 ? items.length + 1 : items.length,
        ),
      ];
    } catch (e) {
      debugPrint('[SeerrHomeRow] Failed to load Seerr slider row: $e');
      return const [];
    }
  }

  /// Appends the next page of a slider row, the way [_loadMoreSeerrRow] does
  /// for the built-in Seerr rows.
  Future<void> _loadMoreSeerrSliderRow(
    int rowIndex,
    SeerrDiscoverSlider slider,
  ) async {
    final row = _rows[rowIndex];
    final repo = await GetIt.instance.getAsync<SeerrRepository>();
    await repo.ensureInitialized();
    if (!repo.isAvailable) return;

    final nextPage = (_seerrRowPages[row.id] ?? 1) + 1;
    final page = await repo.getSliderPage(slider, page: nextPage);
    _seerrRowPages[row.id] = nextPage;
    _appendSeerrRowItems(
      row,
      page.results,
      null,
      exhausted: nextPage >= page.totalPages,
    );
  }

  /// Seerr said that it is there but that this account has no way in, or it
  /// said nothing at all.
  static Never _seerrMissing(SeerrRepository repo) =>
      throw repo.serverReportsEnabled
      ? const _SeerrNotConnected()
      : StateError('Seerr did not sign in');

  Future<List<HomeRow>> _loadSeerrRow(
    SeerrRowType type,
    String title,
    String rowId,
  ) async {
    try {
      final repo = await GetIt.instance.getAsync<SeerrRepository>();
      final seerrPrefs = GetIt.instance<SeerrPreferences>();
      await repo.ensureInitialized();
      if (!repo.isAvailable) _seerrMissing(repo);

      final blockNsfw = seerrPrefs.blockNsfw;
      final limit = seerrPrefs.fetchLimit.limit;

      List<SeerrDiscoverItem> rawItems = [];
      var hasMorePages = false;

      if (type == SeerrRowType.movieGenres) {
        final genres = await repo.getGenreSliderMovies();
        return [
          _seerrRow(rowId, title, [
            for (final g in genres)
              _seerrFilterItem(
                id: g.id.toString(),
                name: g.name,
                imagePath: seerrGenreBackdropUrl(g.id, g.backdrops) ?? '',
                type: 'Genre',
                mediaType: 'movie',
                filterType: 'genre',
              ),
          ]),
        ];
      } else if (type == SeerrRowType.seriesGenres) {
        final genres = await repo.getGenreSliderTv();
        return [
          _seerrRow(rowId, title, [
            for (final g in genres)
              _seerrFilterItem(
                id: g.id.toString(),
                name: g.name,
                imagePath: seerrGenreBackdropUrl(g.id, g.backdrops) ?? '',
                type: 'Genre',
                mediaType: 'tv',
                filterType: 'genre',
              ),
          ]),
        ];
      } else if (type == SeerrRowType.networks) {
        return [
          _seerrRow(rowId, title, [
            for (final n in SeerrDiscoverViewModel.popularNetworks)
              _seerrFilterItem(
                id: n.id.toString(),
                name: n.name,
                imagePath: n.logoPath ?? '',
                type: 'Network',
                mediaType: 'tv',
                filterType: 'network',
              ),
          ]),
        ];
      } else if (type == SeerrRowType.studios) {
        return [
          _seerrRow(rowId, title, [
            for (final s in SeerrDiscoverViewModel.popularStudios)
              _seerrFilterItem(
                id: s.id.toString(),
                name: s.name,
                imagePath: s.logoPath ?? '',
                type: 'Studio',
                mediaType: 'movie',
                filterType: 'studio',
              ),
          ]),
        ];
      } else if (type == SeerrRowType.recentRequests) {
        final user = await repo.getCurrentUser();
        final response = await repo.getRequests(
          requestedBy: user.canViewAllRequests ? null : user.id,
          limit: limit,
        );
        rawItems = await _enrichSeerrItems(
          repo,
          _seerrItemsFromRequests(response.results),
        );
        hasMorePages = (response.pageInfo?.pages ?? 1) > 1;
      } else if (type == SeerrRowType.recentlyAdded) {
        final media = await repo.getRecentlyAdded(limit: limit);
        final mapped = media
            .map(
              (m) => SeerrDiscoverItem(
                id: m.tmdbId ?? m.id,
                title: m.title,
                name: m.name,
                overview: m.overview,
                releaseDate: m.releaseDate,
                firstAirDate: m.firstAirDate,
                mediaType: m.mediaType,
                posterPath: m.posterPath,
                backdropPath: m.backdropPath,
                mediaInfo: SeerrMediaInfo(
                  id: m.id,
                  tmdbId: m.tmdbId,
                  status: m.status,
                ),
              ),
            )
            .toList();
        rawItems = await _enrichSeerrItems(repo, mapped);
      } else {
        final page = await _loadSeerrPage(repo, type, page: 1, limit: limit);
        if (page != null) {
          rawItems = type == SeerrRowType.yourWatchlist
              ? await _enrichSeerrItems(repo, page.results)
              : page.results;
          hasMorePages = page.totalPages > 1;
        }
      }

      final items = _seerrAggregatedItems(rawItems, type, blockNsfw);
      _seerrRowPages[rowId] = 1;

      // Paging keys off `hasMore`, so a row with further pages has to claim a
      // total above what it holds. The real total is no help because the
      // filtering above drops items the count still includes.
      return [
        _seerrRow(
          rowId,
          title,
          items,
          totalCount: hasMorePages ? items.length + 1 : items.length,
        ),
      ];
    } catch (e) {
      debugPrint('[SeerrHomeRow] Failed to load Seerr row $type: $e');
      // An empty answer takes these two off Home ([_emptyIsMeaningful]), so a
      // failure must not pass for one.
      if (type == SeerrRowType.recentRequests ||
          type == SeerrRowType.yourWatchlist) {
        rethrow;
      }
      return [];
    }
  }

  static const forYouRowId = 'seerr_for_you';

  /// Personal picks to request: what TMDB recommends next to the titles the
  /// viewer watched lately or favourited, minus what the server already has.
  Future<List<HomeRow>> _loadSeerrForYouRow(
    AppLocalizations l10n, {
    bool forceRefresh = false,
  }) async {
    try {
      final repo = await GetIt.instance.getAsync<SeerrRepository>();
      await repo.ensureInitialized();
      if (!repo.isAvailable) return [];
      final blockNsfw = GetIt.instance<SeerrPreferences>().blockNsfw;

      final taste = _taste();
      final picks = await ForYouService.instance.load(
        serverId: _serverId,
        loadHistory: () => _dataSource.loadTasteHistory(_serverId),
        fetchRecommendations: (seed) => seedRecommendations(repo, seed),
        loadExtras: () => _loadTasteExtras(repo, taste.profile),
        weigh: taste.weigh,
        hidden: {...taste.feedback.hiddenKeys, ...taste.profile.seenKeys},
        blockAdult: blockNsfw,
        forceRefresh: forceRefresh,
      );
      _maybePromptTaste(taste.profile);
      final ranked = await _vjodRerankForYou(picks);

      final items = <AggregatedItem>[];
      for (final pick in ranked) {
        // Same card shape and NSFW filtering as the other Seerr rows.
        final base = _seerrAggregatedItems([pick.item], null, blockNsfw);
        if (base.isEmpty) continue;
        items.add(
          AggregatedItem(
            id: base.first.id,
            serverId: base.first.serverId,
            rawData: {
              ...base.first.rawData,
              'Type': pick.mediaType == 'tv' ? 'Series' : 'Movie',
              'SeerrMediaType': pick.mediaType,
              tasteGenreIdsKey: pick.item.genreIds,
              forYouFlag: true,
              forYouReasonKey: pick.because.title,
            },
          ),
        );
      }
      // No history yet, or nothing left to suggest: no row rather than an
      // empty one.
      if (items.isEmpty) return [];
      return [
        _seerrRow(forYouRowId, l10n.seerrForYouRow, items,
            totalCount: items.length),
      ];
    } catch (e) {
      debugPrint('[SeerrHomeRow] Failed to load For You row: $e');
      return [];
    }
  }

  /// For You, weighed once more by VJOD: how much the viewer trusts the
  /// source that brought each pick (Trakt or TMDB, learned from "J'ai aimé"
  /// and "Bof"), what the votes say of its genres, and what MDBList's critics
  /// and audiences agree on. Titles several sources point at already lead,
  /// from [ForYouRanker]. The sources shown are remembered, so a vote can be
  /// traced back to the one that suggested it.
  Future<List<ForYouPick>> _vjodRerankForYou(List<ForYouPick> picks) async {
    final signals = _vjodSignalsNow();
    if (!signals.enabled || picks.isEmpty) return picks;
    String sourceOf(ForYouPick pick) =>
        pick.because.source == TasteSource.trakt ? 'trakt' : 'tmdb';

    final ratings = <String, Map<String, double>?>{};
    try {
      final mdb = GetIt.instance<MdbListRepository>();
      await Future.wait([
        for (final pick in picks.take(10))
          mdb
              .getRatings(tmdbId: '${pick.item.id}', mediaType: pick.mediaType)
              .then((r) => ratings[pick.key] = r)
              .catchError((Object _) => null),
      ]).timeout(const Duration(seconds: 2));
    } catch (_) {
      // MDBList is a bonus: what came back in time counts, the rest is 1.
    }

    final scored = [
      for (final (index, pick) in picks.indexed)
        (
          pick: pick,
          score:
              pick.score *
              (signals.sourceWeights[sourceOf(pick)] ?? 1) *
              VjodVotes.factorFor(
                TasteGenre.of(pick.item.genreIds, pick.mediaType),
                signals.genreBias,
              ) *
              VjodPersonalizer.ratingsFactor(ratings[pick.key]),
          index: index,
        ),
    ]..sort((a, b) {
        final byScore = b.score.compareTo(a.score);
        return byScore != 0 ? byScore : a.index.compareTo(b.index);
      });

    _noteVjodShown({for (final pick in picks) pick.key: sourceOf(pick)});
    return [for (final s in scored) s.pick];
  }

  final Map<String, String> _vjodShown = {};
  Timer? _vjodShownFlush;

  /// Remembers which source showed which titles, written once the rows of a
  /// refresh are all in.
  void _noteVjodShown(Map<String, String> bySource) {
    if (_disposedVjod || bySource.isEmpty) return;
    _vjodShown.addAll(bySource);
    _vjodShownFlush?.cancel();
    _vjodShownFlush = Timer(const Duration(seconds: 3), () {
      final prefs = GetIt.instance<SeerrPreferences>();
      final votes = VjodVotes.decode(
        prefs.vjodVotesJson,
      ).noteSuggested(Map.of(_vjodShown));
      _vjodShown.clear();
      unawaited(prefs.setVjodVotesJson(votes.encode()));
    });
  }

  static const top10MoviesRowId = 'top10_movies';

  /// The card that switches the Top 10 between films and series.
  static const top10SwitchFlag = 'Top10Switch';

  bool _top10Switches = false;
  bool _top10ShowsSeries = false;

  /// Whether the films' Top 10 can switch to series, and is showing them.
  bool get top10Switches => _top10Switches;
  bool get top10ShowsSeries => _top10ShowsSeries;

  /// VJOD puts the switch in the row's head instead of a first card.
  static bool get _switchInHeader =>
      ThemeRegistry.active.id == ThemeRegistry.vjodId ||
      ThemeRegistry.active.id == ThemeRegistry.ecrinId;

  /// Shows the Top 10 series, or films, in the films' row. The choice shows
  /// at once: the first time, its titles take a few seconds. False when none
  /// came, and the row is back to what it was showing.
  Future<bool> showTop10({required bool series}) async {
    if (series == _top10ShowsSeries) return true;
    _top10ShowsSeries = series;
    notifyListeners();
    final rows = await _loadTop10Row(currentAppLocalizations(), 'movie');
    if (rows.isNotEmpty) {
      _replaceRowById(rows.single);
      return true;
    }
    // Pressed again since: that press answers for itself.
    if (series != _top10ShowsSeries) return true;
    _top10ShowsSeries = !series;
    notifyListeners();
    return false;
  }

  static const top10SeriesRowId = 'top10_series';
  static const surpriseRowId = 'surprise';

  /// Marks a Surprise card, so a tap starts playback instead of the page.
  static const surpriseFlag = 'MoonfinSurprise';

  /// Whether [row] is a Top 10, drawn with its rank on each card.
  static bool isTop10Row(HomeRow row) =>
      row.id == top10MoviesRowId || row.id == top10SeriesRowId;

  /// Votes a title needs before its rating can top the year's chart, so a
  /// film rated 9 by a dozen people stays out of it.
  static const _yearChartMinVotes = {'movie': 300, 'tv': 150};

  /// The Top 10 films or series ([mediaType] `movie` or `tv`), whatever the
  /// server holds: a title still to request opens the request sheet like the
  /// other suggestions.
  Future<List<HomeRow>> _loadTop10Row(
    AppLocalizations l10n,
    String section, {
    bool forceRefresh = false,
  }) async {
    final series = _top10ShowsSeries;
    final rows = await _loadTop10Of(
      l10n,
      section,
      series: series,
      forceRefresh: forceRefresh,
    );
    // Switched while these were on their way: the row would contradict the
    // button lit above it.
    if (_top10Switches && section == 'movie' && series != _top10ShowsSeries) {
      return _loadTop10Row(l10n, section);
    }
    return rows;
  }

  Future<List<HomeRow>> _loadTop10Of(
    AppLocalizations l10n,
    String section, {
    required bool series,
    required bool forceRefresh,
  }) async {
    // The films' row takes the series' place when they share it.
    final switches = _top10Switches && section == 'movie';
    final mediaType = switches && series ? 'tv' : section;
    final isTv = mediaType == 'tv';
    try {
      final repo = await GetIt.instance.getAsync<SeerrRepository>();
      await repo.ensureInitialized();
      if (!repo.isAvailable) return [];
      final prefs = GetIt.instance<SeerrPreferences>();
      final chart = await _top10Chart(
        repo,
        mediaType,
        yearBest: prefs.top10YearBest,
        forceRefresh: forceRefresh,
      );
      final items = [
        for (final pick in chart)
          ?_suggestionCard(pick, mediaType, blockNsfw: prefs.blockNsfw),
      ].take(10).toList();
      // A Top 3 isn't much of a chart.
      if (items.length < 3) return [];
      if (switches && !_switchInHeader) {
        items.insert(
          0,
          AggregatedItem(
            id: top10SwitchFlag,
            serverId: 'seerr',
            rawData: {
              'Name': isTv ? l10n.top10SwitchToMovies : l10n.top10SwitchToSeries,
              'Type': 'Genre',
              top10SwitchFlag: true,
            },
          ),
        );
      }
      return [
        HomeRow(
          id: section == 'tv' ? top10SeriesRowId : top10MoviesRowId,
          title: switches
              ? l10n.top10Row
              : (isTv ? l10n.top10SeriesRow : l10n.top10MoviesRow),
          rowType: HomeRowType.pluginDynamic,
          items: items,
          totalCount: items.length,
        ),
      ];
    } catch (e) {
      debugPrint('[Top10] Failed to load the Top 10 $mediaType row: $e');
      return [];
    }
  }

  /// Charts move by the day at most, and one costs a call per source, so it
  /// is kept a few hours.
  static const _chartLifetime = Duration(hours: 3);
  final Map<String, ({DateTime at, List<SeerrDiscoverItem> chart})>
  _chartCache = {};

  /// The titles of a Top 10 in order, longer than ten so the adult filter
  /// can take some out.
  ///
  /// By default, what is popular right now: the charts of every streaming
  /// service in the viewer's country, the week's trends on TMDB and what
  /// the members of Trakt and BetaSeries watch most, fused so a title on
  /// several of them ranks higher and shows once, minus what is popular but
  /// poorly rated. A source that fails is left out. With [yearBest], the best
  /// rated releases of the last twelve months instead. Either way, a film
  /// still only in cinemas makes way.
  Future<List<SeerrDiscoverItem>> _top10Chart(
    SeerrRepository repo,
    String mediaType, {
    required bool yearBest,
    required bool forceRefresh,
  }) async {
    final isTv = mediaType == 'tv';
    final region = PlatformDispatcher.instance.locale.countryCode ?? 'FR';
    final key = '$mediaType|$yearBest|$region';
    final cached = _chartCache[key];
    if (!forceRefresh &&
        cached != null &&
        DateTime.now().difference(cached.at) < _chartLifetime) {
      return cached.chart;
    }

    List<SeerrDiscoverItem> chart;
    if (yearBest) {
      final window = yearChartWindow(DateTime.now());
      final results = await _chartPage(
        () => isTv
            ? repo.discoverTv(
                sortBy: 'vote_average.desc',
                voteCountGte: _yearChartMinVotes['tv'],
                firstAirDateGte: window.from,
                firstAirDateLte: window.to,
              )
            : repo.discoverMovies(
                sortBy: 'vote_average.desc',
                voteCountGte: _yearChartMinVotes['movie'],
                primaryReleaseDateGte: window.from,
                primaryReleaseDateLte: window.to,
              ),
      );
      chart = chartPicks(results, limit: results.length);
    } else {
      // Charts that only name TMDB ids, to turn into cards below.
      final idCharts = Future.wait([
        for (final traktChart in TraktChart.values)
          _chartSource(
            () => GetIt.instance<TraktClient>().chart(traktChart, mediaType),
          ),
        _chartSource(
          () => isTv
              ? GetIt.instance<BetaSeriesClient>().showChart(country: region)
              : GetIt.instance<BetaSeriesClient>().movieChart(),
        ),
      ]);
      final charts = await Future.wait([
        _chartPage(
          () => isTv
              ? repo.getTrendingTv(limit: 20)
              : repo.getTrendingMovies(limit: 20),
        ),
        for (final provider in chartStreamingServices)
          _chartPage(
            () => repo.discoverOnStreamingService(
              mediaType: mediaType,
              region: region,
              providerId: provider,
            ),
          ),
      ]);
      // A title those rank that no other chart shows has no card yet.
      final known = {
        for (final c in charts)
          for (final item in c) item.id: item,
      };
      final idCards = await Future.wait([
        for (final ids in await idCharts)
          chartCards(
            ids,
            known: known,
            fetch: (tmdbId) => repo.getDiscoverItem(mediaType, tmdbId),
          ),
      ]);
      chart = [
        for (final item in fuseCharts([
          for (final c in [...charts, ...idCards]) chartPicks(c, limit: 20),
        ]))
          if (isWellRated(item)) item,
      ];
    }
    if (!isTv) chart = await _outAtHome(repo, chart);
    // Nothing came back: no row, and the next load asks again.
    if (chart.isNotEmpty) {
      _chartCache[key] = (at: DateTime.now(), chart: chart);
    }
    return chart;
  }

  /// What [fetch] brings, or nothing when it fails, so one source can't sink
  /// a row.
  static Future<List<T>> _chartSource<T>(
    Future<List<T>> Function() fetch,
  ) async {
    try {
      return await fetch();
    } catch (e) {
      debugPrint('[Charts] A source failed: $e');
      return const [];
    }
  }

  static Future<List<SeerrDiscoverItem>> _chartPage(
    Future<SeerrDiscoverPage> Function() fetch,
  ) => _chartSource(() async => (await fetch()).results);

  /// How far down a film chart the release dates are checked: enough for a
  /// Top 10 once the films still in cinemas are out.
  static const _homeCheckDepth = 16;

  /// The films of [chart] that can be watched at home, among the first
  /// [depth]: one still only in cinemas can't be had yet. A film the library
  /// holds stays, and so does one whose dates can't be read.
  Future<List<SeerrDiscoverItem>> _outAtHome(
    SeerrRepository repo,
    List<SeerrDiscoverItem> chart, {
    int depth = _homeCheckDepth,
  }) async {
    final now = DateTime.now();
    final head = chart.take(depth).toList();
    // A few at a time, so the server isn't flooded.
    final keep = await mapBounded<SeerrDiscoverItem, bool>(
      head,
      4,
      (film) => SeerrMediaStatus.isAvailable(film.mediaInfo?.status)
          ? Future.value(true)
          : repo
                .getMovieReleases(film.id)
                .then(
                  (releases) => isOutAtHome(releases, now),
                  onError: (Object e) => true,
                ),
    );
    return [
      for (final (i, film) in head.indexed)
        if (keep[i] ?? true) film,
    ];
  }

  static const frenchMoviesRowId = 'french_movies';
  static const frenchSeriesRowId = 'french_series';
  static const frenchClassicsRowId = 'french_classics';

  /// A French row ([section] is one of the French sections), whatever the
  /// server holds; a title still to request opens the request sheet.
  Future<List<HomeRow>> _loadFrenchRow(
    AppLocalizations l10n,
    HomeSectionType section, {
    bool forceRefresh = false,
  }) async {
    final (id, title, mediaType) = switch (section) {
      HomeSectionType.frenchSeries => (
        frenchSeriesRowId,
        l10n.frenchSeriesRow,
        'tv',
      ),
      HomeSectionType.frenchClassics => (
        frenchClassicsRowId,
        l10n.frenchClassicsRow,
        'movie',
      ),
      _ => (frenchMoviesRowId, l10n.frenchMoviesRow, 'movie'),
    };
    try {
      final repo = await GetIt.instance.getAsync<SeerrRepository>();
      await repo.ensureInitialized();
      if (!repo.isAvailable) return [];
      final prefs = GetIt.instance<SeerrPreferences>();
      final cached = _chartCache[id];
      final List<SeerrDiscoverItem> picks;
      if (!forceRefresh &&
          cached != null &&
          DateTime.now().difference(cached.at) < _chartLifetime) {
        picks = cached.chart;
      } else {
        picks = switch (section) {
          HomeSectionType.frenchSeries => await _frenchSeries(repo),
          HomeSectionType.frenchClassics => await _frenchClassics(repo),
          _ => await _frenchMovies(repo),
        };
        if (picks.isNotEmpty) {
          _chartCache[id] = (at: DateTime.now(), chart: picks);
        }
      }
      final items = [
        for (final pick in picks)
          ?_suggestionCard(pick, mediaType, blockNsfw: prefs.blockNsfw),
      ].take(20).toList();
      // A handful isn't worth a row.
      if (items.length < 5) return [];
      return [
        HomeRow(
          id: id,
          title: title,
          rowType: HomeRowType.pluginDynamic,
          items: items,
          totalCount: items.length,
        ),
      ];
    } catch (e) {
      debugPrint('[French] Failed to load the $id row: $e');
      return [];
    }
  }

  /// The best rated French titles (TMDB counts a title as French by its
  /// original language) between [from] and [to], among those enough people
  /// rated. Either end may stay open.
  static Future<List<SeerrDiscoverItem>> _frenchAcclaimed(
    SeerrRepository repo,
    String mediaType, {
    DateTime? from,
    DateTime? to,
    required int minVotes,
  }) => _chartPage(
    () => mediaType == 'tv'
        ? repo.discoverTv(
            language: 'fr',
            sortBy: 'vote_average.desc',
            voteCountGte: minVotes,
            firstAirDateGte: from == null ? null : tmdbDay(from),
            firstAirDateLte: to == null ? null : tmdbDay(to),
          )
        : repo.discoverMovies(
            language: 'fr',
            sortBy: 'vote_average.desc',
            voteCountGte: minVotes,
            primaryReleaseDateGte: from == null ? null : tmdbDay(from),
            primaryReleaseDateLte: to == null ? null : tmdbDay(to),
          ),
  );

  /// French cinema now: the hits of the last eighteen months, those France
  /// went to see most in cinemas this decade first, then the award winners
  /// and the best rated of the last five years, taking turns, then only what
  /// can be watched at home.
  ///
  /// This decade's hits are the admissions recorded in the app, taking turns
  /// with the French films TMDB ranks highest at the box office since the
  /// decade began, so a new hit shows up on its own.
  Future<List<SeerrDiscoverItem>> _frenchMovies(SeerrRepository repo) async {
    final now = DateTime.now();
    final decade = decadeOf(now);
    final winners = _chartSource(
      () => GetIt.instance<FilmAwardsClient>().frenchWinners(),
    );
    final (boxOffice, recent, acclaimed) = await (
      _chartPage(
        () => repo.discoverMovies(
          language: 'fr',
          sortBy: 'revenue.desc',
          primaryReleaseDateGte: tmdbDay(DateTime(decade)),
          primaryReleaseDateLte: tmdbDay(now),
        ),
      ),
      _chartPage(
        () => repo.discoverMovies(
          language: 'fr',
          primaryReleaseDateGte: tmdbDay(
            DateTime(now.year, now.month - 18, now.day),
          ),
          primaryReleaseDateLte: tmdbDay(now),
        ),
      ),
      _frenchAcclaimed(
        repo,
        'movie',
        from: DateTime(now.year - 5, now.month, now.day),
        minVotes: 300,
      ),
    ).wait;
    final known = {
      for (final film in [...boxOffice, ...recent, ...acclaimed]) film.id: film,
    };
    Future<SeerrDiscoverItem> fetch(int tmdbId) =>
        repo.getDiscoverItem('movie', tmdbId);
    final (recorded, awarded) = await (
      chartCards(
        frenchHitsByDecade[decade] ?? const [],
        known: known,
        fetch: fetch,
      ),
      winners.then((ids) => chartCards(ids, known: known, fetch: fetch)),
    ).wait;
    final hits = takeTurns([
      recorded,
      chartPicks(boxOffice, limit: 10),
    ], keyOf: tmdbKey);
    return _outAtHome(
      repo,
      takeTurns([
        takeTurns([hits, _worthShowing(recent)], keyOf: tmdbKey),
        awarded,
        chartPicks(acclaimed, limit: 20),
      ], keyOf: tmdbKey),
      depth: 20,
    );
  }

  /// French series: what France watched most this week on BetaSeries, the
  /// popular of the last three years and the best rated of the last ten,
  /// taking turns.
  Future<List<SeerrDiscoverItem>> _frenchSeries(SeerrRepository repo) async {
    final now = DateTime.now();
    final watched = _chartSource(
      () => GetIt.instance<BetaSeriesClient>().frenchShowChart(),
    );
    final (popular, acclaimed) = await (
      _chartPage(
        () => repo.discoverTv(
          language: 'fr',
          firstAirDateGte: tmdbDay(DateTime(now.year - 3, now.month, now.day)),
        ),
      ),
      _frenchAcclaimed(
        repo,
        'tv',
        from: DateTime(now.year - 10, now.month, now.day),
        minVotes: 100,
      ),
    ).wait;
    final watchedCards = await chartCards(
      await watched,
      known: {
        for (final show in [...popular, ...acclaimed]) show.id: show,
      },
      fetch: (tmdbId) => repo.getDiscoverItem('tv', tmdbId),
    );
    return takeTurns([
      watchedCards,
      _worthShowing(popular),
      chartPicks(acclaimed, limit: 20),
    ], keyOf: tmdbKey);
  }

  /// The classics of French cinema: the films France went to see most of
  /// all time and in the decades before this one, the latest first, taking
  /// turns with the best rated French films of all time. All long out, so no
  /// release check.
  Future<List<SeerrDiscoverItem>> _frenchClassics(SeerrRepository repo) async {
    final decade = decadeOf(DateTime.now());
    final pastDecades =
        frenchHitsByDecade.keys.where((d) => d < decade).toList()
          ..sort((a, b) => b.compareTo(a));
    final acclaimed = await _frenchAcclaimed(repo, 'movie', minVotes: 1000);
    final hits = await chartCards(
      takeTurns([
        frenchHitsAllTime,
        for (final past in pastDecades) frenchHitsByDecade[past]!,
      ]),
      known: {for (final film in acclaimed) film.id: film},
      fetch: (tmdbId) => repo.getDiscoverItem('movie', tmdbId),
      depth: 20,
    );
    return takeTurns([hits, chartPicks(acclaimed, limit: 20)], keyOf: tmdbKey);
  }

  /// The titles of a popularity list fit to show: with a poster, each once,
  /// and not popular for the wrong reasons.
  static List<SeerrDiscoverItem> _worthShowing(List<SeerrDiscoverItem> list) =>
      [
        for (final item in chartPicks(list, limit: 20))
          if (isWellRated(item)) item,
      ];

  /// A movie and a series to start without choosing, drawn fresh on each
  /// load, the way Netflix's Play Something works.
  Future<List<HomeRow>> _loadSurpriseRow(AppLocalizations l10n) async {
    try {
      final picks = await _dataSource.loadSurprisePicks(_serverId);
      if (picks.isEmpty) return [];
      final items = [
        for (final pick in picks)
          AggregatedItem(
            id: pick.id,
            serverId: pick.serverId,
            rawData: {...pick.rawData, surpriseFlag: true},
          ),
      ];
      return [
        HomeRow(
          id: surpriseRowId,
          title: l10n.surpriseRow,
          rowType: HomeRowType.pluginDynamic,
          items: items,
          totalCount: items.length,
        ),
      ];
    } catch (e) {
      debugPrint('[Surprise] Failed to load the Surprise row: $e');
      return [];
    }
  }

  /// Marks a For You card, so a tap offers the request instead of the page.
  static const forYouFlag = 'SeerrForYou';

  /// The title that earned a For You card its place.
  static const forYouReasonKey = 'SeerrForYouBecause';

  static const myRequestsRowId = 'seerr_my_requests';
  static const becauseRowIdPrefix = 'seerr_because_';

  /// Where a My Requests card stands, a [MyRequestState] name.
  static const myRequestStateKey = 'MoonfinRequestState';

  /// How far a My Requests download got, from 0 to 1.
  static const myRequestProgressKey = 'MoonfinRequestProgress';

  /// Told the titles of requests that came through since the last look, so
  /// the screen can announce them. Set by the home screen.
  void Function(List<String> titles)? onRequestsReady;

  /// The viewer's own requests, what can be watched first, then what is
  /// downloading or waiting, with how far each one got.
  Future<List<HomeRow>> _loadMyRequestsRow(AppLocalizations l10n) async {
    try {
      final repo = await GetIt.instance.getAsync<SeerrRepository>();
      await repo.ensureInitialized();
      if (!repo.isAvailable) _seerrMissing(repo);
      final seerrPrefs = GetIt.instance<SeerrPreferences>();

      final user = await repo.getCurrentUser();
      final response = await repo.getRequests(
        requestedBy: user.id,
        sort: 'modified',
        limit: 50,
      );
      final now = DateTime.now();
      var entries = myRequestEntries(response.results, now: now);
      // Seerr can lag behind the library: a title already in it is ready.
      final candidates = [
        for (final e in libraryCandidates(entries))
          if (e.media.tmdbId != null) e,
      ];
      if (candidates.isNotEmpty) {
        final inLibrary = await _dataSource.loadLibraryTmdbKeys(_serverId, [
          for (final e in candidates)
            (
              mediaType: e.request.type == 'tv' ? 'tv' : 'movie',
              tmdbId: e.media.tmdbId!,
            ),
        ]);
        entries = promoteInLibrary(entries, inLibrary, now: now);
        SeerrPageCache.libraryHolds(inLibrary);
      }

      final ready = newlyReady(entries, seerrPrefs.announcedReadyRequests);
      final announced = {
        ...?seerrPrefs.announcedReadyRequests,
        for (final e in entries)
          if (e.state == MyRequestState.ready) e.readyKey,
      };
      // Old keys add up: keep only the latest few hundred.
      final keep = announced.length > 300
          ? announced.skip(announced.length - 300).toList()
          : announced.toList();
      await seerrPrefs.setAnnouncedReadyRequests(keep);

      if (entries.isEmpty) return [];
      final enriched = await _enrichSeerrItems(
        repo,
        _seerrItemsFromRequests([for (final e in entries) e.request]),
      );
      final byKey = {
        for (final e in entries) e.key: e,
      };
      // A request's own media carries no title (only a TMDB id and a status),
      // so the "ready to watch" notice read an empty name and showed nothing.
      // The real titles live in the enriched details, keyed by mediaType:id.
      final titleByKey = {
        for (final raw in enriched) '${raw.mediaType}:${raw.id}': raw.displayTitle,
      };
      final items = <AggregatedItem>[];
      for (final raw in enriched) {
        final entry = byKey['${raw.mediaType}:${raw.id}'];
        if (entry == null) continue;
        final base = _seerrAggregatedItems(
          [raw],
          SeerrRowType.recentRequests,
          seerrPrefs.blockNsfw,
        );
        if (base.isEmpty) continue;
        items.add(
          AggregatedItem(
            id: base.first.id,
            serverId: base.first.serverId,
            rawData: {
              ...base.first.rawData,
              myRequestStateKey: entry.state.name,
              myRequestProgressKey: ?entry.progress,
            },
          ),
        );
      }

      if (ready.isNotEmpty) {
        onRequestsReady?.call([
          for (final e in ready)
            titleByKey[e.key] ?? e.media.title ?? e.media.name ?? '',
        ]..removeWhere((t) => t.isEmpty));
      }
      if (items.isEmpty) return [];
      return [
        _seerrRow(myRequestsRowId, l10n.myRequestsRow, items,
            totalCount: items.length),
      ];
    } catch (e) {
      debugPrint('[SeerrHomeRow] Failed to load My Requests row: $e');
      // No request left takes the row off Home ([_emptyIsMeaningful]), so a
      // failure must not pass for it.
      rethrow;
    }
  }

  /// "Because you watched X" rows, one per title the viewer cares about
  /// most, from the same Seerr calls as the For You row.
  Future<List<HomeRow>> _loadBecauseRows(
    AppLocalizations l10n, {
    bool forceRefresh = false,
  }) async {
    try {
      final repo = await GetIt.instance.getAsync<SeerrRepository>();
      await repo.ensureInitialized();
      if (!repo.isAvailable) return [];
      final blockNsfw = GetIt.instance<SeerrPreferences>().blockNsfw;

      final taste = _taste();
      final rows = await ForYouService.instance.loadBecauseRows(
        serverId: _serverId,
        loadHistory: () => _dataSource.loadTasteHistory(_serverId),
        fetchRecommendations: (seed) => seedRecommendations(repo, seed),
        loadExtras: () => _loadTasteExtras(repo, taste.profile),
        weigh: taste.weigh,
        hidden: {...taste.feedback.hiddenKeys, ...taste.profile.seenKeys},
        blockAdult: blockNsfw,
        forceRefresh: forceRefresh,
      );

      final result = <HomeRow>[];
      for (final row in rows) {
        final items = <AggregatedItem>[];
        for (final entry in row.items) {
          final card = _suggestionCard(
            entry.item,
            entry.mediaType,
            reason: row.seed.title,
            blockNsfw: blockNsfw,
          );
          if (card != null) items.add(card);
        }
        if (items.length < 5) continue;
        result.add(
          _seerrRow(
            '$becauseRowIdPrefix${row.seed.mediaType}_${row.seed.tmdbId}',
            row.seed.source == TasteSource.watched
                ? l10n.becauseYouWatched(row.seed.title)
                : l10n.becauseYouLike(row.seed.title),
            items,
            totalCount: items.length,
          ),
        );
      }
      return result;
    } catch (e) {
      debugPrint('[SeerrHomeRow] Failed to load Because rows: $e');
      return [];
    }
  }

  static const sagaRowId = 'seerr_sagas';
  static const gemsRowId = 'seerr_gems';
  static const upcomingRowId = 'seerr_upcoming';
  static const familyRowId = 'family_night';

  /// A Seerr suggestion as a card. Something to ask for opens the request
  /// sheet, under [reason] when there is one; what the library holds or
  /// already awaits opens its page.
  AggregatedItem? _suggestionCard(
    SeerrDiscoverItem item,
    String mediaType, {
    String? reason,
    required bool blockNsfw,
  }) {
    // Kept like the request rows, so what the library holds stays.
    final base = _seerrAggregatedItems(
      [item],
      SeerrRowType.recentRequests,
      blockNsfw,
    );
    if (base.isEmpty) return null;
    final requestable = _isRequestable(item.mediaInfo?.status);
    return AggregatedItem(
      id: base.first.id,
      serverId: base.first.serverId,
      rawData: {
        ...base.first.rawData,
        'Type': mediaType == 'tv' ? 'Series' : 'Movie',
        'SeerrMediaType': mediaType,
        tasteGenreIdsKey: item.genreIds,
        if (requestable) forYouFlag: true,
        if (requestable && reason != null) forYouReasonKey: reason,
      },
    );
  }

  /// The next film of each saga the viewer is part way through, whether the
  /// library has it or it is one request away.
  Future<List<HomeRow>> _loadSagaRow(
    AppLocalizations l10n, {
    bool forceRefresh = false,
  }) async {
    try {
      final repo = await GetIt.instance.getAsync<SeerrRepository>();
      await repo.ensureInitialized();
      if (!repo.isAvailable) return [];
      final prefs = GetIt.instance<SeerrPreferences>();
      final blockNsfw = prefs.blockNsfw;
      final feedback = TasteFeedback.decode(prefs.tasteFeedbackJson);

      final picks = await SagaService.instance.load(
        serverId: _serverId,
        loadWatched: () async {
          final history = await _dataSource.loadTasteHistory(_serverId);
          return [
            for (final item in history.recent)
              if (item.type == 'Movie')
                if (int.tryParse(item.tmdbId ?? '') case final id?
                    when id > 0)
                  (tmdbId: id, title: item.name),
          ];
        },
        collectionOf: (tmdbId) async =>
            (await repo.getMovieDetails(tmdbId)).collection?.id,
        fetchCollection: repo.getCollectionDetails,
        exclude: feedback.hiddenKeys,
        blockAdult: blockNsfw,
        forceRefresh: forceRefresh,
      );

      final items = [
        for (final pick in picks)
          if (_suggestionCard(
                pick.item,
                'movie',
                reason: pick.afterTitle,
                blockNsfw: blockNsfw,
              )
              case final card?)
            card,
      ];
      if (items.isEmpty) return [];
      return [
        _seerrRow(sagaRowId, l10n.sagaRow, items, totalCount: items.length),
      ];
    } catch (e) {
      debugPrint('[SeerrHomeRow] Failed to load Saga row: $e');
      return [];
    }
  }

  /// Well-loved titles few people know, close to what the viewer likes.
  Future<List<HomeRow>> _loadGemsRow(
    AppLocalizations l10n, {
    bool forceRefresh = false,
  }) async {
    try {
      final repo = await GetIt.instance.getAsync<SeerrRepository>();
      await repo.ensureInitialized();
      if (!repo.isAvailable) return [];
      final blockNsfw = GetIt.instance<SeerrPreferences>().blockNsfw;
      final taste = _taste();

      final picks = await ForYouService.instance.loadGems(
        serverId: _serverId,
        loadHistory: () => _dataSource.loadTasteHistory(_serverId),
        fetchRecommendations: (seed) => seedRecommendations(repo, seed),
        loadExtras: () => _loadTasteExtras(repo, taste.profile),
        weigh: taste.weigh,
        hidden: {...taste.feedback.hiddenKeys, ...taste.profile.seenKeys},
        blockAdult: blockNsfw,
        forceRefresh: forceRefresh,
      );

      final items = [
        for (final pick in picks)
          if (_suggestionCard(
                pick.item,
                pick.mediaType,
                reason: pick.because.title,
                blockNsfw: blockNsfw,
              )
              case final card?)
            card,
      ];
      if (items.length < 5) return [];
      return [
        _seerrRow(gemsRowId, l10n.gemsRow, items, totalCount: items.length),
      ];
    } catch (e) {
      debugPrint('[SeerrHomeRow] Failed to load Gems row: $e');
      return [];
    }
  }

  /// What comes out in the year ahead that the viewer would want, to
  /// request before it is out.
  Future<List<HomeRow>> _loadUpcomingRow(
    AppLocalizations l10n, {
    bool forceRefresh = false,
  }) async {
    try {
      final repo = await GetIt.instance.getAsync<SeerrRepository>();
      await repo.ensureInitialized();
      if (!repo.isAvailable) return [];
      final blockNsfw = GetIt.instance<SeerrPreferences>().blockNsfw;
      final taste = _taste();

      Future<List<(SeerrDiscoverItem, String)>> listed(
        Future<SeerrDiscoverPage> Function({int page}) fetch,
        String mediaType,
      ) async {
        try {
          final pages = await Future.wait([fetch(page: 1), fetch(page: 2)]);
          return [
            for (final page in pages)
              for (final item in page.results) (item, mediaType),
          ];
        } catch (e) {
          debugPrint('[SeerrHomeRow] Upcoming $mediaType failed: $e');
          return const [];
        }
      }

      final (raw, movies, series) = await (
        ForYouService.instance.loadRaw(
          serverId: _serverId,
          loadHistory: () => _dataSource.loadTasteHistory(_serverId),
          fetchRecommendations: (seed) => seedRecommendations(repo, seed),
          loadExtras: () => _loadTasteExtras(repo, taste.profile),
          forceRefresh: forceRefresh,
        ),
        listed(repo.getUpcomingMovies, 'movie'),
        listed(repo.getUpcomingTv, 'tv'),
      ).wait;

      final picks = UpcomingPicks.rank(
        seeds: raw.seeds,
        recommendationsBySeed: raw.recommendations,
        upcoming: takeTurns([movies, series]),
        excludeKeys: {...raw.exclude, ...taste.feedback.hiddenKeys},
        blockAdult: blockNsfw,
        weigh: taste.weigh,
      );
      final items = [
        for (final pick in picks)
          if (_suggestionCard(
                pick.item,
                pick.mediaType,
                reason: switch (pick.because?.title) {
                  final title? when title.isNotEmpty => title,
                  _ => null,
                },
                blockNsfw: blockNsfw,
              )
              case final card?)
            card,
      ];
      if (items.length < 5) return [];
      return [
        _seerrRow(
          upcomingRowId,
          l10n.upcomingRow,
          items,
          totalCount: items.length,
        ),
      ];
    } catch (e) {
      debugPrint('[SeerrHomeRow] Failed to load Upcoming row: $e');
      return [];
    }
  }

  /// The id of the "Ce soir, plutôt…" row.
  static const vjodMoodRowId = 'vjod_mood';

  /// The sentence a VJOD row says under a title: why it is there.
  static const vjodWhyKey = 'VjodWhy';

  /// Which mood a tile of the mood row stands for.
  static const vjodMoodKey = 'VjodMood';

  VjodSignals? _vjodSignals;
  DateTime? _vjodSignalsAt;

  /// What VJOD knows of the viewer, read at most once a minute: every VJOD
  /// row of a refresh shares it.
  VjodSignals _vjodSignalsNow() {
    final now = DateTime.now();
    final cached = _vjodSignals;
    final at = _vjodSignalsAt;
    if (cached != null &&
        at != null &&
        now.difference(at) < const Duration(minutes: 1)) {
      return cached;
    }
    final prefs = GetIt.instance<SeerrPreferences>();
    final signals = VjodSignals.build(
      enabled: prefs.vjodPersonalize,
      journal: EveningJournal.decode(prefs.tonightJournalJson),
      profile: TasteProfile.decode(prefs.tasteProfileJson),
      mood: VjodMoodStore.read(prefs.vjodMood),
      votes: VjodVotes.decode(prefs.vjodVotesJson),
      now: now,
    );
    _vjodSignals = signals;
    _vjodSignalsAt = now;
    return signals;
  }

  /// Days since VJOD began, so what changes daily changes at the same time
  /// everywhere.
  static int get _vjodDay => DateTime.now().difference(DateTime(2026)).inDays;

  /// The collections that have a row of their own on Home, switched on.
  Set<String> _vjodCollectionsOnHome() => {
    for (final c in _prefs.activeHomeSectionConfigs)
      if (c.isBuiltin && c.type.vjodCollectionId != null)
        c.type.vjodCollectionId!,
  };

  /// Picks tonight's mood, or drops it when it was already the one, then
  /// redraws the VJOD rows with it.
  Future<void> setVjodMood(String? moodName, AppLocalizations l10n) async {
    final prefs = GetIt.instance<SeerrPreferences>();
    final current = VjodMoodStore.read(prefs.vjodMood);
    final picked = TonightMood.values.asNameMap()[moodName];
    final next = picked == current ? null : picked;
    await prefs.setVjodMood(next == null ? '' : VjodMoodStore.write(next));
    // The banner's "Ce soir" follows, so the evening has a single mood.
    if (next != null) {
      final tonight = TonightService.instance;
      await tonight.saveAnswers(tonight.suggestAnswers().copyWith(mood: next));
    }
    await refreshVjodRows(l10n);
  }

  /// Redraws every VJOD row on screen, after the mood or the personalization
  /// changed. The rows stay where they are; only what they hold moves.
  Future<void> refreshVjodRows(AppLocalizations l10n) async {
    _vjodSignals = null;
    final ids = [
      for (final row in _rows)
        // A row still waiting to be scrolled near loads with the mood anyway.
        if (row.id.startsWith('vjod_') && !_deferredSections.containsKey(row.id))
          row.id,
    ];
    await Future.wait([
      for (final id in ids)
        () async {
          final type = HomeSectionType.fromSerialized(id);
          if (!type.isVjodRow) return;
          final rows = await _loadVjodRow(type, l10n);
          if (rows.isNotEmpty) _replaceRowById(rows.first);
        }(),
    ]);
  }

  /// "Ce soir, plutôt…": six moods under the banner, today's one ticked.
  List<HomeRow> _vjodMoodRow(bool french) {
    final prefs = GetIt.instance<SeerrPreferences>();
    if (!prefs.vjodPersonalize) return [];
    final current = VjodMoodStore.read(prefs.vjodMood);
    final title = french ? 'Ce soir, plutôt…' : 'Tonight, rather…';
    return [
      HomeRow(
        id: vjodMoodRowId,
        title: current == null
            ? title
            : '$title ${VjodPersonalizer.moodLabel(current, french: french)}',
        rowType: HomeRowType.libraryTilesSmall,
        items: [
          for (final mood in TonightMood.values)
            AggregatedItem(
              id: 'vjod_mood_${mood.name}',
              serverId: _serverId,
              rawData: {
                'Name': mood == current
                    ? '✓ ${VjodPersonalizer.moodLabel(mood, french: french)}'
                    : VjodPersonalizer.moodLabel(mood, french: french),
                'Type': 'VjodMood',
                'CollectionType': '',
                vjodMoodKey: mood.name,
              },
            ),
        ],
        totalCount: TonightMood.values.length,
      ),
    ];
  }

  /// [item] with the sentence saying why it is in its row.
  static AggregatedItem _vjodWithWhy(
    AggregatedItem item,
    VjodPlaced<Object?> placed,
    VjodSignals signals,
    bool french,
  ) {
    final text = VjodPersonalizer.whyText(
      placed.why,
      because: placed.because,
      mood: signals.mood,
      french: french,
    );
    if (text == null) return item;
    return AggregatedItem(
      id: item.id,
      serverId: item.serverId,
      rawData: {...item.rawData, vjodWhyKey: text},
    );
  }

  /// A VJOD row. The two ready ones read the library; the others are a VJOD
  /// collection searched on Seerr, ending on a tile that opens the whole
  /// collection. Each one is shaped to the viewer by [VjodPersonalizer],
  /// which keeps a third of it for discoveries.
  Future<List<HomeRow>> _loadVjodRow(
    HomeSectionType type,
    AppLocalizations l10n,
  ) async {
    final french = l10n.localeName.startsWith('fr');
    if (type == HomeSectionType.vjodMood) return _vjodMoodRow(french);
    final signals = _vjodSignalsNow();
    final now = DateTime.now();

    if (type == HomeSectionType.vjodOutsideHabits) {
      return _loadVjodOutsideRow(type, french, signals);
    }

    final themeOfDay = type == HomeSectionType.vjodThemeOfDay;
    final ambianceOfDay = type == HomeSectionType.vjodAmbianceOfDay;
    final collection = themeOfDay
        ? vjodThemeOfDay(now)
        : ambianceOfDay
        ? vjodAmbianceOfDay(now, onHome: _vjodCollectionsOnHome())
        : vjodCollectionById(type.vjodCollectionId);
    if (collection == null) return [];
    final String title;
    if (ambianceOfDay) {
      title =
          '${french ? 'Ambiance du jour' : 'Mood of the day'} · ${collection.title(french)}';
    } else if (!themeOfDay) {
      title = collection.title(french);
    } else if (collection.months.isNotEmpty) {
      title = '${french ? 'De saison' : 'In season'} · ${collection.title(french)}';
    } else {
      title =
          '${french ? 'Thème du jour' : 'Theme of the day'} · ${collection.title(french)}';
    }
    final seed = _vjodDay * 31 + type.index;

    if (collection.readyOnly) {
      try {
        final items = await _dataSource.loadVjodReady(
          _serverId,
          short: type == HomeSectionType.vjodShortGems,
        );
        final placed = VjodPersonalizer.arrange(
          [
            for (final item in items)
              VjodCandidate(
                item: item,
                key: item.tmdbId == null
                    ? 'jellyfin:${item.id}'
                    : 'movie:${item.tmdbId}',
                genres: TasteGenre.fromNames(item.genres),
              ),
          ],
          // The library row only holds what was never played.
          signals.withoutWatched(),
          seed: seed,
        );
        if (placed.length < 4) return [];
        final shown = [
          for (final p in placed) _vjodWithWhy(p.item, p, signals, french),
        ];
        return [
          HomeRow(
            id: type.serializedName,
            title: title,
            rowType: HomeRowType.pluginDynamic,
            items: shown,
            totalCount: shown.length,
          ),
        ];
      } catch (e) {
        debugPrint('[VjodRow] Failed to load ${type.serializedName}: $e');
        return [];
      }
    }

    try {
      final repo = await GetIt.instance.getAsync<SeerrRepository>();
      await repo.ensureInitialized();
      if (!repo.isAvailable) return [];
      final found = await VjodCollectionService.loadRow(
        repo,
        collection,
        hidden: _taste().feedback.hiddenKeys,
      );
      final row = await _vjodSeerrRow(
        type,
        title,
        collection,
        found,
        signals,
        french,
        seed: seed,
      );
      return row == null ? [] : [row];
    } catch (e) {
      debugPrint('[VjodRow] Failed to load ${type.serializedName}: $e');
      return [];
    }
  }

  /// A row of Seerr titles from [collection], shaped to the viewer.
  Future<HomeRow?> _vjodSeerrRow(
    HomeSectionType type,
    String title,
    VjodCollection collection,
    List<SeerrDiscoverItem> found,
    VjodSignals signals,
    bool french, {
    required int seed,
    bool allDiscovery = false,
  }) async {
    final blockNsfw = GetIt.instance<SeerrPreferences>().blockNsfw;
    final taste = _taste();
    final mediaType = collection.query.mediaType;
    final placed = VjodPersonalizer.arrange(
      [
        for (final item in found)
          VjodCandidate(
            item: item,
            key: '$mediaType:${item.id}',
            genres: TasteGenre.of(item.genreIds, mediaType),
            taste: signals.enabled ? taste.weigh(item, mediaType) : 1,
          ),
      ],
      signals,
      seed: seed,
      allDiscovery: allDiscovery,
    );
    final items = [
      for (final p in placed)
        if (_suggestionCard(
              p.item,
              mediaType,
              reason: p.why == VjodWhy.recent ? p.because : null,
              blockNsfw: blockNsfw,
            )
            case final card?)
          _vjodWithWhy(card, p, signals, french),
    ];
    if (items.length < 5) return null;
    final shownItems = [for (final p in placed) p.item];
    _noteVjodShown({
      for (final item in shownItems) '$mediaType:${item.id}': 'vjod',
    });
    final cover = shownItems.firstWhere(
      (item) => (item.backdropPath ?? '').isNotEmpty,
      orElse: () => shownItems.first,
    );
    items.add(
      vjodSeeAllCard(
        collection,
        french,
        backdropPath: cover.backdropPath,
        posterPath: cover.posterPath,
      ),
    );
    return _seerrRow(
      type.serializedName,
      title,
      items,
      totalCount: items.length,
    );
  }

  /// "Hors de vos habitudes": one collection a day, among those whose genres
  /// the viewer rarely goes to, holding only what lies outside their usual
  /// genres. With personalization off, it is a plain daily pick.
  Future<List<HomeRow>> _loadVjodOutsideRow(
    HomeSectionType type,
    bool french,
    VjodSignals signals,
  ) async {
    try {
      final repo = await GetIt.instance.getAsync<SeerrRepository>();
      await repo.ensureInitialized();
      if (!repo.isAvailable) return [];
      final now = DateTime.now();
      // Nothing that already has a row of its own on Home today, so two
      // rows never tell the same story.
      final onHome = <String>{
        vjodThemeOfDay(now).id,
        ?vjodAmbianceOfDay(now, onHome: _vjodCollectionsOnHome())?.id,
        for (final t in HomeSectionType.values)
          if (t.vjodCollectionId case final id?) id,
      };
      final pool = [
        for (final c in vjodCollections)
          if (!c.readyOnly && c.inSeason(now) && !onHome.contains(c.id))
            if (!_vjodCollectionInComfort(c, signals.comfort)) c,
      ];
      if (pool.isEmpty) return [];
      final start = _vjodDay % pool.length;
      // A collection can come back thin once the usual genres are out: the
      // next one gets its chance, three at most.
      for (var i = 0; i < math.min(3, pool.length); i++) {
        final collection = pool[(start + i) % pool.length];
        final found = await VjodCollectionService.loadRow(
          repo,
          collection,
          hidden: _taste().feedback.hiddenKeys,
        );
        final title =
            '${french ? 'Hors de vos habitudes' : 'Off your beaten track'} · ${collection.title(french)}';
        final row = await _vjodSeerrRow(
          type,
          title,
          collection,
          found,
          signals,
          french,
          seed: _vjodDay * 31 + type.index,
          allDiscovery: signals.enabled,
        );
        if (row != null) return [row];
      }
      return [];
    } catch (e) {
      debugPrint('[VjodRow] Failed to load ${type.serializedName}: $e');
      return [];
    }
  }

  /// Whether [collection] is about genres the viewer always watches.
  static bool _vjodCollectionInComfort(
    VjodCollection collection,
    Set<TasteGenre> comfort,
  ) {
    final genre = collection.query.genre;
    if (genre == null || comfort.isEmpty) return false;
    final ids = [
      for (final part in genre.split(RegExp('[,|]')))
        if (int.tryParse(part.trim()) case final id?) id,
    ];
    return TasteGenre.of(ids, collection.query.mediaType).any(comfort.contains);
  }

  /// The tile closing a VJOD row: the whole collection, in the Seerr grid.
  /// It wears the artwork of one of the row's titles, so it never goes
  /// looking for a picture of its own name.
  static AggregatedItem vjodSeeAllCard(
    VjodCollection collection,
    bool french, {
    String? backdropPath,
    String? posterPath,
  }) =>
      AggregatedItem(
        id: collection.id,
        serverId: 'seerr',
        rawData: {
          'Name': french ? 'Tout voir' : 'See all',
          'Type': 'Folder',
          'Overview': collection.title(french),
          'FilterType': vjodFilterType,
          'FilterName': collection.title(french),
          'MediaType': collection.query.mediaType,
          'BackdropPath': backdropPath ?? '',
          'PosterPath': posterPath ?? '',
        },
      );

  /// Unwatched family films from the library, best rated first.
  Future<List<HomeRow>> _loadFamilyRow(AppLocalizations l10n) async {
    try {
      final items = await _dataSource.loadFamilyNight(_serverId);
      if (items.length < 4) return [];
      return [
        HomeRow(
          id: familyRowId,
          title: l10n.familyNightRow,
          rowType: HomeRowType.pluginDynamic,
          items: items,
          totalCount: items.length,
        ),
      ];
    } catch (e) {
      debugPrint('[FamilyNight] Failed to load the Family night row: $e');
      return [];
    }
  }

  /// The TMDB genre ids a suggestion card carries, for "Not interested".
  static const tasteGenreIdsKey = 'SeerrGenreIds';

  /// Asks the screen to show the taste questionnaire. [firstTime] opens it
  /// outright; otherwise it is a gentle reminder the viewer can ignore.
  void Function({required bool firstTime})? onTastePrompt;

  bool _tastePromptChecked = false;

  /// How often the taste reminder may come back.
  static const tasteReminderInterval = Duration(days: 30);

  ({TasteProfile profile, TasteFeedback feedback, TasteWeigher weigh})
  _taste() {
    final prefs = GetIt.instance<SeerrPreferences>();
    final profile = TasteProfile.decode(prefs.tasteProfileJson);
    final feedback = TasteFeedback.decode(prefs.tasteFeedbackJson);
    return (
      profile: profile,
      feedback: feedback,
      weigh: (item, mediaType) =>
          tasteFactor(item, mediaType, profile, feedback),
    );
  }

  Future<TasteExtras> _loadTasteExtras(
    SeerrRepository repo,
    TasteProfile profile,
  ) => loadTasteExtras(repo, profile);

  /// Opens the questionnaire the first time Seerr suggestions show, then
  /// reminds about it now and then, never more than once per session.
  void _maybePromptTaste(TasteProfile profile) {
    if (_tastePromptChecked || onTastePrompt == null) return;
    _tastePromptChecked = true;
    final prefs = GetIt.instance<SeerrPreferences>();
    final now = DateTime.now();
    final promptedMs = prefs.tastePromptedAt;
    final prompted = promptedMs == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(promptedMs);

    final bool firstTime;
    if (prompted == null) {
      firstTime = !profile.answered;
      if (profile.answered) return;
    } else {
      if (now.difference(prompted) < tasteReminderInterval) return;
      final updated = profile.updatedAt;
      if (updated != null && now.difference(updated) < tasteReminderInterval) {
        return;
      }
      firstTime = false;
    }
    unawaited(prefs.setTastePromptedAt(now.millisecondsSinceEpoch));
    onTastePrompt?.call(firstTime: firstTime);
  }

  /// Rebuilds the suggestion rows after the taste answers changed.
  Future<void> refreshAfterTasteChange() async {
    ForYouService.instance.clearCache();
    await load(preserveExisting: true);
  }

  /// Hides a suggestion for good and makes titles of its genres rarer.
  Future<void> markNotInterested(AggregatedItem item) async {
    final mediaType = item.rawData['SeerrMediaType'] as String? ??
        (item.type == 'Series' ? 'tv' : 'movie');
    final tmdbId = int.tryParse(item.id);
    if (tmdbId == null) return;
    final ids = [
      for (final id in (item.rawData[tasteGenreIdsKey] as List?) ?? const [])
        if (id is int) id,
    ];
    final prefs = GetIt.instance<SeerrPreferences>();
    final feedback = TasteFeedback.decode(prefs.tasteFeedbackJson)
        .notInterested(
          forYouKey(mediaType, tmdbId),
          TasteGenre.of(ids, mediaType),
        );
    await prefs.setTasteFeedbackJson(feedback.encode());

    for (final row in _rows.toList()) {
      if (row.id != forYouRowId &&
          row.id != sagaRowId &&
          row.id != gemsRowId &&
          row.id != upcomingRowId &&
          !row.id.startsWith(becauseRowIdPrefix)) {
        continue;
      }
      if (!row.items.any((i) => i.id == item.id)) continue;
      final items = row.items.where((i) => i.id != item.id).toList();
      _replaceRowById(row.copyWith(items: items, totalCount: items.length));
    }
  }

  /// Takes a requested title out of the For You row right away.
  void removeFromForYouRow(AggregatedItem item) {
    final mediaType = item.rawData['SeerrMediaType'] as String? ?? 'movie';
    final tmdbId = int.tryParse(item.id);
    if (tmdbId != null) {
      ForYouService.instance.markRequested(mediaType, tmdbId);
    }
    final index = _rows.indexWhere((r) => r.id == forYouRowId);
    if (index >= 0) {
      final row = _rows[index];
      final items = row.items.where((i) => i.id != item.id).toList();
      _replaceRowById(row.copyWith(items: items, totalCount: items.length));
    }
    // A Because row keeps the card, now marked as requested, since its row
    // is about one title rather than a list of things to ask for.
    for (final row in _rows.toList()) {
      if (!row.id.startsWith(becauseRowIdPrefix) &&
          row.id != sagaRowId &&
          row.id != gemsRowId &&
          row.id != upcomingRowId) {
        continue;
      }
      if (!row.items.any((i) => i.id == item.id)) continue;
      final items = [
        for (final i in row.items)
          if (i.id == item.id)
            AggregatedItem(
              id: i.id,
              serverId: i.serverId,
              rawData: {
                ...i.rawData,
                forYouFlag: false,
                'SeerrStatus': SeerrMediaStatus.pending,
              },
            )
          else
            i,
      ];
      _replaceRowById(row.copyWith(items: items));
    }
  }

  /// Appends the next Seerr page to [rowIndex]. Called from [loadMoreForRow],
  /// which owns the in-flight guard and the `hasMore` check.
  Future<void> _loadMoreSeerrRow(int rowIndex, SeerrRowType type) async {
    final row = _rows[rowIndex];
    final repo = await GetIt.instance.getAsync<SeerrRepository>();
    final seerrPrefs = GetIt.instance<SeerrPreferences>();
    await repo.ensureInitialized();
    if (!repo.isAvailable) return;

    final limit = seerrPrefs.fetchLimit.limit;
    final nextPage = (_seerrRowPages[row.id] ?? 1) + 1;

    // Assume this is the last page until a response says otherwise, so a row
    // without a paged endpoint stops asking rather than retrying forever.
    var rawItems = const <SeerrDiscoverItem>[];
    var exhausted = true;

    if (type == SeerrRowType.recentRequests) {
      final user = await repo.getCurrentUser();
      final response = await repo.getRequests(
        requestedBy: user.canViewAllRequests ? null : user.id,
        limit: limit,
        offset: (nextPage - 1) * limit,
      );
      rawItems = await _enrichSeerrItems(
        repo,
        _seerrItemsFromRequests(response.results),
      );
      exhausted = nextPage >= (response.pageInfo?.pages ?? nextPage);
    } else {
      final page = await _loadSeerrPage(
        repo,
        type,
        page: nextPage,
        limit: limit,
      );
      if (page != null) {
        rawItems = type == SeerrRowType.yourWatchlist
            ? await _enrichSeerrItems(repo, page.results)
            : page.results;
        exhausted = nextPage >= page.totalPages;
      }
    }

    // Advance even when the page contributed nothing. Availability filtering can
    // empty a whole page, and holding the pointer back would refetch that same
    // page on every scroll instead of moving on.
    _seerrRowPages[row.id] = nextPage;
    _appendSeerrRowItems(row, rawItems, type, exhausted: exhausted);
  }

  /// Adds a fetched page to a Seerr row, skipping what it already shows.
  void _appendSeerrRowItems(
    HomeRow row,
    List<SeerrDiscoverItem> rawItems,
    SeerrRowType? type, {
    required bool exhausted,
  }) {
    final existingIds = row.items.map((item) => item.id).toSet();
    final items = [
      ...row.items,
      ..._seerrAggregatedItems(
        rawItems,
        type,
        GetIt.instance<SeerrPreferences>().blockNsfw,
      ).where((item) => !existingIds.contains(item.id)),
    ];

    _replaceRowById(
      row.copyWith(
        items: items,
        totalCount: exhausted ? items.length : items.length + 1,
      ),
    );
  }

  /// Row ids are the prefix followed by the type's serialized name, so deriving
  /// the type keeps this in step as row types come and go.
  SeerrRowType? _seerrRowTypeForId(String rowId) {
    if (!rowId.startsWith(_seerrRowIdPrefix)) return null;
    final name = rowId.substring(_seerrRowIdPrefix.length);
    for (final type in SeerrRowType.values) {
      if (type.serializedName == name) return type;
    }
    return null;
  }

  Future<List<SeerrDiscoverItem>> _enrichSeerrItems(
    SeerrRepository repo,
    List<SeerrDiscoverItem> items,
  ) async =>
      (await mapBounded(
        items,
        _seerrEnrichConcurrency,
        (item) => _enrichSeerrItem(repo, item),
      )).whereType<SeerrDiscoverItem>().toList();

  List<SeerrDiscoverItem> _seerrItemsFromRequests(List<SeerrRequest> requests) {
    return requests.where((r) => r.media != null).map((r) {
      final media = r.media!;
      return SeerrDiscoverItem(
        id: media.tmdbId ?? media.id,
        title: media.title ?? media.name,
        name: media.name ?? media.title,
        overview: media.overview,
        releaseDate: media.releaseDate,
        firstAirDate: media.firstAirDate,
        mediaType: r.type,
        posterPath: media.posterPath,
        backdropPath: media.backdropPath,
        mediaInfo: SeerrMediaInfo(
          id: media.id,
          tmdbId: media.tmdbId,
          status: media.status,
        ),
      );
    }).toList();
  }

  /// A null [type] is a discover slider row, which hides what is available
  /// like the other discovery rows.
  List<AggregatedItem> _seerrAggregatedItems(
    List<SeerrDiscoverItem> rawItems,
    SeerrRowType? type,
    bool blockNsfw,
  ) {
    // The request, watchlist and recently added rows are meant to show media the
    // user already has, so only the discovery rows hide what is available.
    final hidesAvailable =
        type != SeerrRowType.recentlyAdded &&
        type != SeerrRowType.recentRequests &&
        type != SeerrRowType.yourWatchlist;

    return rawItems
        .where((item) {
          if (hidesAvailable && (item.isAvailable || item.isBlacklisted)) {
            return false;
          }
          if (blockNsfw) {
            if (item.adult) return false;
            final text = '${item.displayTitle} ${item.overview ?? ''}';
            if (SeerrDiscoverViewModel.nsfwPatterns.any(
              (p) => p.hasMatch(text),
            )) {
              return false;
            }
          }
          return true;
        })
        .map(
          (item) => AggregatedItem(
            id: item.id.toString(),
            serverId: 'seerr',
            rawData: {
              'Name': item.displayTitle,
              'Type': item.mediaType == 'tv' ? 'Series' : 'Movie',
              'Overview': item.overview ?? '',
              'PosterPath': item.posterPath ?? '',
              'BackdropPath': item.backdropPath ?? '',
              'ProductionYear': _extractYear(
                item.releaseDate ?? item.firstAirDate,
              ),
              'SeerrMediaType': item.mediaType,
              'SeerrStatus': item.mediaInfo?.status,
              // Something still to ask for opens the request sheet. Only
              // with a known media type, which the request is made for.
              if (_isRequestable(item.mediaInfo?.status) &&
                  (item.mediaType == 'movie' || item.mediaType == 'tv'))
                forYouFlag: true,
            },
          ),
        )
        .toList();
  }

  /// Whether Seerr would take a request for a title in [status]: unknown to
  /// it, or removed since.
  static bool _isRequestable(int? status) =>
      status == null ||
      status == SeerrMediaStatus.unknown ||
      status == SeerrMediaStatus.deleted;

  HomeRow _seerrRow(
    String rowId,
    String title,
    List<AggregatedItem> items, {
    int totalCount = 0,
  }) {
    return HomeRow(
      id: rowId,
      title: title,
      rowType: HomeRowType.pluginDynamic,
      items: items,
      totalCount: totalCount,
    );
  }

  /// Jump tiles with no fetch behind them, so the row renders complete on the
  /// first frame while the artwork catches up.
  HomeRow _seerrShortcutsRow(
    AppLocalizations l10n, {
    Map<SeerrShortcut, String> backdrops = const {},
  }) => _seerrRow(
    'seerr_shortcuts',
    l10n.seerrShortcutsRow,
    [
      for (final shortcut in SeerrShortcut.values)
        AggregatedItem(
          id: 'seerr_shortcut_${shortcut.name}',
          serverId: 'seerr',
          rawData: {
            'Name': shortcut.label(l10n),
            'Type': 'Folder',
            'Overview': '',
            'SeerrShortcut': shortcut.name,
            'BackdropPath': backdrops[shortcut] ?? '',
          },
        ),
    ],
  );

  /// One trending read dresses every tile. Artwork is the only thing it adds,
  /// so a failure still leaves a usable row.
  Future<HomeRow> _loadSeerrShortcutsRow(AppLocalizations l10n) async {
    try {
      final repo = await GetIt.instance.getAsync<SeerrRepository>();
      await repo.ensureInitialized();
      if (!repo.isAvailable) return _seerrShortcutsRow(l10n);

      final page = await repo.getTrending(
        limit: GetIt.instance<SeerrPreferences>().fetchLimit.limit,
      );
      final items = page.results.toList()..shuffle();
      List<String> pathsFor(String mediaType) => [
        for (final item in items)
          if (item.mediaType == mediaType &&
              (item.backdropPath?.isNotEmpty ?? false))
            item.backdropPath!,
      ];

      return _seerrShortcutsRow(
        l10n,
        backdrops: pickShortcutBackdrops(
          shortcuts: SeerrShortcut.values,
          movieBackdrops: pathsFor('movie'),
          tvBackdrops: pathsFor('tv'),
        ),
      );
    } catch (_) {
      return _seerrShortcutsRow(l10n);
    }
  }

  AggregatedItem _seerrFilterItem({
    required String id,
    required String name,
    required String imagePath,
    required String type,
    required String mediaType,
    required String filterType,
  }) {
    return AggregatedItem(
      id: id,
      serverId: 'seerr',
      rawData: {
        'Name': name,
        'Type': type,
        'Overview': '',
        'PosterPath': imagePath,
        'BackdropPath': imagePath,
        'MediaType': mediaType,
        'FilterType': filterType,
        'FilterName': name,
      },
    );
  }

  Future<SeerrDiscoverPage?> _loadSeerrPage(
    SeerrRepository repo,
    SeerrRowType type, {
    required int page,
    required int limit,
  }) async {
    final offset = (page - 1) * limit;
    switch (type) {
      case SeerrRowType.yourWatchlist:
        return repo.getWatchlist(page: page);
      case SeerrRowType.trending:
        return repo.getTrending(limit: limit, offset: offset);
      case SeerrRowType.popularMovies:
        return repo.getTrendingMovies(limit: limit, offset: offset);
      case SeerrRowType.popularSeries:
        return repo.getTrendingTv(limit: limit, offset: offset);
      case SeerrRowType.upcomingMovies:
        return repo.getUpcomingMovies(page: page);
      case SeerrRowType.upcomingSeries:
        return repo.getUpcomingTv(page: page);
      default:
        return null;
    }
  }

  Future<SeerrDiscoverItem> _enrichSeerrItem(
    SeerrRepository repo,
    SeerrDiscoverItem item,
  ) async {
    if (item.backdropPath != null &&
        item.voteAverage != null &&
        (item.releaseDate != null || item.firstAirDate != null)) {
      return item;
    }
    final tmdbId = item.mediaInfo?.tmdbId ?? item.id;
    if (tmdbId <= 0) return item;
    try {
      if (item.mediaType == 'tv') {
        final details = await repo.getTvDetails(tmdbId);
        return SeerrDiscoverItem(
          id: item.id,
          mediaType: item.mediaType,
          title: item.title ?? details.title,
          name: item.name ?? details.name,
          originalTitle: item.originalTitle,
          originalName: item.originalName,
          posterPath: details.posterPath ?? item.posterPath,
          backdropPath: details.backdropPath ?? item.backdropPath,
          overview: details.overview ?? item.overview,
          releaseDate: item.releaseDate ?? details.firstAirDate,
          firstAirDate: item.firstAirDate ?? details.firstAirDate,
          originalLanguage: item.originalLanguage,
          genreIds: item.genreIds,
          voteAverage: details.voteAverage ?? item.voteAverage,
          voteCount: item.voteCount,
          popularity: item.popularity,
          adult: item.adult,
          mediaInfo: item.mediaInfo,
          character: item.character,
          job: item.job,
          department: item.department,
        );
      }
      final details = await repo.getMovieDetails(tmdbId);
      return SeerrDiscoverItem(
        id: item.id,
        mediaType: item.mediaType,
        title: item.title ?? details.title,
        name: item.name,
        originalTitle: item.originalTitle,
        originalName: item.originalName,
        posterPath: details.posterPath ?? item.posterPath,
        backdropPath: details.backdropPath ?? item.backdropPath,
        overview: details.overview ?? item.overview,
        releaseDate: item.releaseDate ?? details.releaseDate,
        firstAirDate: item.firstAirDate ?? details.releaseDate,
        originalLanguage: item.originalLanguage,
        genreIds: item.genreIds,
        voteAverage: details.voteAverage ?? item.voteAverage,
        voteCount: item.voteCount,
        popularity: item.popularity,
        adult: item.adult,
        mediaInfo: item.mediaInfo,
        character: item.character,
        job: item.job,
        department: item.department,
      );
    } catch (_) {
      return item;
    }
  }


  Future<List<HomeRow>> _loadImdbRow(
    HomeSectionType sectionType,
    String title,
    String rowId,
  ) async {
    try {
      final customService = GetIt.instance<CustomExternalListsService>();
      final config = HomeSectionConfig.pluginDynamic(
        serverId: 'seerr', // placeholder
        pluginSection: rowId,
        pluginDisplayText: title,
        pluginSource: HomeSectionPluginSource.custom,
        pluginAdditionalData: jsonEncode({
          'source': 'imdb',
          'type': rowId,
        }),
      );

      var items = await customService.loadCustomRowFromCache(
        config,
        maxAge: CustomExternalListsService.cacheMaxAge,
      );
      if (items.isEmpty) {
        items = await customService.fetchCustomRow(config);
      }

      if (items.isEmpty) {
        return const [];
      }

      final aggregatedItems = items.map((item) {
        final itemId = item.imdbId.isNotEmpty ? item.imdbId : item.tmdbId;
        return AggregatedItem(
          id: itemId,
          serverId: 'seerr',
          rawData: {
            'Name': item.title,
            'Type': item.type,
            'Overview': '',
            'PosterPath': item.posterUrl ?? '',
            'BackdropPath': item.backdropUrl ?? '',
            'ProductionYear': item.year,
            'SeerrMediaType': item.type == 'Series' ? 'tv' : 'movie',
            'OfficialRating': item.officialRating,
            'ProviderIds': {
              if (item.imdbId.isNotEmpty) 'Imdb': item.imdbId,
              if (item.tmdbId.isNotEmpty) 'Tmdb': item.tmdbId,
            },
          },
        );
      }).toList();

      return [
        HomeRow(
          id: rowId,
          title: title,
          rowType: HomeRowType.pluginDynamic,
          items: withoutUnratedOrBlockedItems(aggregatedItems),
        )
      ];
    } catch (e) {
      debugPrint('[ImdbRow] Failed to load IMDb row $sectionType: $e');
      return const [];
    }
  }

  Future<List<HomeRow>> _loadTmdbChartRow(
    HomeSectionType sectionType,
    String title,
    String rowId,
  ) async {
    try {
      final customService = GetIt.instance<CustomExternalListsService>();
      final config = HomeSectionConfig.pluginDynamic(
        serverId: 'seerr', // placeholder
        pluginSection: rowId,
        pluginDisplayText: title,
        pluginSource: HomeSectionPluginSource.custom,
        pluginAdditionalData: jsonEncode({
          'source': 'tmdb_chart',
          'type': _tmdbChartTypeForSection(sectionType),
        }),
      );

      var items = await customService.loadCustomRowFromCache(
        config,
        maxAge: CustomExternalListsService.cacheMaxAge,
      );
      if (items.isEmpty) {
        items = await customService.fetchCustomRow(config);
      }

      if (items.isEmpty) {
        return const [];
      }

      final aggregatedItems = items.map((item) {
        final itemId = item.imdbId.isNotEmpty ? item.imdbId : item.tmdbId;
        return AggregatedItem(
          id: itemId,
          serverId: 'seerr',
          rawData: {
            'Name': item.title,
            'Type': item.type,
            'Overview': '',
            'PosterPath': item.posterUrl ?? '',
            'BackdropPath': item.backdropUrl ?? '',
            'ProductionYear': item.year,
            'SeerrMediaType': item.type == 'Series' ? 'tv' : 'movie',
            'OfficialRating': item.officialRating,
            'ProviderIds': {
              if (item.imdbId.isNotEmpty) 'Imdb': item.imdbId,
              if (item.tmdbId.isNotEmpty) 'Tmdb': item.tmdbId,
            },
          },
        );
      }).toList();

      return [
        HomeRow(
          id: rowId,
          title: title,
          rowType: HomeRowType.pluginDynamic,
          items: withoutUnratedOrBlockedItems(aggregatedItems),
        )
      ];
    } catch (e) {
      debugPrint('[TmdbChartRow] Failed to load TMDB chart row $sectionType: $e');
      return const [];
    }
  }

  Future<List<HomeRow>> _loadSeasonalRow(
    AppLocalizations l10n, {
    bool forceRefresh = false,
  }) async {
    try {
      if (forceRefresh) _seasonalMemo = null;
      final sync = GetIt.instance<PluginSyncService>();
      var body = _seasonalMemo;
      if (body == null) {
        final country = seasonalCountryParam(
          _prefs.get(UserPreferences.seasonalRowCountry),
          deviceCountry: deviceCountryCode(),
        );
        body = await sync.fetchSeasonalRow(_client, country: country);
        if (body == null) return const [];
        _seasonalMemo = body;
      }

      final mapped = mapSeasonalResponse(
        body,
        serverId: _serverId,
        hiddenHolidays: UserPreferences.parseSeasonalRowHiddenHolidays(
          _prefs.get(UserPreferences.seasonalRowHiddenHolidays),
        ),
      );
      if (mapped == null) return const [];

      // Suggestions are Seerr cards, so a device with Seerr switched off keeps
      // them out even though the server was happy to send them.
      final items = [
        ...withoutBlockedItems(mapped.owned),
        if (sync.seerrAvailable) ...withoutUnratedOrBlockedItems(mapped.suggestions),
      ];
      if (items.isEmpty) return const [];

      return [
        HomeRow(
          id: 'seasonal',
          title: seasonalHolidayTitle(mapped.holiday, l10n),
          rowType: HomeRowType.pluginDynamic,
          items: items,
        ),
      ];
    } catch (e) {
      debugPrint('[SeasonalRow] Failed to load the seasonal row: $e');
      return const [];
    }
  }

  /// The parts of a seasonal answer Home can show, or null when the viewer hid
  /// the holiday, there is no holiday, or nothing came back for it.
  @visibleForTesting
  static SeasonalRowData? mapSeasonalResponse(
    Map<String, dynamic> body, {
    required String serverId,
    required Set<String> hiddenHolidays,
  }) {
    final holiday = body['holiday'] as String?;
    if (holiday == null || holiday.isEmpty || hiddenHolidays.contains(holiday)) {
      return null;
    }

    final owned = <AggregatedItem>[];
    for (final raw in (body['items'] as List? ?? const [])) {
      if (raw is! Map) continue;
      final data = Map<String, dynamic>.from(raw);
      final id = data['Id']?.toString();
      if (id == null || id.isEmpty) continue;
      owned.add(AggregatedItem(id: id, serverId: serverId, rawData: data));
    }

    final suggestions = <AggregatedItem>[];
    for (final raw in (body['suggestions'] as List? ?? const [])) {
      if (raw is! Map) continue;
      final providerIds = raw['providerIds'];
      final tmdbId = (providerIds is Map ? providerIds['Tmdb'] : null)?.toString() ?? raw['id']?.toString() ?? '';
      final imdbId = (providerIds is Map ? providerIds['Imdb'] : null)?.toString() ?? '';
      if (tmdbId.isEmpty && imdbId.isEmpty) continue;
      final poster = raw['posterUrl'] as String?;
      suggestions.add(AggregatedItem(
        id: tmdbId.isNotEmpty ? tmdbId : imdbId,
        serverId: 'seerr',
        rawData: {
          'Name': raw['name'] ?? '',
          'Type': 'Movie',
          'Overview': raw['overview'] ?? '',
          'PosterPath': poster ?? '',
          'BackdropPath': raw['backdropUrl'] ?? '',
          'ProductionYear': raw['productionYear'],
          'CommunityRating': raw['rating'],
          'Genres': raw['genres'],
          'RunTimeTicks': raw['runTimeTicks'],
          'SeerrMediaType': 'movie',
          'OfficialRating': raw['officialRating'],
          'ProviderIds': {
            if (imdbId.isNotEmpty) 'Imdb': imdbId,
            if (tmdbId.isNotEmpty) 'Tmdb': tmdbId,
          },
        },
      ));
    }

    if (owned.isEmpty && suggestions.isEmpty) return null;
    return SeasonalRowData(holiday: holiday, owned: owned, suggestions: suggestions);
  }

  String _tmdbChartTypeForSection(HomeSectionType sectionType) {
    return switch (sectionType) {
      HomeSectionType.tmdbPopularMovies => 'movie/popular',
      HomeSectionType.tmdbTopRatedMovies => 'movie/top_rated',
      HomeSectionType.tmdbNowPlayingMovies => 'movie/now_playing',
      HomeSectionType.tmdbUpcomingMovies => 'movie/upcoming',
      HomeSectionType.tmdbPopularTv => 'tv/popular',
      HomeSectionType.tmdbTopRatedTv => 'tv/top_rated',
      HomeSectionType.tmdbAiringTodayTv => 'tv/airing_today',
      HomeSectionType.tmdbOnTheAirTv => 'tv/on_the_air',
      HomeSectionType.tmdbTrendingMovieDaily => 'trending/movie/day',
      HomeSectionType.tmdbTrendingMovieWeekly => 'trending/movie/week',
      HomeSectionType.tmdbTrendingTvDaily => 'trending/tv/day',
      HomeSectionType.tmdbTrendingTvWeekly => 'trending/tv/week',
      HomeSectionType.tmdbTrendingAllWeekly => 'trending/all/week',
      _ => 'movie/popular',
    };
  }

  int? _extractYear(String? dateString) {
    if (dateString == null || dateString.isEmpty) return null;
    try {
      final parts = dateString.split('-');
      if (parts.isNotEmpty) {
        return int.tryParse(parts[0]);
      }
    } catch (_) {}
    return null;
  }

  List<AggregatedItem> _filterAndFormatRadarrItems(List<AggregatedItem> rawItems) {
    final now = DateTime.now();
    final showCinema = _prefs.get(UserPreferences.radarrCalendarShowCinema);
    final showDigital = _prefs.get(UserPreferences.radarrCalendarShowDigital);
    final showPhysical = _prefs.get(UserPreferences.radarrCalendarShowPhysical);
    final showDate = _prefs.get(UserPreferences.radarrCalendarShowDate);

    final List<AggregatedItem> filtered = [];

    for (final item in rawItems) {
      final inCinemasStr = item.rawData['InCinemas'] as String?;
      final digitalReleaseStr = item.rawData['DigitalRelease'] as String?;
      final physicalReleaseStr = item.rawData['PhysicalRelease'] as String?;

      final inCinemas = inCinemasStr != null ? DateTime.tryParse(inCinemasStr) : null;
      final digitalRelease = digitalReleaseStr != null ? DateTime.tryParse(digitalReleaseStr) : null;
      final physicalRelease = physicalReleaseStr != null ? DateTime.tryParse(physicalReleaseStr) : null;

      final enabledReleases = <DateTime, String>{};
      if (showCinema && inCinemas != null && inCinemas.isAfter(now.subtract(const Duration(days: 1)))) {
        enabledReleases[inCinemas] = 'Cinema: ';
      }
      if (showDigital && digitalRelease != null && digitalRelease.isAfter(now.subtract(const Duration(days: 1)))) {
        enabledReleases[digitalRelease] = 'Digital: ';
      }
      if (showPhysical && physicalRelease != null && physicalRelease.isAfter(now.subtract(const Duration(days: 1)))) {
        enabledReleases[physicalRelease] = 'Physical: ';
      }

      if (enabledReleases.isEmpty) continue;

      final sortedDates = enabledReleases.keys.toList()..sort();
      final targetReleaseDate = sortedDates.first;
      final releaseType = enabledReleases[targetReleaseDate]!;

      String? subtitleText;
      if (showDate) {
        final dateStr = _formatDateHuman(targetReleaseDate);
        subtitleText = '$releaseType$dateStr';
      }

      final newRawData = Map<String, dynamic>.from(item.rawData);
      newRawData['Subtitle'] = subtitleText;
      newRawData['CalendarDate'] = targetReleaseDate.toIso8601String();

      filtered.add(AggregatedItem(
        id: item.id,
        serverId: item.serverId,
        rawData: newRawData,
      ));
    }

    filtered.sort((a, b) {
      final dateA = a.rawData['CalendarDate'] as String? ?? '';
      final dateB = b.rawData['CalendarDate'] as String? ?? '';
      return dateA.compareTo(dateB);
    });

    return filtered;
  }

  List<AggregatedItem> _formatSonarrItems(List<AggregatedItem> rawItems) {
    final showDate = _prefs.get(UserPreferences.sonarrCalendarShowDate);
    final showEpisodeInfo = _prefs.get(UserPreferences.sonarrCalendarShowEpisodeInfo);

    return rawItems.map((item) {
      final airDateUtcStr = item.rawData['CalendarDate'] as String?;
      final airDateUtc = airDateUtcStr != null ? DateTime.tryParse(airDateUtcStr) : null;
      if (airDateUtc == null) return item;

      final sNum = item.rawData['SeasonNumber'] as String? ?? '0';
      final eNum = item.rawData['EpisodeNumber'] as String? ?? '0';

      String? subtitleText;
      if (showDate && showEpisodeInfo) {
        final dateStr = _formatDateHuman(airDateUtc);
        subtitleText = 'Next Episode: $dateStr (S$sNum:E$eNum)';
      } else if (showDate) {
        final dateStr = _formatDateHuman(airDateUtc);
        subtitleText = 'Next Episode: $dateStr';
      } else if (showEpisodeInfo) {
        subtitleText = 'Next Episode: (S$sNum:E$eNum)';
      }

      final newRawData = Map<String, dynamic>.from(item.rawData);
      newRawData['Subtitle'] = subtitleText;

      return AggregatedItem(
        id: item.id,
        serverId: item.serverId,
        rawData: newRawData,
      );
    }).toList();
  }

  Future<List<HomeRow>> _loadRadarrCalendarRow({bool forceRefresh = false}) async {
    final merge = _prefs.get(UserPreferences.mergeRadarrSonarrCalendars);
    if (merge) {
      return _loadMergedCalendarRow(forceRefresh: forceRefresh);
    }
    try {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final lastFetch = _prefs.get(UserPreferences.lastRadarrCalendarFetchTime);
      final cacheAge = nowMs - lastFetch;
      final shouldFetch = forceRefresh || cacheAge > const Duration(days: 1).inMilliseconds;

      List<AggregatedItem> items;
      if (shouldFetch) {
        final fetchedItems = await _fetchRadarrCalendarFromApi();
        if (fetchedItems != null) {
          await _saveRadarrCalendarToCache(fetchedItems);
          await _prefs.set(UserPreferences.lastRadarrCalendarFetchTime, nowMs);
          items = _filterAndFormatRadarrItems(fetchedItems);
        } else {
          final cached = await _loadRadarrCalendarFromCache();
          items = _filterAndFormatRadarrItems(cached);
        }
      } else {
        final cached = await _loadRadarrCalendarFromCache();
        items = _filterAndFormatRadarrItems(cached);
        if (items.isEmpty) {
          final fetchedItems = await _fetchRadarrCalendarFromApi();
          if (fetchedItems != null) {
            await _saveRadarrCalendarToCache(fetchedItems);
            await _prefs.set(UserPreferences.lastRadarrCalendarFetchTime, nowMs);
            items = _filterAndFormatRadarrItems(fetchedItems);
          }
        }
      }

      return [
        HomeRow(
          id: 'radarr_calendar',
          title: 'Upcoming Movies (Radarr)',
          rowType: HomeRowType.pluginDynamic,
          items: items,
        )
      ];
    } catch (e) {
      debugPrint('[RadarrCalendar] Failed to load: $e');
      return const [];
    }
  }

  Future<List<HomeRow>> _loadSonarrCalendarRow({bool forceRefresh = false}) async {
    final merge = _prefs.get(UserPreferences.mergeRadarrSonarrCalendars);
    if (merge) {
      final hasRadarrConfig = _prefs.homeSectionsConfig.any((c) => c.enabled && c.type == HomeSectionType.radarrCalendar);
      if (hasRadarrConfig) {
        return const [];
      } else {
        return _loadMergedCalendarRow(forceRefresh: forceRefresh);
      }
    }
    try {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final lastFetch = _prefs.get(UserPreferences.lastSonarrCalendarFetchTime);
      final cacheAge = nowMs - lastFetch;
      final shouldFetch = forceRefresh || cacheAge > const Duration(days: 1).inMilliseconds;

      List<AggregatedItem> items;
      if (shouldFetch) {
        final fetchedItems = await _fetchSonarrCalendarFromApi();
        if (fetchedItems != null) {
          await _saveSonarrCalendarToCache(fetchedItems);
          await _prefs.set(UserPreferences.lastSonarrCalendarFetchTime, nowMs);
          items = _formatSonarrItems(fetchedItems);
        } else {
          final cached = await _loadSonarrCalendarFromCache();
          items = _formatSonarrItems(cached);
        }
      } else {
        final cached = await _loadSonarrCalendarFromCache();
        items = _formatSonarrItems(cached);
        if (items.isEmpty) {
          final fetchedItems = await _fetchSonarrCalendarFromApi();
          if (fetchedItems != null) {
            await _saveSonarrCalendarToCache(fetchedItems);
            await _prefs.set(UserPreferences.lastSonarrCalendarFetchTime, nowMs);
            items = _formatSonarrItems(fetchedItems);
          }
        }
      }

      return [
        HomeRow(
          id: 'sonarr_calendar',
          title: 'Upcoming TV Shows (Sonarr)',
          rowType: HomeRowType.pluginDynamic,
          items: items,
        )
      ];
    } catch (e) {
      debugPrint('[SonarrCalendar] Failed to load: $e');
      return const [];
    }
  }

  /// Entries written before CacheVerV2 have a different shape, so the marker on
  /// its own decides staleness. Artwork fields are deliberately not checked,
  /// because an entry whose poster is genuinely missing is still valid and
  /// refetching it only writes the same empty value back.
  static bool _isStaleCalendarCache(List<AggregatedItem> items) =>
      items.any((x) => !x.rawData.containsKey('CacheVerV2'));

  Future<List<AggregatedItem>> _loadRadarrCalendarFromCache() async {
    try {
      final dir = await getApplicationSupportDirectory();
      final file = File('${dir.path}/radarr_calendar_cache.json');
      if (await file.exists()) {
        final content = await file.readAsString();
        final list = jsonDecode(content) as List;
        final items = list.map((x) => _aggregatedItemFromJson(x as Map<String, dynamic>)).toList();
        if (_isStaleCalendarCache(items)) {
          debugPrint('[RadarrCalendarCache] Old cache detected, invalidating to force fresh fetch');
          try {
            await file.delete();
          } catch (_) {}
          return const [];
        }
        return items;
      }
    } catch (e) {
      debugPrint('[RadarrCalendarCache] Failed to load: $e');
    }
    return const [];
  }

  Future<void> _saveRadarrCalendarToCache(List<AggregatedItem> items) async {
    try {
      final dir = await getApplicationSupportDirectory();
      final file = File('${dir.path}/radarr_calendar_cache.json');
      final content = jsonEncode(items.map((x) => _aggregatedItemToJson(x)).toList());
      await file.writeAsString(content, flush: true);
    } catch (e) {
      debugPrint('[RadarrCalendarCache] Failed to save: $e');
    }
  }

  Future<List<AggregatedItem>> _loadSonarrCalendarFromCache() async {
    try {
      final dir = await getApplicationSupportDirectory();
      final file = File('${dir.path}/sonarr_calendar_cache.json');
      if (await file.exists()) {
        final content = await file.readAsString();
        final list = jsonDecode(content) as List;
        final items = list.map((x) => _aggregatedItemFromJson(x as Map<String, dynamic>)).toList();
        if (_isStaleCalendarCache(items)) {
          debugPrint('[SonarrCalendarCache] Old cache detected, invalidating to force fresh fetch');
          try {
            await file.delete();
          } catch (_) {}
          return const [];
        }
        return items;
      }
    } catch (e) {
      debugPrint('[SonarrCalendarCache] Failed to load: $e');
    }
    return const [];
  }

  Future<void> _saveSonarrCalendarToCache(List<AggregatedItem> items) async {
    try {
      final dir = await getApplicationSupportDirectory();
      final file = File('${dir.path}/sonarr_calendar_cache.json');
      final content = jsonEncode(items.map((x) => _aggregatedItemToJson(x)).toList());
      await file.writeAsString(content, flush: true);
    } catch (e) {
      debugPrint('[SonarrCalendarCache] Failed to save: $e');
    }
  }

  Map<String, dynamic> _aggregatedItemToJson(AggregatedItem item) {
    return {
      'id': item.id,
      'serverId': item.serverId,
      'rawData': item.rawData,
    };
  }

  AggregatedItem _aggregatedItemFromJson(Map<String, dynamic> json) {
    return AggregatedItem(
      id: json['id'] as String,
      serverId: json['serverId'] as String,
      rawData: Map<String, dynamic>.from(json['rawData'] as Map),
    );
  }

  Future<List<AggregatedItem>?> _fetchRadarrCalendarFromApi() async {
    try {
      final repo = await GetIt.instance.getAsync<SeerrRepository>();
      final now = DateTime.now();
      final start = now.toIso8601String().substring(0, 10);
      final end = now.add(const Duration(days: 90)).toIso8601String().substring(0, 10);

      // The plugin fetches the Radarr calendar server side, so the API key stays on the server and
      // this still works when a remote client cant reach a LAN only Radarr.
      final results = await repo.getRadarrCalendar(start: start, end: end);

      final enrichCompleters = await mapBounded(
        results,
        5,
        (res) async {
          if (res is! Map) return null;
          final tmdbIdVal = res['tmdbId'];
          if (tmdbIdVal == null || tmdbIdVal == 0) return null;
          final tmdbId = tmdbIdVal.toString();

          final title = res['title'] as String? ?? 'Unknown';
          final overview = res['overview'] as String? ?? '';
          final year = res['year'] as int?;

          final inCinemasStr = res['inCinemas'] as String?;
          final digitalReleaseStr = res['digitalRelease'] as String?;
          final physicalReleaseStr = res['physicalRelease'] as String?;

          final inCinemas = inCinemasStr != null ? DateTime.tryParse(inCinemasStr) : null;
          final digitalRelease = digitalReleaseStr != null ? DateTime.tryParse(digitalReleaseStr) : null;
          final physicalRelease = physicalReleaseStr != null ? DateTime.tryParse(physicalReleaseStr) : null;

          final allReleases = <DateTime>[];
          if (inCinemas != null && inCinemas.isAfter(now.subtract(const Duration(days: 1)))) {
            allReleases.add(inCinemas);
          }
          if (digitalRelease != null && digitalRelease.isAfter(now.subtract(const Duration(days: 1)))) {
            allReleases.add(digitalRelease);
          }
          if (physicalRelease != null && physicalRelease.isAfter(now.subtract(const Duration(days: 1)))) {
            allReleases.add(physicalRelease);
          }

          if (allReleases.isEmpty) return null;

          final sortedDates = allReleases..sort();
          final defaultReleaseDate = sortedDates.first;

          String? posterPath;
          String? backdropPath;
          final images = res['images'] as List?;
          if (images != null) {
            for (final img in images) {
              if (img is! Map) continue;
              final type = img['coverType'] as String?;
              final remoteUrl = img['remoteUrl'] as String? ?? img['url'] as String?;
              // Only external image URLs are used. A local arr image would need the API key and
              // wouldnt be reachable from a remote client anyway.
              if (remoteUrl != null && remoteUrl.startsWith('http')) {
                if (type == 'poster') {
                  posterPath = remoteUrl;
                } else if (type == 'fanart') {
                  backdropPath = remoteUrl;
                }
              }
            }
          }

          if (posterPath == null || posterPath.isEmpty) {
            try {
              final details = await repo.getMovieDetails(int.parse(tmdbId));
              posterPath = _tmdbImageUrl(details.posterPath, 300) ?? '';
              backdropPath = _tmdbImageUrl(details.backdropPath, 1280) ?? '';
            } catch (_) {}
          }

          return _CalendarItemWithDate(
            item: AggregatedItem(
              id: tmdbId,
              serverId: 'seerr',
              rawData: {
                'Name': title,
                'Type': 'Movie',
                'Overview': overview,
                'PosterPath': posterPath,
                'BackdropPath': backdropPath,
                'ProductionYear': year,
                'SeerrMediaType': 'movie',
                'InCinemas': inCinemasStr,
                'DigitalRelease': digitalReleaseStr,
                'PhysicalRelease': physicalReleaseStr,
                'CalendarDate': defaultReleaseDate.toIso8601String(),
                'CacheVerV2': true,
              },
            ),
            date: defaultReleaseDate,
          );
        },
      );

      final calendarItems = enrichCompleters.whereType<_CalendarItemWithDate>().toList()
        ..sort((a, b) => a.date.compareTo(b.date));

      return calendarItems.map((c) => c.item).toList();
    } catch (e) {
      debugPrint('[RadarrCalendarApi] Failed to fetch: $e');
      return null;
    }
  }

  Future<List<AggregatedItem>?> _fetchSonarrCalendarFromApi() async {
    try {
      final repo = await GetIt.instance.getAsync<SeerrRepository>();
      final now = DateTime.now();
      final start = now.toIso8601String().substring(0, 10);
      final end = now.add(const Duration(days: 90)).toIso8601String().substring(0, 10);

      // The plugin fetches the Sonarr calendar server side, so the API key stays on the server and
      // this still works when a remote client cant reach a LAN only Sonarr.
      final results = await repo.getSonarrCalendar(start: start, end: end);

      final groupedEpisodes = <int, Map<String, dynamic>>{};
      for (final res in results) {
        if (res is! Map) continue;
        final seriesMap = res['series'];
        if (seriesMap is! Map) continue;

        final tvdbIdVal = seriesMap['tvdbId'];
        if (tvdbIdVal == null || tvdbIdVal == 0) continue;
        final tvdbId = tvdbIdVal as int;

        final airDateUtcStr = res['airDateUtc'] as String?;
        final airDateUtc = airDateUtcStr != null ? DateTime.tryParse(airDateUtcStr) : null;
        if (airDateUtc == null) continue;

        final existing = groupedEpisodes[tvdbId];
        if (existing == null) {
          groupedEpisodes[tvdbId] = {
            'series': seriesMap,
            'airDate': airDateUtc,
            'seasonNumber': res['seasonNumber'],
            'episodeNumber': res['episodeNumber'],
          };
        } else {
          final existingAirDate = existing['airDate'] as DateTime;
          if (airDateUtc.isBefore(existingAirDate)) {
            existing['airDate'] = airDateUtc;
            existing['seasonNumber'] = res['seasonNumber'];
            existing['episodeNumber'] = res['episodeNumber'];
          }
        }
      }

      final enrichCompleters = await mapBounded(
        groupedEpisodes.values.toList(),
        5,
        (episodeInfo) async {
          final seriesMap = episodeInfo['series'] as Map;
          final tvdbId = seriesMap['tvdbId'] as int;
          final seriesTitle = seriesMap['title'] as String? ?? 'Unknown';
          final overview = seriesMap['overview'] as String? ?? '';
          final airDateUtc = episodeInfo['airDate'] as DateTime;

          int? tmdbId;
          final tmdbIdVal = seriesMap['tmdbId'];
          if (tmdbIdVal != null && tmdbIdVal != 0) {
            tmdbId = tmdbIdVal as int;
          } else {
            try {
              final tvDetails = await repo.getTvDetailsByTvdb(tvdbId);
              tmdbId = tvDetails.id;
            } catch (_) {}
          }

          if (tmdbId == null || tmdbId == 0) return null;

          String? posterPath;
          String? backdropPath;
          final images = seriesMap['images'] as List?;
          if (images != null) {
            for (final img in images) {
              if (img is! Map) continue;
              final type = img['coverType'] as String?;
              final remoteUrl = img['remoteUrl'] as String? ?? img['url'] as String?;
              // Only external image URLs are used. A local arr image would need the API key and
              // wouldnt be reachable from a remote client anyway.
              if (remoteUrl != null && remoteUrl.startsWith('http')) {
                if (type == 'poster') {
                  posterPath = remoteUrl;
                } else if (type == 'fanart') {
                  backdropPath = remoteUrl;
                }
              }
            }
          }

          if (posterPath == null || posterPath.isEmpty) {
            try {
              final details = await repo.getTvDetails(tmdbId);
              posterPath = _tmdbImageUrl(details.posterPath, 300) ?? '';
              backdropPath = _tmdbImageUrl(details.backdropPath, 1280) ?? '';
            } catch (_) {}
          }

          final sNum = (episodeInfo['seasonNumber'] ?? 0).toString();
          final eNum = (episodeInfo['episodeNumber'] ?? 0).toString();

          return _CalendarItemWithDate(
            item: AggregatedItem(
              id: tmdbId.toString(),
              serverId: 'seerr',
              rawData: {
                'Name': seriesTitle,
                'Type': 'Series',
                'Overview': overview,
                'PosterPath': posterPath,
                'BackdropPath': backdropPath,
                'SeerrMediaType': 'tv',
                'SeasonNumber': sNum,
                'EpisodeNumber': eNum,
                'CalendarDate': airDateUtc.toIso8601String(),
                'CacheVerV2': true,
              },
            ),
            date: airDateUtc,
          );
        },
      );

      final calendarItems = enrichCompleters.whereType<_CalendarItemWithDate>().toList()
        ..sort((a, b) => a.date.compareTo(b.date));

      return calendarItems.map((c) => c.item).toList();
    } catch (e) {
      debugPrint('[SonarrCalendarApi] Failed to fetch: $e');
      return null;
    }
  }

  String? _tmdbImageUrl(String? path, int width) {
    if (path == null || path.isEmpty) return null;
    if (path.startsWith('http')) return path;
    return 'https://image.tmdb.org/t/p/w$width$path';
  }

  String _formatDateHuman(DateTime date) {
    final months = [
      'Jan.',
      'Feb.',
      'Mar.',
      'Apr.',
      'May',
      'Jun.',
      'Jul.',
      'Aug.',
      'Sep.',
      'Oct.',
      'Nov.',
      'Dec.'
    ];
    final month = months[date.month - 1];
    final day = date.day;
    final suffix = switch (day) {
      1 || 21 || 31 => 'st',
      2 || 22 => 'nd',
      3 || 23 => 'rd',
      _ => 'th',
    };
    return '$month $day$suffix';
  }

  Future<List<HomeRow>> _loadMergedCalendarRow({bool forceRefresh = false}) async {
    try {
      final nowMs = DateTime.now().millisecondsSinceEpoch;

      // 1. Load Radarr items
      final lastRadarrFetch = _prefs.get(UserPreferences.lastRadarrCalendarFetchTime);
      final radarrCacheAge = nowMs - lastRadarrFetch;
      final shouldFetchRadarr = forceRefresh || radarrCacheAge > const Duration(days: 1).inMilliseconds;

      List<AggregatedItem> radarrItems;
      if (shouldFetchRadarr) {
        final fetched = await _fetchRadarrCalendarFromApi();
        if (fetched != null) {
          radarrItems = fetched;
          await _saveRadarrCalendarToCache(radarrItems);
          await _prefs.set(UserPreferences.lastRadarrCalendarFetchTime, nowMs);
        } else {
          radarrItems = await _loadRadarrCalendarFromCache();
        }
      } else {
        radarrItems = await _loadRadarrCalendarFromCache();
        if (radarrItems.isEmpty) {
          final fetched = await _fetchRadarrCalendarFromApi();
          if (fetched != null) {
            radarrItems = fetched;
            await _saveRadarrCalendarToCache(radarrItems);
            await _prefs.set(UserPreferences.lastRadarrCalendarFetchTime, nowMs);
          }
        }
      }

      // 2. Load Sonarr items
      final lastSonarrFetch = _prefs.get(UserPreferences.lastSonarrCalendarFetchTime);
      final sonarrCacheAge = nowMs - lastSonarrFetch;
      final shouldFetchSonarr = forceRefresh || sonarrCacheAge > const Duration(days: 1).inMilliseconds;

      List<AggregatedItem> sonarrItems;
      if (shouldFetchSonarr) {
        final fetched = await _fetchSonarrCalendarFromApi();
        if (fetched != null) {
          sonarrItems = fetched;
          await _saveSonarrCalendarToCache(sonarrItems);
          await _prefs.set(UserPreferences.lastSonarrCalendarFetchTime, nowMs);
        } else {
          sonarrItems = await _loadSonarrCalendarFromCache();
        }
      } else {
        sonarrItems = await _loadSonarrCalendarFromCache();
        if (sonarrItems.isEmpty) {
          final fetched = await _fetchSonarrCalendarFromApi();
          if (fetched != null) {
            sonarrItems = fetched;
            await _saveSonarrCalendarToCache(sonarrItems);
            await _prefs.set(UserPreferences.lastSonarrCalendarFetchTime, nowMs);
          }
        }
      }

      // 3. Merge and sort
      final filteredRadarr = _filterAndFormatRadarrItems(radarrItems);
      final filteredSonarr = _formatSonarrItems(sonarrItems);
      final mergedItems = [...filteredRadarr, ...filteredSonarr];
      mergedItems.sort((a, b) {
        final dateA = a.rawData['CalendarDate'] as String? ?? '';
        final dateB = b.rawData['CalendarDate'] as String? ?? '';
        return dateA.compareTo(dateB);
      });

      return [
        HomeRow(
          id: 'merged_calendar',
          title: 'Upcoming Releases',
          rowType: HomeRowType.pluginDynamic,
          items: mergedItems,
        )
      ];
    } catch (e) {
      debugPrint('[MergedCalendar] Failed to load merged calendar: $e');
      return const [];
    }
  }

  Future<void> _checkAndTriggerDailyExternalRowsRefresh() async {
    final lastRefreshMs = _prefs.get(UserPreferences.lastExternalRowsRefreshTime);
    final now = DateTime.now();
    final lastRefreshDate = DateTime.fromMillisecondsSinceEpoch(lastRefreshMs);
    final isDifferentDay = lastRefreshMs == 0 ||
        now.year != lastRefreshDate.year ||
        now.month != lastRefreshDate.month ||
        now.day != lastRefreshDate.day ||
        now.difference(lastRefreshDate).inHours >= 24;

    if (!isDifferentDay) return;

    debugPrint('[DailyRefresh] Day changed or first run. Triggering background cache refresh of enabled lists...');

    await _prefs.set(UserPreferences.lastExternalRowsRefreshTime, now.millisecondsSinceEpoch);
    _seasonalMemo = null;

    unawaited(() async {
      try {
        // Let the initial home load settle before this network sweep and its
        // follow-up load() run.
        await Future.delayed(const Duration(seconds: 15));
        if (_client.userId != _ownerUserId) return;

        final futures = <Future<void>>[];

        final customService = GetIt.instance<CustomExternalListsService>();
        final configs = _prefs.homeSectionsConfig;
        for (final config in configs) {
          if (config.pluginSource == HomeSectionPluginSource.custom && config.enabled) {
            futures.add(() async {
              try {
                await customService.fetchCustomRow(config, forceRefresh: true);
              } catch (e) {
                debugPrint('[DailyRefresh] Failed to refresh custom row ${config.pluginSection}: $e');
              }
            }());
          }
        }

        if (futures.isNotEmpty) {
          await Future.wait(futures);
          debugPrint('[DailyRefresh] Background cache refresh complete. Reloading HomeViewModel rows...');
          await load(preserveExisting: true, lazily: true);
        }
      } catch (e) {
        debugPrint('[DailyRefresh] Error during background refresh: $e');
      }
    }());
  }
}

class _CalendarItemWithDate {
  final AggregatedItem item;
  final DateTime date;
  _CalendarItemWithDate({required this.item, required this.date});
}

/// A seasonal answer from Moonbase, mapped to Home items. Owned movies belong
/// to this server and play, suggestions are Seerr cards.
class SeasonalRowData {
  final String holiday;
  final List<AggregatedItem> owned;
  final List<AggregatedItem> suggestions;
  const SeasonalRowData({
    required this.holiday,
    required this.owned,
    required this.suggestions,
  });
}

/// Reads the device games list before « Mes médias » is built, so its
/// « Jeux » tile shows on the first load. Never holds the row back long.
Future<void> _loadLocalGamesQuickly() async {
  try {
    await Future.wait([
      LocalGamesStore.instance.load(),
      // Le PC de jeu d'un ami fait aussi apparaître la tuile « Jeux ».
      GamePcStore.preload(),
      // RomM aussi.
      RommStore.preload(),
    ]).timeout(const Duration(seconds: 2));
  } catch (_) {}
}

/// Seerr is set up on the server, but not for this Jellyfin account.
class _SeerrNotConnected implements Exception {
  const _SeerrNotConnected();

  @override
  String toString() => 'Seerr : compte pas connecté';
}
