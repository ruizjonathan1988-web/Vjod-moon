import 'dart:async';

import 'package:custom_tv_text_field/custom_tv_text_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:server_core/server_core.dart';

import '../../../data/models/aggregated_item.dart';
import '../../../data/offline/connectivity_aware_media_server_client.dart';
import '../../../data/repositories/multi_server_repository.dart';
import '../../../data/repositories/search_repository.dart';
import '../../../data/repositories/seerr_repository.dart';
import '../home/home_view_model.dart';
import '../vjod_tv/ma_tv_replay_screen.dart' show showReplaySheet;
import '../../../data/services/vjod/ma_tv_replay.dart' show MaTvReplay, ReplayItem;
import '../../../util/accent_folding.dart' show foldForSearch;
import '../../../data/services/vjod/direct_hub.dart' show DirectKind, directReplayKind;
import '../../../data/services/plugin_sync_service.dart';
import '../../../data/services/recent_searches_store.dart';
import '../../../data/services/remote_search_session.dart';
import '../../../data/services/voice_search_controller.dart';
import '../../../data/viewmodels/search_view_model.dart';
import '../../../data/services/vjod/iptv_progress.dart';
import '../../../data/services/vjod/xtream_catalog.dart';
import '../../../data/services/vjod/channel_search.dart' show normalizeChannelQuery;
import '../../../data/services/vjod/ma_tv.dart' show MaTvAccess, MaTvChannel, MaTvClient, ensureMaTvConfigured, searchChannelHits;
import '../../../util/vjod_log.dart' show vjodLogError;
import '../vjod_tv/ma_tv_open.dart' show sayMaTvSilent;
import '../vjod_tv/ma_tv_player_screen.dart' show MaTvPlayerScreen;
import '../vjod_tv/ma_tv_widgets.dart' show maTvRoute;
import '../../../preference/preference_constants.dart';
import '../../../preference/user_preferences.dart';
import '../../../preference/seerr_preferences.dart';
import '../../navigation/destinations.dart';
import '../vjod/provider_player_screen.dart' show providerPlayerTitle;
import '../../widgets/vjod/provider_play.dart' show openProviderFiche;
import '../../navigation/route_lifecycle_observer.dart';
import '../../../util/artwork_request_size.dart';
import '../../../util/platform_detection.dart';
import '../../../util/game_library.dart';
import '../../../util/games/game_search.dart';
import '../../widgets/games/vjod_game_shelves.dart' show loadAllGameItems;
import '../../../data/services/games/local_game_thumbnails.dart' show libretroThumbnailSystem;
import '../../../util/focus/dpad_keys.dart';
import '../../../l10n/app_localizations.dart';
import '../../util/error_message.dart';
import '../../util/search_group_title_localizer.dart';
import '../../../util/focus/grid_focus_node_mixin.dart';
import '../../../util/focus/row_focus_coordinator.dart';
import '../../theme/app_theme_controller.dart';
import '../../widgets/bottom_nav/bottom_navbar.dart';
import '../../widgets/library_row.dart';
import '../../widgets/media_badge.dart';
import '../../widgets/media_card.dart';
import '../../widgets/navigation_layout.dart';
import '../../widgets/focus/context_menu_sheet.dart';
import '../../widgets/focus/request_initial_focus.dart';
import '../../widgets/sliding_pill_tabs.dart';
import '../../widgets/skeleton/skeleton_library_grid.dart';
import '../../../util/vjod_text.dart';
import '../../../util/voice_command.dart';

class SearchScreen extends StatefulWidget {
  final String? initialQuery;
  final String? scopedLibraryId;
  final RemoteSearchSession? remoteSearch;

  /// VJOD 5.38 : ouverte par le bouton micro (ou Recherche) de la
  /// télécommande, la recherche écoute tout de suite.
  final bool startVoice;

  /// « Ok Google, mets Coco » : la phrase dite, à comprendre. Avec
  /// [voiceCommandPlay], l'Assistant a demandé une lecture.
  final String? voiceCommand;
  final bool voiceCommandPlay;

  const SearchScreen({
    super.key,
    this.initialQuery,
    this.scopedLibraryId,
    this.remoteSearch,
    this.startVoice = false,
    this.voiceCommand,
    this.voiceCommandPlay = false,
  });

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen>
    with GridFocusNodeMixin, RouteAware {
  final _searchController = TextEditingController();
  final _voiceFocus = FocusNode();
  final _searchFocus = FocusNode();
  final _searchInputFocus = FocusNode();
  final _searchTvFieldKey = GlobalKey<CustomTVTextFieldState>();
  final _resultsScrollController = ScrollController();
  // Per-card focus nodes for the All tab's row layout, keyed 'row:col'.
  final Map<String, FocusNode> _allRowNodes = <String, FocusNode>{};
  // Per-row keys so focusing a card can scroll its whole row (title included)
  // into view rather than just the card.
  final Map<String, GlobalKey> _allRowKeys = <String, GlobalKey>{};
  // What each All tab row shows, top to bottom, as of the last build. Nodes
  // and keys go by this rather than the row's position, so a row that arrives
  // late doesn't take focus or scroll position from the rows below it.
  List<String> _allRowIds = const [];
  // The results tab pill is a single focus stop.
  final _tabsFocusNode = FocusNode(debugLabel: 'search_tabs');
  // Vertical focus model: search field, then the tabs pill. Rebuilt each build.
  final _coordinator = RowFocusCoordinator();
  final _voiceController = VoiceSearchController();
  late final SearchViewModel _vm;
  late final SearchRepository _searchRepository;
  late final RecentSearchesStore _recentSearchesStore;
  late final UserPreferences _userPreferences;
  List<String> _recentSearches = const [];
  static const _tmdbPosterBase = 'https://image.tmdb.org/t/p/w342';
  int _selectedTab = 0;
  String? _tabSelectionQuery;
  // The tabs as of the last results, so the selection stays on its tab when a
  // group arrives late.
  List<String> _shownTabKeys = const [];
  bool _focusTabsAfterResults = false;
  bool _applyingRemoteSearch = false;
  String _lastSearchText = '';

  // Tracks the current grid tab's content so async refreshes can restore focus
  // without stealing it from the search field.
  int _lastGridCount = -1;
  Object? _lastGridFirstId;

  /// The focus node that owns the search field on this platform.
  FocusNode get _fieldNode =>
      PlatformDetection.isTV ? _searchFocus : _searchInputFocus;

  @override
  void initState() {
    super.initState();
    final getIt = GetIt.instance;
    _searchRepository = getIt<SearchRepository>();
    _recentSearchesStore = getIt<RecentSearchesStore>();
    _userPreferences = getIt<UserPreferences>();
    _recentSearches = _recentSearchesStore.recent;
    _vm = SearchViewModel(
      _searchRepository,
      getIt<MediaServerClient>(),
      scopedParentId: widget.scopedLibraryId,
      multiServerRepository: widget.scopedLibraryId == null &&
              _userPreferences.get(UserPreferences.enableMultiServerLibraries) &&
              !shouldUseOfflineCatalog()
          ? getIt<MultiServerRepository>()
          : null,
    );
    _vm.addListener(_onViewModelChanged);
    _vm.warmUpProvider();
    _vm.warmUpChannels();
    _vm.connectSeerr = _connectSeerr;
    _vm.warmUpSeerr();
    unawaited(_loadTvChannels());

    if (widget.startVoice) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_toggleVoiceSearch());
      });
    }
    if (widget.initialQuery != null && widget.initialQuery!.isNotEmpty) {
      _searchController.text = widget.initialQuery!;
      _vm.searchImmediate(widget.initialQuery!);
    }
    final command = VoiceCommand.parse(
      widget.voiceCommand,
      forcePlay: widget.voiceCommandPlay,
    );
    if (command != null) _runVoiceCommand(command);

    _searchController.addListener(_onSearchTextChanged);
    _voiceFocus.addListener(_onFocusChanged);
    _searchFocus.addListener(_onFocusChanged);
    _searchInputFocus.addListener(_onFocusChanged);
    _voiceController.addListener(_onVoiceControllerChanged);

    if (widget.remoteSearch != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        widget.remoteSearch!.attach(_applyRemoteSearch);
        _fieldNode.requestFocus();
      });
    }

    // Let keyboard/remote arrows leave the normal-layout search field.
    if (!PlatformDetection.isTV) {
      _searchInputFocus.onKeyEvent = _onSearchInputKey;
    }
    // Initial focus is granted by the RequestInitialFocus wrapper in build().
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (widget.remoteSearch != null && route is PageRoute<dynamic>) {
      pageRouteLifecycleObserver.subscribe(this, route);
    }
  }

  @override
  void didPushNext() => widget.remoteSearch?.close();

  Future<SeerrRepository?> _connectSeerr() async {
    // Kids Mode: nothing says the age of what Seerr finds, so it isn't asked.
    if (_userPreferences.get(UserPreferences.kidsModeEnabled)) return null;
    // It's asked through the server: out of reach, only downloads are searched.
    if (shouldUseOfflineCatalog()) return null;
    final getIt = GetIt.instance;
    if (!getIt.isRegistered<SeerrRepository>()) return null;
    final repo = await getIt.getAsync<SeerrRepository>();
    await repo.ensureInitialized();
    if (repo.isAvailable) return repo;
    // A server without Seerr, or a profile not signed in to it, isn't Seerr
    // failing to answer.
    if (repo.serverReportsEnabled ||
        !getIt<PluginSyncService>().seerrAvailable) {
      return null;
    }
    throw StateError('Seerr unavailable');
  }

  /// Demande à lancer dès que ses sources répondent (« mets Coco »,
  /// « mets TF1 », « joue à Sonic »).
  VoiceCommand? _pendingVoice;
  Timer? _voiceDeadline;
  // Passé ce délai, on décide avec ce qui a répondu : rien ne doit se lancer
  // tout seul longtemps après la demande.
  static const _voicePatience = Duration(seconds: 10);

  Future<List<GameSearchItem>>? _voiceGamesFuture;
  List<GameSearchItem>? _voiceGames;

  Future<List<GameSearchItem>> _loadVoiceGames() =>
      _voiceGamesFuture ??= loadAllGameItems().then((games) {
        _voiceGames = games;
        if (mounted) _maybeLaunchVoiceCommand();
        return games;
      }).catchError((Object e) {
        vjodLogError('Recherche : jeux à la voix', e);
        _voiceGames = const [];
        if (mounted) _maybeLaunchVoiceCommand();
        return const <GameSearchItem>[];
      });

  void _runVoiceCommand(VoiceCommand command) {
    _searchController.text = command.query;
    _searchController.selection =
        TextSelection.collapsed(offset: command.query.length);
    _voiceDeadline?.cancel();
    _pendingVoice = command.play ? command : null;
    if (command.play) {
      _voiceDeadline = Timer(_voicePatience, () {
        if (mounted) _maybeLaunchVoiceCommand(lastCall: true);
      });
      if (_userPreferences.get(UserPreferences.kidsModeEnabled)) {
        _voiceGames = const [];
      } else if (command.kind == VoiceKind.any || command.kind == VoiceKind.game) {
        _vm.allGameItems = _loadVoiceGames;
        unawaited(_loadVoiceGames());
      }
    }
    _vm.searchImmediate(command.query);
  }

  /// Lance ce qui est demandé à la voix quand un seul résultat convient ;
  /// sinon la liste reste affichée pour choisir.
  void _maybeLaunchVoiceCommand({bool lastCall = false}) {
    final command = _pendingVoice;
    if (command == null) return;
    // Autre chose tapé ou ouvert entre-temps : la demande est oubliée.
    if (_vm.query.trim() != command.query.trim() ||
        ModalRoute.of(context)?.isCurrent == false) {
      if (lastCall || _vm.state != SearchState.idle) _pendingVoice = null;
      return;
    }
    final answered = _vm.state == SearchState.ready || _vm.state == SearchState.error;
    final seen = <String>{};
    final candidates = <AggregatedItem>[
      for (final group in _vm.results)
        for (final item in group.items)
          if (VoiceCommand.launchableTypes.contains(item.type) &&
              seen.add('${item.serverId}/${item.id}'))
            item,
    ];
    final channels = _tvChannels ?? const <MaTvChannel>[];
    final allGames = _voiceGames;
    final games = allGames == null
        ? null
        : searchGameItems(allGames, command.query);
    final decision = command.choose(
      videos: answered ? [for (final item in candidates) item.name] : null,
      channels: _tvChannelsAnswered
          ? [for (final c in channels) (name: c.name, number: c.number, country: c.country)]
          : null,
      games: games == null
          ? null
          : [
              for (final g in games)
                (
                  title: gameDisplayTitle(g.game.title, g.game.fileName),
                  consoles: [
                    g.systemName,
                    ?libretroThumbnailSystem(g.game.core)?.label,
                    ?libretroThumbnailSystem(g.game.system)?.label,
                  ],
                ),
            ],
      lastCall: lastCall,
    );
    if (decision.wait) return;
    _pendingVoice = null;
    _voiceDeadline?.cancel();
    switch (decision.kind) {
      case VoiceKind.video:
        final item = candidates[decision.index];
        context.push(
          Destinations.item(item.id, serverId: item.serverId, autoPlay: true),
        );
      case VoiceKind.channel:
        // Toute la liste, pour zapper ensuite comme dans Direct.
        _openChannel(channels, decision.index, category: 'all');
      case VoiceKind.game:
        final item = games![decision.index];
        context.push(
          Destinations.gameDetailOf(item.libraryId, item.game.id, autoPlay: true),
        );
      case VoiceKind.any || null:
        break;
    }
  }

  void _onViewModelChanged() {
    _maybeLaunchVoiceCommand();
    final query = _searchController.text.trim();
    _searchReplay(_vm.query.trim());
    final tabKeys = _tabKeys;
    final keptTab = _selectedTab < _shownTabKeys.length
        ? tabKeys.indexOf(_shownTabKeys[_selectedTab])
        : -1;
    _shownTabKeys = tabKeys;
    if (_tabCount > 0 && query != _tabSelectionQuery) {
      _tabSelectionQuery = query;
      _selectedTab = _leadingTabCount;
    } else if (keptTab >= 0) {
      _selectedTab = keptTab;
    } else if (_selectedTab >= _tabCount) {
      _selectedTab = _tabCount == 0 ? 0 : _leadingTabCount;
    }
    if (_focusTabsAfterResults && _tabCount > 0) {
      _focusTabsAfterResults = false;
      // The keyboard opened again to correct the text keeps the remote.
      if (!CustomTVTextField.isKeyboardVisibleNotifier.value) {
        _selectedTab = _leadingTabCount;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _tabsFocusNode.canRequestFocus) {
            _tabsFocusNode.requestFocus();
          }
        });
      }
    }
    _maybeBumpGridVersion();
    _keepFocusedAllCardInView();
    if (mounted) setState(() {});
  }

  // A row that arrives late pushes the rows below it down, which can leave the
  // focused card off screen.
  void _keepFocusedAllCardInView() {
    final focused = FocusManager.instance.primaryFocus;
    if (focused == null || !_allRowNodes.containsValue(focused)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final cardContext = focused.context;
      if (!mounted || cardContext == null) return;
      unawaited(
        Scrollable.ensureVisible(
          cardContext,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        ),
      );
    });
  }

  // Detect when the current grid tab's content changed (async results arriving)
  // and restore focus into the grid, mirroring library_browse_screen. The guard
  // keeps a debounced refresh from yanking focus off the search field while the
  // user is still typing.
  void _maybeBumpGridVersion() {
    final count = _currentTabItemCount();
    final firstId = _currentGridFirstId();
    if (count == _lastGridCount && firstId == _lastGridFirstId) return;
    _lastGridCount = count;
    _lastGridFirstId = firstId;
    gridContentVersion++;
    cleanupGridFocusNodes(count);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final primary = FocusManager.instance.primaryFocus;
      final inGrid =
          primary != null &&
          gridItemFocusNodes.values.any((n) => identical(n, primary));
      if (primary == null || inGrid) {
        restoreGridFocusIfNeeded();
      }
    });
  }

  Object? _currentGridFirstId() {
    if (_tabIsAll(_selectedTab)) return null;
    if (_tabIsSeerr(_selectedTab)) {
      return _vm.seerrResults.isEmpty ? null : _vm.seerrResults.first.id;
    }
    if (_tabIsGames(_selectedTab)) {
      return _vm.gameResults.isEmpty ? null : _vm.gameResults.first.game.id;
    }
    final gi = _groupIndex(_selectedTab);
    if (gi >= 0 && gi < _vm.results.length) {
      final items = _vm.results[gi].items;
      return items.isEmpty ? null : items.first.id;
    }
    return null;
  }

  void _onSearchTextChanged() {
    if (!_applyingRemoteSearch && _searchController.text != _lastSearchText) {
      widget.remoteSearch?.close();
    }
    // The text is being corrected: what the last search brings no longer takes
    // the remote. A search sent off asks for it again after setting its text.
    if (_searchController.text != _lastSearchText) {
      _focusTabsAfterResults = false;
    }
    _lastSearchText = _searchController.text;
    _vm.searchDebounced(_searchController.text);
    if (mounted) setState(() {});
  }

  Future<List<String>> _fetchKeyboardSuggestions(String query) {
    return _searchRepository.suggest(
      query,
      parentId: widget.scopedLibraryId,
      limit: 5,
    );
  }

  void _applyRemoteSearch(String text) {
    if (!mounted) return;
    _applyingRemoteSearch = true;
    try {
      // A native editor has its own snapshot. Dismiss it before applying phone
      // text so a later native completion can't replace the newer query.
      _searchTvFieldKey.currentState?.closeKeyboard(submit: false);
      _searchController.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    } finally {
      _applyingRemoteSearch = false;
    }
  }

  Future<void> _saveRecentSearch(String query) async {
    await _recentSearchesStore.add(query);
    if (!mounted) return;
    setState(() {
      _recentSearches = _recentSearchesStore.recent;
    });
  }

  void _onSearchSubmitted(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;

    _searchController.text = trimmed;
    _searchController.selection = TextSelection.collapsed(
      offset: trimmed.length,
    );
    _vm.searchImmediate(trimmed);
    unawaited(_saveRecentSearch(trimmed));

    if (PlatformDetection.isTV) {
      _focusTabsAfterResults = true;
    }
  }

  /// Listening under way whose end hasn't been told yet, and whether it heard
  /// anything.
  bool _voiceAwaited = false;
  bool _voiceHeard = false;

  void _onVoiceControllerChanged() {
    _sayVoiceFailure();
    if (mounted) setState(() {});
  }

  /// Listening stopped on an error: the mic says why and takes the remote
  /// back. Some devices give the error after the end, others before.
  void _sayVoiceFailure() {
    final code = _voiceController.lastErrorCode;
    if (!mounted ||
        !_voiceAwaited ||
        _voiceController.isListening ||
        code == null) {
      return;
    }
    _voiceAwaited = false;
    // What it heard is already being searched: nothing to say then.
    if (!_voiceHeard ||
        !(code.contains('no_match') || code.contains('speech_timeout'))) {
      _showVoiceSearchError(_voiceErrorMessage(AppLocalizations.of(context)));
    }
    // Unless the viewer went on to something else meanwhile.
    if (PlatformDetection.isTV &&
        _voiceFocus.context != null &&
        (ModalRoute.of(context)?.isCurrent ?? true) &&
        !CustomTVTextField.isKeyboardVisibleNotifier.value) {
      _voiceFocus.requestFocus();
    }
  }

  void _onFocusChanged() {
    if (_searchFocus.hasFocus || _searchInputFocus.hasFocus) {
      _restoreNavbarToNormalPosition();
    }
    if (mounted) setState(() {});
  }

  void _restoreNavbarToNormalPosition() {
    if (!_resultsScrollController.hasClients ||
        _resultsScrollController.offset <= 0) {
      return;
    }
    _resultsScrollController.animateTo(
      0,
      duration: const Duration(milliseconds: 140),
      curve: Curves.easeOut,
    );
  }

  // Seerr and Games are leading special tabs (when they have results), then the
  // All tab, then the group tabs.
  // Gated here rather than at the render, because _leadingTabCount and every
  // tab index predicate are derived from this.
  bool get _hasSeerr =>
      _vm.seerrResults.isNotEmpty &&
      !GetIt.instance<UserPreferences>().get(UserPreferences.kidsModeEnabled);
  bool get _hasGames => _vm.gameResults.isNotEmpty;
  bool get _hasProvider => _vm.providerResults.isNotEmpty;

  bool get _vjodNames =>
      ThemeRegistry.active.id == ThemeRegistry.vjodId ||
      ThemeRegistry.active.id == ThemeRegistry.ecrinId;

  // VJOD: Ma TV's channels (name, number, programme on now) come first in the
  // results, so « TF1 » or « PSG » finds the channel and not only films.
  List<MaTvChannel>? _tvChannels;
  // Vrai aussi quand Ma TV n'est pas là : la voix n'attend plus de chaînes.
  bool _tvChannelsAnswered = false;

  Future<void> _loadTvChannels() async {
    await _fetchTvChannels();
    if (!mounted) return;
    _tvChannelsAnswered = true;
    _maybeLaunchVoiceCommand();
  }

  /// A search inside one library only answers with what it holds.
  bool get _scoped => widget.scopedLibraryId?.isNotEmpty ?? false;

  Future<void> _fetchTvChannels() async {
    if (_scoped) return;
    if (_userPreferences.get(UserPreferences.kidsModeEnabled)) return;
    try {
      if (!await ensureMaTvConfigured() || !await MaTvAccess.allowed()) return;
      final all = await MaTvClient().allChannels();
      if (!mounted || all == null) return;
      setState(() => _tvChannels = all);
    } catch (e) {
      vjodLogError('Recherche : chaînes de Ma TV', e);
    }
  }

  // VJOD 5.13: the hits are read a dozen times per frame (tabs, counts, the
  // row itself) and every focus move rebuilds the screen, so they are worked
  // out once per query and channel list.
  List<MaTvChannel> _channelHitsCache = const [];
  List<MaTvChannel>? _channelHitsSource;
  String? _channelHitsQuery;

  List<MaTvChannel> get _channelHits {
    final all = _tvChannels;
    final q = _vm.query;
    if (all == null || normalizeChannelQuery(q).isEmpty) return const [];
    if (!identical(all, _channelHitsSource) || q != _channelHitsQuery) {
      _channelHitsSource = all;
      _channelHitsQuery = q;
      _channelHitsCache = searchChannelHits(all, q);
    }
    return _channelHitsCache;
  }

  bool get _hasChannels => _channelHits.isNotEmpty || _replayHits.isNotEmpty;

  // VJOD 4.29: the channels' replay answers too, in the same row as the
  // channels (« Chaînes et replay »).
  List<ReplayItem> _replayHits = const [];
  String _replayQuery = '';

  void _searchReplay(String q) {
    if (_scoped || q == _replayQuery) return;
    _replayQuery = q;
    if (q.length < 3 || _userPreferences.get(UserPreferences.kidsModeEnabled)) {
      if (_replayHits.isNotEmpty) setState(() => _replayHits = const []);
      return;
    }
    unawaited(MaTvReplay().search(q).then((found) {
      if (!mounted || _replayQuery != q) return;
      // VJOD 5.42 : seulement les émissions dont le nom ou le titre contient
      // ce qu'on cherche. « Mario » sortait « C à vous » et « C dans l'air »
      // parce qu'un invité s'appelait ainsi : ils passaient devant les films.
      final want = foldForSearch(q);
      // VJOD 5.43 : le titre d'un magazine porte le nom de ses invités
      // (« C à vous, avec Mario… ») : pour lui, seul le nom de l'émission
      // compte ; le titre ne compte que pour un film, un épisode ou un match.
      final named = [
        for (final e in found)
          if (foldForSearch(e.show).contains(want) ||
              (directReplayKind(e) != DirectKind.other && foldForSearch(e.title).contains(want)))
            e,
      ];
      setState(() => _replayHits = named.take(12).toList());
    }).catchError((Object _) {}));
  }

  int get _tabCount {
    final hasContent =
        _vm.results.isNotEmpty || _hasSeerr || _hasGames || _hasProvider || _hasChannels;
    return hasContent ? _leadingTabCount + 1 + _vm.results.length : 0;
  }

  // Names the tabs in the order _buildResults labels them.
  List<String> get _tabKeys => _tabCount == 0
      ? const []
      : [
          if (_hasSeerr) 'seerr',
          if (_hasGames) 'games',
          'all',
          for (final group in _vm.results) group.itemTypes.first,
        ];

  // How many special tabs sit before the All tab. This is also the All index.
  int get _leadingTabCount => (_hasSeerr ? 1 : 0) + (_hasGames ? 1 : 0);

  bool _tabIsSeerr(int index) => _hasSeerr && index == 0;

  bool _tabIsGames(int index) => _hasGames && index == (_hasSeerr ? 1 : 0);

  bool _tabIsAll(int index) => index == _leadingTabCount;

  // The _vm.results index for a group tab, which follow the All tab.
  int _groupIndex(int tab) => tab - _leadingTabCount - 1;

  void _selectTab(int index) {
    if (index == _selectedTab) return;
    setState(() => _selectedTab = index);
    cleanupGridFocusNodes(_currentTabItemCount());
    _lastGridCount = -1;
    _lastGridFirstId = null;
    if (_resultsScrollController.hasClients) {
      _resultsScrollController.jumpTo(0);
    }
  }

  // Moves focus up/down between the search field and the tabs pill, falling
  // back to the navbar at the top edge. Mirrors book_browse_screen.
  bool _moveVertical(int fromIndex, bool isUp) {
    if (_coordinator.moveVertical(fromIndex: fromIndex, isUp: isUp)) {
      return true;
    }
    if (isUp) {
      final focusNavbar = NavigationLayout.focusNavbarNotifier.value;
      if (focusNavbar != null) {
        focusNavbar();
        return true;
      }
    }
    return false;
  }

  void _focusFirstResult() {
    if (_tabIsAll(_selectedTab)) {
      _focusAllCard(0, 0);
    } else {
      _focusGridCell(0);
    }
  }

  void _ensureVisibleNode(FocusNode node) {
    final nodeContext = node.context;
    if (nodeContext == null) return;
    unawaited(
      Scrollable.ensureVisible(
        nodeContext,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
        alignment: 0.2,
        alignmentPolicy: ScrollPositionAlignmentPolicy.explicit,
      ),
    );
  }

  void _focusGridCell(int index) {
    final node = getGridItemFocusNode(index);
    if (node.context != null) {
      node.requestFocus();
      _ensureVisibleNode(node);
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = getGridItemFocusNode(index);
      if (target.canRequestFocus) {
        target.requestFocus();
        _ensureVisibleNode(target);
      }
    });
  }

  bool _isPlayKey(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.play ||
      key == LogicalKeyboardKey.mediaPlay ||
      key == LogicalKeyboardKey.mediaPlayPause;

  KeyEventResult _onGridKey({
    required int index,
    required int columns,
    required int count,
    required KeyEvent event,
  }) {
    if (!event.isActionable) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final column = index % columns;

    if (key.isLeftKey) {
      if (column == 0) {
        if (event is KeyDownEvent) {
          return _tryFocusSidebar()
              ? KeyEventResult.handled
              : KeyEventResult.ignored;
        }
        return KeyEventResult.ignored;
      }
      _focusGridCell(index - 1);
      return KeyEventResult.handled;
    }
    if (key.isRightKey) {
      if (column == columns - 1 || index >= count - 1) {
        return KeyEventResult.handled;
      }
      _focusGridCell(index + 1);
      return KeyEventResult.handled;
    }
    if (key.isUpKey) {
      if (index < columns) {
        _tabsFocusNode.requestFocus();
        return KeyEventResult.handled;
      }
      _focusGridCell(index - columns);
      return KeyEventResult.handled;
    }
    if (key.isDownKey) {
      final target = index + columns;
      if (target >= count) return KeyEventResult.handled;
      _focusGridCell(target);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  bool _tryFocusSidebar() {
    if (_userPreferences.get(UserPreferences.navbarPosition) !=
        NavbarPosition.left) {
      return false;
    }
    final focusNavbar = NavigationLayout.focusNavbarNotifier.value;
    if (focusNavbar != null) {
      focusNavbar();
      return true;
    }
    return FocusScope.of(context).previousFocus();
  }

  bool _tryFocusNavbar() {
    final focusNavbar = NavigationLayout.focusNavbarNotifier.value;
    if (focusNavbar != null) {
      focusNavbar();
      return true;
    }
    return FocusScope.of(context).previousFocus();
  }

  void _applyVoiceSearchResult(String result, {required bool isFinal}) {
    // Sur la box (sans Assistant), « mets Coco » au micro lance le film ;
    // « Coco » tout court cherche comme avant.
    if (isFinal) {
      final command = VoiceCommand.parse(result);
      if (command != null && command.play) {
        _runVoiceCommand(command);
        unawaited(_saveRecentSearch(command.query));
        if (mounted) setState(() {});
        return;
      }
      // « cherche Coco » : le mot de commande ne se cherche pas.
      if (command != null && command.searchOnly) result = command.query;
    }
    final query = result.trim();
    _searchController.text = query;
    _searchController.selection = TextSelection.collapsed(offset: query.length);

    if (query.isEmpty) {
      _vm.searchDebounced('');
    } else if (isFinal) {
      _vm.searchImmediate(query);
    } else {
      _vm.searchDebounced(query);
    }

    if (!isFinal) return;

    if (query.isNotEmpty) {
      unawaited(_saveRecentSearch(query));
    }

    if (mounted) {
      if (PlatformDetection.isTV) {
        _searchFocus.requestFocus();
      } else {
        _searchInputFocus.requestFocus();
      }
    }
    if (mounted) {
      setState(() {});
    }
  }

  String _voiceLocaleCode(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final languageCode = locale.languageCode.trim();
    final countryCode = locale.countryCode?.trim();

    if (languageCode.isEmpty) {
      return 'en_US';
    }
    if (countryCode == null || countryCode.isEmpty) {
      return languageCode;
    }
    return '${languageCode}_$countryCode';
  }

  @override
  void dispose() {
    pageRouteLifecycleObserver.unsubscribe(this);
    widget.remoteSearch?.close();
    _voiceDeadline?.cancel();
    _vm.removeListener(_onViewModelChanged);
    _searchController.removeListener(_onSearchTextChanged);
    _voiceFocus.removeListener(_onFocusChanged);
    _searchFocus.removeListener(_onFocusChanged);
    _searchInputFocus.removeListener(_onFocusChanged);
    _voiceController.removeListener(_onVoiceControllerChanged);
    _voiceController.dispose();
    _voiceFocus.dispose();
    _searchFocus.dispose();
    _searchInputFocus.dispose();
    _resultsScrollController.dispose();
    _tabsFocusNode.dispose();
    for (final node in _allRowNodes.values) {
      node.dispose();
    }
    _allRowNodes.clear();
    disposeGridFocusNodes();
    _vm.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _toggleVoiceSearch() async {
    final l10n = AppLocalizations.of(context);

    if (_voiceController.isListening) {
      await _voiceController.stopListening();
      return;
    }

    FocusManager.instance.primaryFocus?.unfocus();
    _voiceAwaited = false;
    _voiceHeard = false;

    final startResult = await _voiceController.startListening(
      localeCode: _voiceLocaleCode(context),
      onText: (text, {required isFinal}) {
        _voiceHeard = true;
        if (isFinal) _voiceAwaited = false;
        _applyVoiceSearchResult(text, isFinal: isFinal);
      },
    );

    if (!mounted) return;

    switch (startResult) {
      case VoiceSearchStartResult.listeningStarted:
        _voiceAwaited = true;
        _sayVoiceFailure();
        return;
      case VoiceSearchStartResult.permissionDeniedPermanently:
        _showVoiceSearchError(
          _voiceErrorMessage(l10n),
          showSettingsAction: true,
        );
        return;
      case VoiceSearchStartResult.permissionDenied:
      case VoiceSearchStartResult.unavailable:
      case VoiceSearchStartResult.failed:
        _showVoiceSearchError(_voiceErrorMessage(l10n));
        return;
    }
  }

  String _voiceErrorMessage(AppLocalizations l10n) {
    final code = (_voiceController.lastErrorCode ?? '').toLowerCase();
    if (_voiceController.permissionPermanentlyDenied ||
        code.contains('permission_permanently_denied')) {
      return l10n.voiceSearchPermissionPermanentlyDenied;
    }
    if (_voiceController.permissionDenied ||
        code.contains('permission_denied') ||
        code.contains('error_permission')) {
      return l10n.voiceSearchPermissionRequired;
    }
    if (code.contains('error_no_match')) {
      return l10n.voiceSearchNoMatch;
    }
    if (code.contains('error_speech_timeout')) {
      return l10n.voiceSearchNoSpeechDetected;
    }
    if (code.contains('error_audio')) {
      return l10n.voiceSearchMicrophoneError;
    }
    if (code.contains('error_network')) {
      return l10n.voiceSearchNeedsInternet;
    }
    if (code.contains('error_busy') ||
        code.contains('error_client') ||
        code.contains('error_server') ||
        code.contains('error_too_many_requests')) {
      return l10n.voiceSearchServiceBusy;
    }
    // The recognizer's own codes mean nothing to the viewer.
    if (code.startsWith('error_') || code == 'speech_listen_failed') {
      return l10n.voiceSearchUnavailable;
    }
    final message = _voiceController.lastErrorMessage?.trim();
    if (message != null && message.isNotEmpty) {
      return message;
    }
    return l10n.voiceSearchUnavailable;
  }

  void _showVoiceSearchError(
    String message, {
    bool showSettingsAction = false,
  }) async {
    if (!mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    final controller = messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        action: showSettingsAction
            ? SnackBarAction(
                label: AppLocalizations.of(context).settings,
                onPressed: () {
                  openAppSettings();
                },
              )
            : null,
      ),
    );

    // A screen reader can keep the snackbar from auto-dismissing, so close this
    // specific snackbar after a delay rather than whatever is current then.
    await Future.delayed(const Duration(seconds: 5));
    controller.close();
  }

  KeyEventResult _onVoiceKey(FocusNode node, KeyEvent event) {
    if (!PlatformDetection.isTV) {
      if (isActivateKey(event)) {
        _toggleVoiceSearch();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey.isUpKey) {
      if (_userPreferences.get(UserPreferences.navbarPosition) ==
          NavbarPosition.top) {
        return _tryFocusNavbar()
            ? KeyEventResult.handled
            : KeyEventResult.ignored;
      }
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      _searchFocus.requestFocus();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.select) {
      _toggleVoiceSearch();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _onSearchKey(FocusNode node, KeyEvent event) {
    if (!PlatformDetection.isTV) return KeyEventResult.ignored;
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey.isUpKey) {
      if (_userPreferences.get(UserPreferences.navbarPosition) ==
          NavbarPosition.top) {
        return _tryFocusNavbar()
            ? KeyEventResult.handled
            : KeyEventResult.ignored;
      }
      return KeyEventResult.handled;
    }
    if (event.logicalKey.isDownKey) {
      if (_tabCount == 0) {
        return KeyEventResult.ignored;
      }
      _tabsFocusNode.requestFocus();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      return _tryFocusSidebar()
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowRight &&
        !PlatformDetection.isAppleTV) {
      _voiceFocus.requestFocus();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.select) {
      if (!_searchFocus.hasFocus) _searchFocus.requestFocus();
      _searchTvFieldKey.currentState?.openKeyboard();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // Desktop key handling for the plain TextField, attached directly to
  // _searchInputFocus (the login-screen pattern) so it fires before the field
  // consumes the key. Only Up/Down leave the field; Left/Right stay caret moves.
  KeyEventResult _onSearchInputKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey.isDownKey) {
      if (_tabCount == 0) return KeyEventResult.ignored;
      _tabsFocusNode.requestFocus();
      return KeyEventResult.handled;
    }
    if (event.logicalKey.isUpKey) {
      if (_userPreferences.get(UserPreferences.navbarPosition) ==
          NavbarPosition.top) {
        return _tryFocusNavbar()
            ? KeyEventResult.handled
            : KeyEventResult.ignored;
      }
      return KeyEventResult.ignored;
    }
    return KeyEventResult.ignored;
  }

  String? _imageUrl(AggregatedItem item, {int? maxWidth, int? maxHeight}) {
    final api = _vm.imageApiFor(item);
    final type = item.type;
    if (type == 'Episode' || type == 'Program' || type == 'Recording') {
      if (item.backdropImageTags.isNotEmpty) {
        return api.getBackdropImageUrl(
          item.id,
          maxWidth: maxWidth,
          tag: item.backdropImageTags.first,
        );
      }
      final parentId = item.parentBackdropItemId;
      final parentTags = item.parentBackdropImageTags;
      if (parentId != null && parentTags.isNotEmpty) {
        return api.getBackdropImageUrl(
          parentId,
          maxWidth: maxWidth,
          tag: parentTags.first,
        );
      }
    }
    if (item.primaryImageTag != null) {
      return api.getPrimaryImageUrl(
        item.id,
        maxWidth: maxWidth,
        maxHeight: maxHeight,
        tag: item.primaryImageTag,
      );
    }
    return null;
  }

  String? _subtitle(AggregatedItem item) {
    if (item.type == 'Audio') return item.albumArtist ?? item.album;
    return item.subtitle;
  }

  Widget _buildVoiceActivation(Color idleColor) {
    final hasFocus = _voiceFocus.hasFocus;
    final isListening = _voiceController.isListening;
    final isInitializing = _voiceController.isInitializing;
    final size = PlatformDetection.isTV ? 52.0 : 40.0;
    final backgroundColor = isListening
        ? const Color(0xFF8B1A1A)
        : (hasFocus ? AppColorScheme.buttonFocused : Colors.transparent);
    final iconColor = isListening
        ? AppColorScheme.onAccent
        : (hasFocus ? AppColorScheme.onButtonFocused : idleColor);

    Widget button = GestureDetector(
      onTap: isInitializing ? null : _toggleVoiceSearch,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: backgroundColor,
          shape: BoxShape.circle,
          boxShadow: isListening
              ? [
                  BoxShadow(
                    color: AppColorScheme.accent.withValues(alpha: 0.27),
                    blurRadius: 18,
                    spreadRadius: 2,
                  ),
                ]
              : null,
        ),
        child: Center(
          child: isInitializing
              ? SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    valueColor: AlwaysStoppedAnimation<Color>(iconColor),
                  ),
                )
              : Icon(
                  isListening ? Icons.mic : Icons.mic_none,
                  color: iconColor,
                  size: PlatformDetection.isTV ? 28 : 24,
                ),
        ),
      ),
    );

    // TV handles directional focus itself. Other layouts use normal traversal
    // and also take activation from a connected remote.
    return Focus(
      focusNode: _voiceFocus,
      onKeyEvent: _onVoiceKey,
      child: button,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // On TV the mic lives inside the field's focus scope, so the field should
    // not light up while the mic has focus.
    final searchHasFocus = PlatformDetection.isTV
        ? _searchFocus.hasFocus && !_voiceFocus.hasFocus
        : _searchInputFocus.hasFocus;
    final searchBorders = ThemeRegistry.active.borders;
    final searchHintColor = AppColorScheme.onSurface.withAlpha(128);
    final searchIconColor = searchHasFocus
        ? AppColorScheme.accent
        : AppColorScheme.onSurface.withValues(alpha: 0.7);
    // Big enough to read from the sofa: what is typed is the main thing here.
    final searchFontSize = PlatformDetection.isTV ? 30.0 : 20.0;
    final searchHeight = PlatformDetection.isTV ? 76.0 : 58.0;
    final searchIcon = Icon(
      Icons.search,
      color: searchIconColor,
      size: PlatformDetection.isTV ? 30 : 24,
    );
    final searchHint =
        widget.scopedLibraryId != null && widget.scopedLibraryId!.isNotEmpty
        ? l10n.searchThisLibrary
        : vjodText(
            context,
            fr: 'Film, série, acteur, chaîne…',
            en: 'Movie, series, actor, channel…',
            ru: 'Фильм, сериал, актёр, канал…',
            zh: '电影、剧集、演员、频道…',
          );
    OutlineInputBorder searchBorder(BorderSide side) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(searchHeight / 2),
      borderSide: side,
    );

    // Vertical focus order: search field, then the tabs pill when results exist.
    // Results themselves are a 2D grid handled by their own key handlers.
    _coordinator.entries = [
      RowFocusEntry.node(_fieldNode),
      if (_tabCount > 0) RowFocusEntry.node(_tabsFocusNode),
    ];

    final topbar =
        _userPreferences.get(UserPreferences.navbarPosition) ==
        NavbarPosition.top;

    final scaffold = Scaffold(
      backgroundColor: AppColorScheme.background,
      body: NavigationLayout(
        activeRoute: Destinations.search,
        showBackButton: true,
        pinTopToolbar: true,
        child: SafeArea(
          child: Column(
            children: [
              const SizedBox(height: 30),
              if (topbar || !PlatformDetection.isTV)
                const SizedBox(height: 50),
              Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: PlatformDetection.isTV ? 820 : 640,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: PlatformDetection.isTV
                        ? Focus(
                            focusNode: _searchFocus,
                            onKeyEvent: _onSearchKey,
                            child: SizedBox(
                              height: searchHeight,
                              child: CustomTVTextField(
                                key: _searchTvFieldKey,
                                controller: _searchController,
                                isFocused: searchHasFocus,
                                inputPurpose: InputPurpose.search,
                                suggestionsBuilder: _fetchKeyboardSuggestions,
                                recentSuggestions: _recentSearches,
                                preferSystemIme: _userPreferences.get(
                                  UserPreferences.preferSystemImeKeyboard,
                                ),
                                hint: searchHint,
                                textStyle: TextStyle(
                                  color: AppColorScheme.onSurface,
                                  fontSize: searchFontSize,
                                ),
                                hintStyle: TextStyle(
                                  color: searchHintColor,
                                  fontSize: searchFontSize,
                                ),
                                prefixIcon: searchIcon,
                                suffixIcon: PlatformDetection.isAppleTV
                                    ? null
                                    : _buildVoiceActivation(searchIconColor),
                                filled: true,
                                fillColor: AppColorScheme.surfaceVariant,
                                borderRadius: searchHeight / 2,
                                borderColor: searchBorders.chipBorder.color,
                                focusedBorderColor:
                                    searchBorders.focusBorder.color,
                                borderWidth: searchBorders.chipBorder.width,
                                focusedBorderWidth:
                                    searchBorders.focusBorder.width,
                                // Leaves room for the 52 px mic inside the
                                // 2 px focus border.
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 18,
                                  vertical: 4,
                                ),
                                popParentOnKeyboardClose: false,
                                onFieldSubmitted: _onSearchSubmitted,
                              ),
                            ),
                          )
                        : TextField(
                            controller: _searchController,
                            focusNode: _searchInputFocus,
                            autofocus: true,
                            onSubmitted: _onSearchSubmitted,
                            style: TextStyle(
                              color: AppColorScheme.onSurface,
                              fontSize: searchFontSize,
                            ),
                            decoration: InputDecoration(
                              hintText: searchHint,
                              hintStyle: TextStyle(color: searchHintColor),
                              filled: true,
                              fillColor: AppColorScheme.surfaceVariant,
                              enabledBorder: searchBorder(
                                searchBorders.chipBorder,
                              ),
                              focusedBorder: searchBorder(
                                searchBorders.focusBorder,
                              ),
                              border: searchBorder(searchBorders.chipBorder),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 16,
                              ),
                              prefixIcon: searchIcon,
                              prefixIconConstraints: const BoxConstraints(
                                minWidth: 48,
                                minHeight: 48,
                              ),
                              suffixIcon: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (_searchController.text.isNotEmpty)
                                    IconButton(
                                      icon: Icon(
                                        Icons.close,
                                        color: searchIconColor,
                                        size: 20,
                                      ),
                                      onPressed: _searchController.clear,
                                      visualDensity: VisualDensity.compact,
                                    ),
                                  _buildVoiceActivation(searchIconColor),
                                  const SizedBox(width: 6),
                                ],
                              ),
                            ),
                          ),
                  ),
                ),
              ),
              Expanded(child: _buildBody()),
            ],
          ),
        ),
      ),
    );

    return RequestInitialFocus(targetNode: _fieldNode, child: scaffold);
  }

  /// The sources that didn't answer this search, by the name people know.
  List<String> get _silentSources {
    final failed = _vm.failedSources;
    return [
      if (failed.contains(SearchSource.people))
        vjodText(context, fr: 'ton serveur', en: 'your server', ru: 'твой сервер', zh: '你的服务器'),
      // Turned off in the settings, nobody waits for it.
      if (failed.contains(SearchSource.seerr) &&
          _userPreferences.get(UserPreferences.seerrEnabled))
        'Seerr',
      if (failed.contains(SearchSource.iptv))
        (_vm.providerCatalog?.isMaTv ?? false)
            ? 'Ma TV'
            : vjodText(context, fr: 'l\'IPTV', en: 'IPTV', ru: 'IPTV', zh: 'IPTV'),
    ];
  }

  Widget _buildBody() {
    final nothing =
        _vm.results.isEmpty &&
        !_hasSeerr &&
        !_hasGames &&
        !_hasProvider &&
        !_hasChannels;
    switch (_vm.state) {
      case SearchState.idle:
        return _buildIdeas();
      case SearchState.loading || SearchState.ready
          when nothing &&
              (_vm.state == SearchState.loading || _vm.waiting):
        return const SkeletonLibraryGrid(
          aspectRatio: 2 / 3,
          itemCount: 18,
        );
      case SearchState.ready when nothing:
        final names = _silentSources;
        final several = names.length > 1;
        final silent = names.join(
          vjodText(context, fr: ' et ', en: ' and ', ru: ' и ', zh: '和'),
        );
        return Center(
          child: Text(
            names.isEmpty
                ? AppLocalizations.of(context).noResultsForQuery(_vm.query)
                : vjodText(
                    context,
                    fr: 'Rien trouvé, mais $silent ne répond${several ? 'ent' : ''} pas. Réessaie dans un instant.',
                    en: 'Nothing found, but $silent ${several ? 'aren\'t' : 'isn\'t'} answering. Try again in a moment.',
                    ru: 'Ничего не найдено, но $silent не отвеча${several ? 'ют' : 'ет'}. Попробуй чуть позже.',
                    zh: '没有找到，但 $silent 没有响应。请稍后再试。',
                  ),
            textAlign: TextAlign.center,
            style: TextStyle(
              color: AppColorScheme.onSurface.withAlpha(179),
              fontSize: 16,
            ),
          ),
        );
      case SearchState.loading || SearchState.ready:
        return _buildResults();
      case SearchState.error when !nothing:
        return _buildResults();
      case SearchState.error:
        final l10n = AppLocalizations.of(context);
        return Center(
          child: Text(
            l10n.searchFailedError(describeError(_vm.error!, l10n)),
            style: const TextStyle(color: Colors.redAccent),
          ),
        );
    }
  }

  /// VJOD 4.28: an empty search opens on ideas, the last searches and
  /// titles of the Home, one press away.
  Widget _buildIdeas() {
    final ideas = <String>[];
    final getIt = GetIt.instance;
    if (getIt.isRegistered<HomeViewModel>()) {
      const ids = {
        HomeViewModel.forYouRowId,
        HomeViewModel.top10MoviesRowId,
        HomeViewModel.top10SeriesRowId,
        HomeViewModel.frenchMoviesRowId,
      };
      final home = getIt<HomeViewModel>();
      for (final row in home.rows) {
        if (!ids.contains(row.id)) continue;
        for (final item in row.items.take(5)) {
          final name = item.name.trim();
          if (name.isNotEmpty && !ideas.contains(name)) ideas.add(name);
        }
      }
    }
    final recent = _recentSearches.take(8).toList();
    if (recent.isEmpty && ideas.isEmpty) return const SizedBox.shrink();
    Widget section(String title, List<String> words, IconData icon) => Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: TextStyle(color: AppColorScheme.onSurface, fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final w in words)
                ActionChip(
                  avatar: Icon(icon, size: 18),
                  label: Text(w),
                  onPressed: () => _onSearchSubmitted(w),
                ),
            ],
          ),
        ],
      ),
    );
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (recent.isNotEmpty) section('Tes dernières recherches', recent, Icons.history_rounded),
          if (ideas.isNotEmpty) section('Des idées', ideas.take(16).toList(), Icons.lightbulb_outline_rounded),
        ],
      ),
    );
  }

  int _currentTabItemCount() {
    if (_tabIsAll(_selectedTab)) return 0;
    if (_tabIsSeerr(_selectedTab)) return _vm.seerrResults.length;
    if (_tabIsGames(_selectedTab)) return _vm.gameResults.length;
    final gi = _groupIndex(_selectedTab);
    if (gi >= 0 && gi < _vm.results.length) {
      return _vm.results[gi].items.length;
    }
    return 0;
  }

  Widget _buildResults() {
    final tabCount = _tabCount;
    if (tabCount == 0) return const SizedBox.shrink();
    if (_selectedTab >= tabCount) _selectedTab = tabCount - 1;

    final l10n = AppLocalizations.of(context);
    final seerrLabel = GetIt.instance<SeerrPreferences>().labelOrDefault(
      l10n.seerr,
    );
    final totalCount =
        _vm.results.fold<int>(0, (s, g) => s + g.items.length) +
        (_hasSeerr ? _vm.seerrResults.length : 0) +
        _vm.gameResults.length +
        _vm.providerResults.length +
        _channelHits.length +
        _replayHits.length;
    // VJOD names the tabs the mock-up's way: "À demander · 5".
    final vjod =
        ThemeRegistry.active.id == ThemeRegistry.vjodId ||
        ThemeRegistry.active.id == ThemeRegistry.ecrinId;
    String tab(String label, int count) =>
        vjod ? '$label \u00b7 $count' : '$label: $count';
    final labels = <String>[
      if (_hasSeerr)
        tab(vjod ? l10n.vjodToRequest : seerrLabel, _vm.seerrResults.length),
      if (_hasGames) tab(l10n.games, _vm.gameResults.length),
      tab(l10n.all, totalCount),
      for (final group in _vm.results)
        tab(localizeSearchGroupTitle(group.title, l10n), group.items.length),
    ];

    final isMobile = PlatformDetection.useMobileUi;
    final horizontalPadding = isMobile ? 20.0 : 48.0;
    // Index of the tabs pill in the coordinator's entries (field is 0).
    const tabsIndex = 1;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_vm.failedSources.contains(SearchSource.server))
          Padding(
            padding: EdgeInsets.fromLTRB(
              horizontalPadding,
              12,
              horizontalPadding,
              0,
            ),
            child: Text(
              vjodText(
                context,
                fr: 'Ton serveur ne répond pas : il peut manquer des titres.',
                en: 'Your server isn\'t answering: some titles may be missing.',
                ru: 'Твой сервер не отвечает: некоторых фильмов может не быть.',
                zh: '你的服务器没有响应：可能缺少一些作品。',
              ),
              style: TextStyle(
                color: AppColorScheme.onSurface.withAlpha(179),
                fontSize: 14,
              ),
            ),
          ),
        Padding(
          padding: EdgeInsets.fromLTRB(
            horizontalPadding,
            12,
            horizontalPadding,
            4,
          ),
          child: SlidingPillTabs(
            labels: labels,
            selectedIndex: _selectedTab,
            onChanged: _selectTab,
            focusNode: _tabsFocusNode,
            onExitLeft: _tryFocusSidebar,
            onVerticalNavigation: (isUp) {
              if (_moveVertical(tabsIndex, isUp)) return true;
              if (!isUp) {
                _focusFirstResult();
                return true;
              }
              return false;
            },
          ),
        ),
        Expanded(
          child: _tabIsAll(_selectedTab)
              ? _buildAllRows(horizontalPadding)
              : _buildGrid(horizontalPadding),
        ),
      ],
    );
  }

  FocusNode _allCardNode(int row, int col) {
    final id = '${_allRowIds[row]}:$col';
    return _allRowNodes.putIfAbsent(
      id,
      () => FocusNode(debugLabel: 'search_all_$id'),
    );
  }

  GlobalKey _allRowKey(int row) =>
      _allRowKeys.putIfAbsent(_allRowIds[row], () => GlobalKey());

  void _focusAllCard(int row, int col, {bool changedRow = true}) {
    if (row >= _allRowIds.length) return;
    final node = _allCardNode(row, col);
    final rowKey = _allRowKey(row);
    if (node.context != null) {
      node.requestFocus();
      _ensureAllCardVisible(rowKey, node, changedRow: changedRow);
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (node.canRequestFocus) {
        node.requestFocus();
        _ensureAllCardVisible(rowKey, node, changedRow: changedRow);
      }
    });
  }

  // Bring the focused card into view horizontally within its row. Only nudge the
  // outer list vertically when the row actually changed. Scrolling vertically on
  // every left/right press is what makes the page bounce up and down.
  void _ensureAllCardVisible(
    GlobalKey rowKey,
    FocusNode node, {
    required bool changedRow,
  }) {
    final cardContext = node.context;
    if (cardContext != null) {
      _revealInNearestScrollable(cardContext, alignment: 0.5);
    }
    if (!changedRow) return;
    final rowContext = rowKey.currentContext;
    if (rowContext != null) {
      unawaited(
        Scrollable.ensureVisible(
          rowContext,
          alignment: 0.05,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        ),
      );
    }
  }

  // Reveal a widget inside its nearest scrollable only, leaving any enclosing
  // scrollable on the other axis alone. Scrollable.ensureVisible walks up every
  // ancestor viewport, so on the horizontal row it would also tug the vertical
  // list.
  void _revealInNearestScrollable(
    BuildContext context, {
    required double alignment,
  }) {
    final scrollable = Scrollable.maybeOf(context);
    final renderObject = context.findRenderObject();
    if (scrollable == null || renderObject == null) return;
    final position = scrollable.position;
    final target = RenderAbstractViewport.of(renderObject)
        .getOffsetToReveal(renderObject, alignment)
        .offset
        .clamp(position.minScrollExtent, position.maxScrollExtent);
    unawaited(
      position.animateTo(
        target,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      ),
    );
  }

  KeyEventResult _onAllCardKey(
    int row,
    int col,
    List<int> rowLens,
    KeyEvent event,
  ) {
    if (!event.isActionable) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key.isLeftKey) {
      if (col == 0) {
        if (event is KeyDownEvent) {
          return _tryFocusSidebar()
              ? KeyEventResult.handled
              : KeyEventResult.ignored;
        }
        return KeyEventResult.ignored;
      }
      _focusAllCard(row, col - 1, changedRow: false);
      return KeyEventResult.handled;
    }
    if (key.isRightKey) {
      if (col < rowLens[row] - 1) {
        _focusAllCard(row, col + 1, changedRow: false);
      }
      return KeyEventResult.handled;
    }
    if (key.isUpKey) {
      if (row == 0) {
        _tabsFocusNode.requestFocus();
      } else {
        _focusAllCard(row - 1, col.clamp(0, rowLens[row - 1] - 1));
      }
      return KeyEventResult.handled;
    }
    if (key.isDownKey) {
      if (row < rowLens.length - 1) {
        _focusAllCard(row + 1, col.clamp(0, rowLens[row + 1] - 1));
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Widget _buildAllRows(double horizontalPadding) {
    final prefs = _userPreferences;
    final focusColor = Color(prefs.get(UserPreferences.focusColor).colorValue);
    final cardFocusExpansion = prefs.get(UserPreferences.cardFocusExpansion);
    final l10n = AppLocalizations.of(context);

    final groups = _vm.results;

    final hasSeerr = _hasSeerr;
    final hasGames = _vm.gameResults.isNotEmpty;
    final hasProvider = _hasProvider;
    final channels = _channelHits;
    final replays = _replayHits;
    final ch = channels.isEmpty && replays.isEmpty ? 0 : 1;
    _allRowIds = [
      if (ch == 1) 'channels',
      for (final g in groups) g.itemTypes.first,
      if (hasProvider) 'provider',
      if (hasSeerr) 'seerr',
      if (hasGames) 'games',
    ];
    // Library groups come first, then the Seerr and Games rows when present.
    final rowLens = <int>[
      if (ch == 1) channels.length + replays.length,
      for (final g in groups) g.items.length,
      if (hasProvider) _vm.providerResults.length,
      if (hasSeerr) _vm.seerrResults.length,
      if (hasGames) _vm.gameResults.length,
    ];

    final rows = <Widget>[];
    if (ch == 1) {
      const cardWidth = 150.0;
      rows.add(
        LibraryRow(
          key: _allRowKey(0),
          title: replays.isEmpty
              ? vjodText(context, fr: 'Chaînes en direct', en: 'Live channels', ru: 'Каналы в эфире', zh: '直播频道')
              : channels.isEmpty
              ? 'Au replay'
              : 'Chaînes et replay',
          rowHeight: cardWidth / (16 / 9) + 56,
          children: [
            for (var c = 0; c < channels.length; c++)
              MediaCard(
                title: '${channels[c].number}  ${channels[c].name}',
                subtitle: channels[c].now?.title.isNotEmpty == true
                    ? vjodText(context, fr: 'En ce moment : ${channels[c].now!.title}', en: 'On now: ${channels[c].now!.title}', ru: 'Сейчас: ${channels[c].now!.title}', zh: '正在播放：${channels[c].now!.title}')
                    : vjodText(context, fr: 'Regarder en direct', en: 'Watch live', ru: 'Смотреть', zh: '观看直播'),
                imageUrl: channels[c].logo.isEmpty ? null : channels[c].logo,
                width: cardWidth,
                aspectRatio: 16 / 9,
                itemType: 'TvChannel',
                focusColor: focusColor,
                cardFocusExpansion: cardFocusExpansion,
                focusNode: _allCardNode(0, c),
                onKeyEvent: (node, event) => _onAllCardKey(0, c, rowLens, event),
                onTap: () => _openChannel(channels, c),
              ),
            for (var i = 0; i < replays.length; i++)
              MediaCard(
                title: replays[i].show,
                subtitle: ['Replay', replays[i].dayLabel].where((x) => x.isNotEmpty).join(' · '),
                imageUrl: replays[i].image.isEmpty ? null : replays[i].image,
                width: cardWidth,
                aspectRatio: 16 / 9,
                itemType: 'Episode',
                focusColor: focusColor,
                cardFocusExpansion: cardFocusExpansion,
                focusNode: _allCardNode(0, channels.length + i),
                onKeyEvent: (node, event) => _onAllCardKey(0, channels.length + i, rowLens, event),
                onTap: () => unawaited(showReplaySheet(context, replays[i])),
              ),
          ],
        ),
      );
    }
    for (var r = 0; r < groups.length; r++) {
      final group = groups[r];
      final ar = MediaCard.aspectRatioForType(group.items.first.type);
      final cardWidth = (ar == 2/3) ? 108.0 : 150.0;
      rows.add(
        LibraryRow(
          key: _allRowKey(r + ch),
          title: localizeSearchGroupTitle(group.title, l10n),
          rowHeight: cardWidth / ar + 56,
          children: [
            for (var c = 0; c < group.items.length; c++)
              _buildAllItemCard(
                r + ch,
                r,
                c,
                cardWidth,
                ar,
                rowLens,
                focusColor,
                cardFocusExpansion,
              ),
          ],
        ),
      );
    }
    if (hasProvider) {
      final providerRow = groups.length + ch;
      const cardWidth = 108.0;
      rows.add(
        LibraryRow(
          key: _allRowKey(providerRow),
          title: vjodText(
            context,
            fr: 'À regarder tout de suite (IPTV)',
            en: 'Watch right now (IPTV)',
            ru: 'Смотреть сразу (IPTV)',
            zh: '立即观看（IPTV）',
          ),
          rowHeight: cardWidth / (2 / 3) + 56,
          children: [
            for (var c = 0; c < _vm.providerResults.length; c++)
              _providerResultCard(
                index: c,
                width: cardWidth,
                focusColor: focusColor,
                cardFocusExpansion: cardFocusExpansion,
                focusNode: _allCardNode(providerRow, c),
                onNavKey: (node, event) =>
                    _onAllCardKey(providerRow, c, rowLens, event),
              ),
          ],
        ),
      );
    }
    if (hasSeerr) {
      final seerrRow = groups.length + ch + (hasProvider ? 1 : 0);
      final cardWidth = 108.0;
      final seerrLabel = GetIt.instance<SeerrPreferences>().labelOrDefault(
        l10n.seerr,
      );
      rows.add(
        LibraryRow(
          key: _allRowKey(seerrRow),
          // VJOD: what is neither on the server nor at the provider.
          title: _vjodNames ? l10n.vjodToRequest : seerrLabel,
          rowHeight: cardWidth / (2 / 3) + 56,
          children: [
            for (var c = 0; c < _vm.seerrResults.length; c++)
              _buildAllSeerrCard(
                seerrRow,
                c,
                cardWidth,
                rowLens,
                focusColor,
                cardFocusExpansion,
              ),
          ],
        ),
      );
    }
    if (hasGames) {
      final gamesRow =
          groups.length + ch + (hasProvider ? 1 : 0) + (hasSeerr ? 1 : 0);
      final cardWidth = 108.0;
      rows.add(
        LibraryRow(
          key: _allRowKey(gamesRow),
          title: l10n.games,
          rowHeight: cardWidth / (2 / 3) + 56,
          children: [
            for (var c = 0; c < _vm.gameResults.length; c++)
              _buildAllGameCard(
                gamesRow,
                c,
                cardWidth,
                rowLens,
                focusColor,
                cardFocusExpansion,
              ),
          ],
        ),
      );
    }

    return BottomNavPadded(
      fallback: 32,
      builder: (context, bottom) => ListView(
        controller: _resultsScrollController,
        padding: EdgeInsets.fromLTRB(horizontalPadding, 8, 0, bottom),
        children: rows,
      ),
    );
  }

  Widget _buildAllItemCard(
    int row,
    int groupIndex,
    int col,
    double cardWidth,
    double ar,
    List<int> rowLens,
    Color focusColor,
    bool cardFocusExpansion,
  ) {
    return _resultItemCard(
      item: _vm.results[groupIndex].items[col],
      width: cardWidth,
      ar: ar,
      focusColor: focusColor,
      cardFocusExpansion: cardFocusExpansion,
      focusNode: _allCardNode(row, col),
      onNavKey: (node, event) => _onAllCardKey(row, col, rowLens, event),
    );
  }

  Widget _buildAllSeerrCard(
    int row,
    int col,
    double cardWidth,
    List<int> rowLens,
    Color focusColor,
    bool cardFocusExpansion,
  ) {
    return _seerrResultCard(
      index: col,
      width: cardWidth,
      focusColor: focusColor,
      cardFocusExpansion: cardFocusExpansion,
      focusNode: _allCardNode(row, col),
      onNavKey: (node, event) => _onAllCardKey(row, col, rowLens, event),
    );
  }

  Widget _buildAllGameCard(
    int row,
    int col,
    double cardWidth,
    List<int> rowLens,
    Color focusColor,
    bool cardFocusExpansion,
  ) {
    return _gameResultCard(
      index: col,
      width: cardWidth,
      focusColor: focusColor,
      cardFocusExpansion: cardFocusExpansion,
      focusNode: _allCardNode(row, col),
      onNavKey: (node, event) => _onAllCardKey(row, col, rowLens, event),
    );
  }

  // Shared card body for a library result, used by both the grid and the
  // All-tab rows; only the width, focus node, and directional handler differ.
  Widget _resultItemCard({
    required AggregatedItem item,
    required double width,
    required double ar,
    required Color focusColor,
    required bool cardFocusExpansion,
    required FocusNode? focusNode,
    required KeyEventResult Function(FocusNode, KeyEvent)? onNavKey,
  }) {
    // The same stepped width library browse asks for at this card size, so a
    // poster seen there is the file already on disk here.
    final requestWidth = artworkRequestWidth(
      width,
      MediaQuery.devicePixelRatioOf(context),
      ArtworkShape.forAspectRatio(ar),
    );
    final serverName = _vm.serverNameFor(item);
    // A person's round portrait would clip the badge, so their server goes on
    // the line under the name instead.
    final serverOnSubtitle = serverName != null && item.type == 'Person';
    return MediaCard(
      title: item.name,
      subtitle: serverOnSubtitle ? serverName : _subtitle(item),
      imageUrl: _imageUrl(item, maxWidth: requestWidth),
      imageOverlays: [
        if (serverName != null && !serverOnSubtitle)
          Positioned(
            left: 6,
            right: 6,
            bottom: (item.playedPercentage ?? 0) > 0 ? 16 : 6,
            child: Align(
              alignment: Alignment.bottomLeft,
              child: _ServerBadge(name: serverName),
            ),
          ),
      ],
      width: width,
      aspectRatio: ar,
      isFavorite: item.isFavorite,
      isPlayed: item.isPlayed,
      unplayedCount: item.unplayedItemCount,
      playedPercentage: item.playedPercentage,
      itemType: item.type,
      // The server badge already holds that corner when several are searched.
      isProviderStream: serverName == null && item.isProviderStream,
      focusColor: focusColor,
      cardFocusExpansion: cardFocusExpansion,
      focusNode: focusNode,
      onKeyEvent: onNavKey == null
          ? null
          : (node, event) {
              if (event.isActionable && _isPlayKey(event.logicalKey)) {
                if (event is KeyDownEvent) {
                  context.push(
                    Destinations.item(
                      item.id,
                      serverId: item.serverId,
                      autoPlay: true,
                    ),
                  );
                }
                return KeyEventResult.handled;
              }
              return onNavKey(node, event);
            },
      onTap: () => context.push(
        Destinations.itemOrPhoto(
          item.id,
          serverId: item.serverId,
          type: item.type,
          channelId: item.channelId,
        ),
      ),
      onLongPress: () => showContextMenu(
        context,
        item,
        onChanged: () {
          if (mounted) setState(() {});
        },
      ),
    );
  }

  // Shared Seerr card body, used by both the grid and the All-tab rows.
  Widget _seerrResultCard({
    required int index,
    required double width,
    required Color focusColor,
    required bool cardFocusExpansion,
    required FocusNode? focusNode,
    required KeyEventResult Function(FocusNode, KeyEvent)? onNavKey,
  }) {
    final item = _vm.seerrResults[index];
    final year = item.releaseDate ?? item.firstAirDate;
    final yearStr = (year != null && year.length >= 4)
        ? year.substring(0, 4)
        : null;
    return MediaCard(
      title: item.displayTitle,
      subtitle: yearStr,
      imageUrl: item.posterPath != null
          ? '$_tmdbPosterBase${item.posterPath}'
          : null,
      width: width,
      aspectRatio: 2 / 3,
      itemType: item.mediaType == 'tv' ? 'Series' : 'Movie',
      focusColor: focusColor,
      cardFocusExpansion: cardFocusExpansion,
      focusNode: focusNode,
      onKeyEvent: onNavKey,
      onTap: () => switch (item.mediaType) {
        'person' => context.push(Destinations.seerrPerson(item.id.toString())),
        'collection' =>
          context.push(Destinations.seerrCollection(item.id.toString())),
        _ => context.push(
          Destinations.seerrMedia(
            item.id.toString(),
            mediaType: item.mediaType ?? 'movie',
          ),
        ),
      },
    );
  }

  Widget _buildGrid(double horizontalPadding) {
    final prefs = _userPreferences;
    final focusColor = Color(prefs.get(UserPreferences.focusColor).colorValue);
    final cardFocusExpansion = prefs.get(UserPreferences.cardFocusExpansion);
    final isSeerr = _tabIsSeerr(_selectedTab);
    final isGames = _tabIsGames(_selectedTab);
    final count = _currentTabItemCount();
    if (count == 0) return const SizedBox.shrink();

    final imageAspect = (isSeerr || isGames)
        ? 2 / 3
        : MediaCard.aspectRatioForType(
            _vm.results[_groupIndex(_selectedTab)].items.first.type,
          );

    return LayoutBuilder(
      builder: (context, constraints) {
        const spacing = 12.0;
        final targetWidth = (imageAspect == 2/3) ? 108.0 : 150.0;
        final available = constraints.maxWidth - horizontalPadding * 2;
        final columns = ((available + spacing) / (targetWidth + spacing))
            .floor()
            .clamp(3, 20);
        final cellWidth = (available - (columns - 1) * spacing) / columns;
        final imageHeight = cellWidth / imageAspect;
        final childAspectRatio = cellWidth / (imageHeight + 48);

        return GridView.builder(
          controller: _resultsScrollController,
          padding: EdgeInsets.fromLTRB(
            horizontalPadding,
            12,
            horizontalPadding,
            32,
          ),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: spacing,
            crossAxisSpacing: spacing,
            childAspectRatio: childAspectRatio,
          ),
          itemCount: count,
          itemBuilder: (context, index) => isSeerr
              ? _buildSeerrCell(
                  index,
                  columns,
                  count,
                  cellWidth,
                  focusColor,
                  cardFocusExpansion,
                )
              : isGames
              ? _buildGameCell(
                  index,
                  columns,
                  count,
                  cellWidth,
                  focusColor,
                  cardFocusExpansion,
                )
              : _buildItemCell(
                  index,
                  columns,
                  count,
                  cellWidth,
                  focusColor,
                  cardFocusExpansion,
                ),
        );
      },
    );
  }

  Widget _buildItemCell(
    int index,
    int columns,
    int count,
    double cellWidth,
    Color focusColor,
    bool cardFocusExpansion,
  ) {
    final item = _vm.results[_groupIndex(_selectedTab)].items[index];
    final ar = MediaCard.aspectRatioForType(item.type);
    return _resultItemCard(
      item: item,
      width: cellWidth,
      ar: ar,
      focusColor: focusColor,
      cardFocusExpansion: cardFocusExpansion,
      focusNode: getGridItemFocusNode(index),
      onNavKey: (node, event) => _onGridKey(
        index: index,
        columns: columns,
        count: count,
        event: event,
      ),
    );
  }

  Widget _buildSeerrCell(
    int index,
    int columns,
    int count,
    double cellWidth,
    Color focusColor,
    bool cardFocusExpansion,
  ) {
    return _seerrResultCard(
      index: index,
      width: cellWidth,
      focusColor: focusColor,
      cardFocusExpansion: cardFocusExpansion,
      focusNode: getGridItemFocusNode(index),
      onNavKey: (node, event) => _onGridKey(
        index: index,
        columns: columns,
        count: count,
        event: event,
      ),
    );
  }

  // A film or series read straight from the IPTV provider: a film plays at
  // once, a series opens its seasons.
  Widget _providerResultCard({
    required int index,
    required double width,
    required Color focusColor,
    required bool cardFocusExpansion,
    required FocusNode? focusNode,
    required KeyEventResult Function(FocusNode, KeyEvent)? onNavKey,
  }) {
    final title = _vm.providerResults[index];
    final isSeries = title.kind == XtreamKind.series;
    return MediaCard(
      title: title.name,
      subtitle: [
        isSeries ? 'Série' : 'Film',
        if (title.tag.isNotEmpty) languageName(title.tag),
      ].join(' · '),
      imageUrl: title.poster.isEmpty ? null : title.poster,
      width: width,
      aspectRatio: 2 / 3,
      itemType: isSeries ? 'Series' : 'Movie',
      isProviderStream: true,
      focusColor: focusColor,
      cardFocusExpansion: cardFocusExpansion,
      focusNode: focusNode,
      onKeyEvent: onNavKey,
      onTap: () => _openProviderTitle(title),
    );
  }

  /// Plays the channel in Ma TV's player, the other channels found to zap
  /// through.
  void _openChannel(List<MaTvChannel> found, int index, {String category = 'search'}) {
    unawaited(Navigator.of(context, rootNavigator: true).push<void>(
      maTvRoute(
        (_) => MaTvPlayerScreen(
          channels: found,
          startIndex: index,
          categoryId: category,
          categoryLabel: category == 'search'
              ? vjodText(context, fr: 'Recherche', en: 'Search', ru: 'Поиск', zh: '搜索')
              : '',
        ),
      ),
    ));
  }

  void _openProviderTitle(XtreamTitle title) {
    // La même fiche que les titres du serveur, « Regarder » en tête.
    if (openProviderFiche(
      context,
      series: title.kind == XtreamKind.series,
      tmdbId: title.tmdbId,
      title: title.name,
    )) {
      return;
    }
    final catalog = _vm.providerCatalog;
    if (catalog == null) {
      sayMaTvSilent(context);
      return;
    }
    if (title.kind == XtreamKind.series) {
      context.push(
        Destinations.providerSeries(
          id: title.id,
          name: title.name,
          poster: title.poster,
          tmdb: title.tmdbId,
        ),
      );
    } else {
      context.push(
        Destinations.providerPlayer(
          url: catalog.movieUrl(title),
          title: providerPlayerTitle(title),
          watch: IptvWatch.movie(title),
        ),
      );
    }
  }

  // Shared game card body, used by both the grid and the All-tab rows.
  Widget _gameResultCard({
    required int index,
    required double width,
    required Color focusColor,
    required bool cardFocusExpansion,
    required FocusNode? focusNode,
    required KeyEventResult Function(FocusNode, KeyEvent)? onNavKey,
  }) {
    final result = _vm.gameResults[index];
    final game = result.game;
    return MediaCard(
      title: gameDisplayTitle(game.title, game.fileName),
      subtitle: result.systemName.isEmpty ? game.system : result.systemName,
      imageUrl: gameThumbUrl(result.libraryId, game.id),
      width: width,
      aspectRatio: 2 / 3,
      itemType: 'Game',
      focusColor: focusColor,
      cardFocusExpansion: cardFocusExpansion,
      focusNode: focusNode,
      onKeyEvent: onNavKey,
      onTap: () => context.push(
        Destinations.gameDetailOf(result.libraryId, game.id),
      ),
    );
  }

  Widget _buildGameCell(
    int index,
    int columns,
    int count,
    double cellWidth,
    Color focusColor,
    bool cardFocusExpansion,
  ) {
    return _gameResultCard(
      index: index,
      width: cellWidth,
      focusColor: focusColor,
      cardFocusExpansion: cardFocusExpansion,
      focusNode: getGridItemFocusNode(index),
      onNavKey: (node, event) => _onGridKey(
        index: index,
        columns: columns,
        count: count,
        event: event,
      ),
    );
  }
}

class _ServerBadge extends StatelessWidget {
  const _ServerBadge({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    context.dependOnInheritedWidgetOfExactType<AppThemeScope>();
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColorScheme.scrim.withValues(alpha: 0.75),
        borderRadius: AppRadius.circular(4),
        boxShadow: kMediaBadgeShadow,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: AppColorScheme.onBadge,
            fontSize: 10,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
