// Films and Séries, as the whole catalogue: VJOD's tabs used to open the
// server's libraries only, and people took them for everything there is.
// Now they show what is popular, each poster saying how to watch it (on the
// server, at once from the IPTV provider, or to ask for), with a filter on
// top. « Sur le serveur » lists the server's whole library, with its sorting.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:server_core/server_core.dart' show MediaServerClient;

import '../../../data/models/aggregated_item.dart';
import '../../../data/repositories/seerr_repository.dart';
import '../../../data/services/seerr/seerr_api_models.dart';
import '../../../data/services/seerr/for_you_service.dart';
import '../../../data/services/vjod/catalogue_availability.dart';
import '../../../data/services/vjod/direct_hub.dart';
import '../../../data/services/vjod/ma_tv.dart';
import '../../../data/services/vjod/ma_tv_replay.dart';
import '../../../data/services/vjod/server_library.dart';
import '../../../data/services/vjod/simple_mode.dart';
import '../../../data/services/vjod/xtream_catalog.dart' show XtreamCatalog;
import '../../../l10n/app_localizations.dart';
import '../../../preference/preference_constants.dart';
import '../../../preference/user_preferences.dart';
import '../../../util/device_performance.dart';
import '../../../util/platform_detection.dart';
import '../../../util/vjod_text.dart';
import '../../../util/while_seen.dart';
import '../../navigation/destinations.dart';
import '../../widgets/navigation_layout.dart';
import '../../widgets/vjod/provider_play.dart';
import '../../widgets/vjod/vjod_action_sheet.dart';
import '../../widgets/vjod/vjod_shelf.dart';
import '../../widgets/vjod/vjod_sources_panel.dart' show VjodFicheGlow;
import '../../widgets/vjod/vjod_card_lines.dart';
import '../../widgets/vjod/vjod_empty.dart';
import '../../widgets/vjod/vjod_retry.dart';
import '../../widgets/vjod/vjod_wide_card.dart';
import '../../widgets/vjod/vjod_widgets.dart';
import '../vjod_tv/ma_tv_player_screen.dart';
import '../vjod_tv/ma_tv_replay_screen.dart' show playReplay;
import '../vjod_tv/ma_tv_widgets.dart' show maTvRoute;
import '../../navigation/tab_scroll_memory.dart';
import '../../widgets/vjod/vjod_source_color.dart';

const _tmdbPoster = 'https://image.tmdb.org/t/p/w342';

/// Les filtres en vue : Tout, Sur le serveur, IPTV, et celui choisi dans
/// « Plus ».
List<int> cataloguePills(int selected) => [0, 1, 2, if (selected > 2) selected];

class CatalogueScreen extends StatefulWidget {
  final bool isTv;

  /// The server's library behind « Toute ma bibliothèque » (null without one).
  final String? libraryRoute;

  const CatalogueScreen({super.key, required this.isTv, this.libraryRoute});

  @override
  State<CatalogueScreen> createState() => _CatalogueScreenState();
}

class _CatalogueScreenState extends State<CatalogueScreen> {
  late final ScrollController _tabScroll = TabScrollMemory.controller(widget.isTv ? 'series' : 'films');
  final _items = <SeerrDiscoverItem>[];
  final _seen = <int>{};
  int _nextPage = 1;
  bool _loading = false;
  bool _failed = false;

  /// « Voir plus » didn't answer: what is on screen stays, and it says so.
  bool _moreFailed = false;
  final _moreRetryFocus = FocusNode(debugLabel: 'catalogue_more_retry');
  bool _end = false;
  int _filter = 0;

  /// VJOD 5.33 : Films et Séries rangés pareil, avec deux filtres de plus.
  /// Shown: Tout, Sur le serveur, IPTV, Télé et replay, Bientôt, À demander.
  static const _serverFilter = 1;
  static const _tvFilter = 3;
  static const _soonFilter = 4;
  static const _askFilter = 5;

  /// What [catalogueFilterKeeps] understands (0 all, 1 server, 2 IPTV,
  /// 3 to ask for); the two new filters draw their own content.
  int get _logicFilter => switch (_filter) {
    _tvFilter || _soonFilter => 0,
    5 => 3,
    _ => _filter,
  };

  // « Télé et replay »: what passes now or next on the general channels and
  // the replay, films in Films, episodes in Séries.
  List<MaTvChannel> _tvNow = const [];
  List<MaTvChannel> _tvNext = const [];
  List<ReplayItem>? _tvReplay;
  Map<String, String> _tvReplayNames = const {};
  bool _tvBusy = false;

  /// [_tvBusy], and the page says so.
  bool _tvLoading = false;

  /// Ma TV left something unanswered, asked again as the filter is picked.
  bool _tvFailed = false;

  /// This device has no address for Ma TV: none in this house, or not known
  /// yet, right after a sign-in.
  bool _tvUnset = false;

  /// A quiet reading would have moved « Tout »: left out until a filter is
  /// picked.
  bool _tvHeld = false;

  // « Bientôt »: what comes out, the Bientôt tab's calendar for this kind.
  List<SeerrDiscoverItem>? _upcoming;
  bool _upcomingLoading = false;
  bool _upcomingFailed = false;

  // « Sur le serveur » : toute la bibliothèque, et non les seuls titres
  // populaires déjà chargés.
  List<AggregatedItem>? _library;
  int _libraryTotal = 0;
  int? _libraryNext;

  /// Combien de titres du serveur ont été lus, et combien le contrôle parental
  /// en cache.
  int _libraryRead = 0;
  int _libraryHidden = 0;
  ServerLibrarySort _librarySort = ServerLibrarySort.recent;
  bool _libraryFailed = false;

  /// La lecture en cours, ou ratée, est celle de la suite.
  bool _libraryMore = false;
  bool _libraryLoading = false;

  /// La dernière lecture demandée : une réponse plus ancienne est jetée.
  int _libraryAsk = 0;

  // A weak device (old Fire TV) loads one page at a time: fewer posters to
  // fetch and decode at once.
  static bool get _light =>
      GetIt.instance<UserPreferences>().resolveInterfaceTier() == DevicePerformanceTier.reduced;
  static int get _firstPages => _light ? 1 : 3;
  static int get _morePages => _light ? 1 : 2;

  // Ma TV answers « also in IPTV » a row of posters at a time. Redrawing the
  // whole page for each answer made weak devices stutter while it loaded, so
  // the answers are gathered and the page redrawn once a second at most.
  Timer? _iptvRedraw;

  void _onIptvAnswers() {
    _iptvRedraw ??= Timer(const Duration(milliseconds: 900), () {
      _iptvRedraw = null;
      if (mounted) _regroup();
    });
  }

  // Une sélection par film, et non par place : quand Ma TV répond, un film
  // change de rangée et la télécommande doit rester sur lui, pas sur celui
  // qui prend sa place.
  // Le numéro TMDB, ou l'identifiant du serveur pour sa bibliothèque.
  final Map<Object, FocusNode> _posters = {};

  FocusNode _posterNode(Object id) =>
      _posters[id] ??= FocusNode(debugLabel: 'affiche $id');

  void _regroup() {
    final held = [for (final n in _posters.values) if (n.hasFocus) n].firstOrNull;
    final place = held?.rect.center;
    setState(() {});
    if (held == null || place == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      bool built(FocusNode n) => n.context?.mounted ?? false;
      var kept = held;
      if (!built(held)) {
        // Partie trop loin pour exister : l'affiche qui a pris sa place.
        final near = _posters.values.where(built).toList();
        if (near.isEmpty) return;
        double far(FocusNode n) => (n.rect.center - place).distanceSquared;
        kept = near.reduce((a, b) => far(b) < far(a) ? b : a);
      }
      final at = kept.context!;
      if (!kept.hasFocus) kept.requestFocus();
      for (final policy in const [
        ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      ]) {
        unawaited(Scrollable.ensureVisible(at, alignmentPolicy: policy));
      }
    });
  }

  /// What is on television changes while the page is open, and under the film
  /// started from it.
  final _whileSeen = WhileSeen();

  @override
  void initState() {
    super.initState();
    XtreamCatalog.loaded.addListener(_onIptvAnswers);
    ForYouService.instance.requestedChanges.addListener(_regroup);
    unawaited(_load(_firstPages));
    unawaited(_loadTv());
    _whileSeen.every(const Duration(minutes: 4), _refreshTv);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _whileSeen.follow(context);
  }

  void _refreshTv() {
    if (vjodSimpleMode() || (_tvUnset && !MaTvClient().isConfigured)) return;
    if (_onCard<VjodRetry>()) return;
    if (_filter == 0 || _filter == _tvFilter) unawaited(_loadTv(again: true));
  }

  /// The remote is on a [T] of this page: a « Télé et replay » card, or a
  /// « Réessayer ».
  bool _onCard<T extends Widget>() {
    final place = FocusManager.instance.primaryFocus?.context;
    return place != null &&
        place.findAncestorWidgetOfExactType<T>() != null &&
        place.findAncestorStateOfType<_CatalogueScreenState>() == this;
  }

  // VJOD 5.40 : un vrai tri film / série / sport, pas seulement le genre
  // du serveur (les matchs longs passaient pour des films).
  DirectKind get _kind => widget.isTv ? DirectKind.series : DirectKind.film;

  /// [again] reads anew what is already there, without a word on screen and
  /// without moving a thing under the remote.
  Future<void> _loadTv({bool again = false}) async {
    if (!again && _tvReplay != null && !_tvFailed && !_tvHeld) return;
    if (!again) {
      _tvLoading = true;
      if (_tvFailed) setState(() => _tvFailed = _tvUnset = false);
    }
    if (_tvBusy) return;
    _tvBusy = true;
    final client = MaTvClient();
    try {
      if (!await ensureMaTvConfigured()) {
        if (mounted) setState(() => _tvFailed = _tvUnset = true);
        return;
      }
      _tvUnset = false;
      final kids = GetIt.instance<UserPreferences>().get(UserPreferences.kidsModeEnabled);
      final page = await MaTvReplay().page(kids: kids);
      final seen = <String>{};
      final replay = <ReplayItem>[
        if (page != null)
          for (final e in [...page.hero, for (final r in page.rows) ...r.items])
            if (directReplayKind(e) == _kind && seen.add(e.id)) e,
      ];
      final cats = await client.categories();
      final themes = directThemes(cats ?? const [], hasFavorites: false, hasRecent: false);
      final chans = themes.isEmpty ? null : await client.channels(themes.first.id);
      final now = DateTime.now();
      final live = [
        for (final c in directNowRow(chans ?? const [], now, limit: 200))
          if (directLiveKind(c.now!, c.name) == _kind) c,
      ];
      final next = [
        for (final c in directNextRow(chans ?? const [], now, limit: 200))
          if (directLiveKind(c.next!, c.name) == _kind) c,
      ];
      if (!mounted) return;
      final had = _tvNow.isNotEmpty || _tvNext.isNotEmpty || (_tvReplay ?? const []).isNotEmpty;
      final has = live.isNotEmpty || next.isNotEmpty || replay.isNotEmpty;
      // « Tout » : the row neither comes nor goes above the poster being
      // looked at.
      _tvHeld = again && !_tvLoading && _filter == 0 && had != has;
      if (_tvHeld) return;
      final inUse = again && _onCard<VjodWideCard>();
      // Null is Ma TV not answering, not an evening with nothing on.
      final failed = page == null || cats == null || (themes.isNotEmpty && chans == null);
      setState(() {
        // A quiet reading that fails takes nothing away: nothing to say.
        if (_tvLoading || !failed) _tvFailed = failed;
        if (inUse) {
          final fresh = {for (final c in chans ?? const <MaTvChannel>[]) c.id: c};
          _tvNow = [for (final c in _tvNow) fresh[c.id] ?? c];
          _tvNext = [for (final c in _tvNext) fresh[c.id] ?? c];
          return;
        }
        if (page != null) {
          _tvReplay = replay.take(30).toList();
          _tvReplayNames = {for (final c in page.channels) c.chan: c.name};
        }
        if (chans != null) {
          _tvNow = live.take(12).toList();
          _tvNext = next.take(12).toList();
        }
      });
    } catch (e) {
      debugPrint('[Catalogue] Télé et replay : $e');
      if (mounted && _tvLoading) setState(() => _tvFailed = true);
    } finally {
      _tvBusy = _tvLoading = false;
    }
  }

  Future<void> _loadUpcoming() async {
    if (_upcomingLoading || (_upcoming != null && !_upcomingFailed)) return;
    _upcomingLoading = true;
    if (_upcomingFailed) setState(() => _upcomingFailed = false);
    try {
      final repo = await GetIt.instance.getAsync<SeerrRepository>();
      await repo.ensureInitialized();
      if (!repo.isAvailable) throw StateError('Seerr unavailable');
      final pages = await Future.wait([
        for (var p = 1; p <= 2; p++)
          (widget.isTv ? repo.getUpcomingTv(page: p) : repo.getUpcomingMovies(page: p))
              .then<SeerrDiscoverPage?>((page) => page, onError: (Object _) => null),
      ]);
      if (pages.every((page) => page == null)) throw StateError('Seerr unavailable');
      final seen = <int>{};
      final list = [
        for (final page in pages)
          for (final item in page?.results ?? const <SeerrDiscoverItem>[])
            if (!item.adult && seen.add(item.id)) item,
      ];
      if (mounted) {
        setState(() {
          _upcoming = list;
          _upcomingFailed = pages.contains(null);
        });
      }
    } catch (e) {
      debugPrint('[Catalogue] Bientôt : $e');
      if (mounted) setState(() => _upcomingFailed = true);
    } finally {
      _upcomingLoading = false;
    }
  }

  /// Lit la bibliothèque du serveur depuis le début, ou sa suite ([more]). Ce
  /// qui est à l'écran y reste tant que la réponse n'est pas là.
  Future<void> _loadLibrary({bool more = false}) async {
    final start = more ? _libraryNext : 0;
    if (start == null || (more && _libraryLoading)) return;
    final ask = ++_libraryAsk;
    setState(() {
      _libraryLoading = true;
      _libraryMore = more;
      _libraryFailed = false;
    });
    try {
      final page = await ServerLibrary.current().page(
        series: widget.isTv,
        sort: _librarySort,
        start: start,
        // Une relecture garde la longueur de la liste : on ne remonte pas.
        count: more ? ServerLibrary.pageSize : math.max(ServerLibrary.pageSize, _libraryRead),
      );
      if (!mounted || ask != _libraryAsk) return;
      setState(() {
        final had = more ? _library ?? const <AggregatedItem>[] : const <AggregatedItem>[];
        final seen = {for (final item in had) item.id};
        _library = [...had, for (final item in page.items) if (seen.add(item.id)) item];
        _libraryHidden = page.hidden + (more ? _libraryHidden : 0);
        _libraryTotal = page.total - _libraryHidden;
        _libraryNext = page.next;
        _libraryRead = page.next ?? page.total;
        _libraryLoading = false;
      });
      _regroup();
    } catch (e) {
      debugPrint('[Catalogue] Bibliothèque du serveur : $e');
      if (!mounted || ask != _libraryAsk) return;
      setState(() {
        _libraryLoading = false;
        _libraryFailed = true;
      });
    }
  }

  void _sortLibrary(ServerLibrarySort sort) {
    if (sort == _librarySort) return;
    setState(() {
      _librarySort = sort;
      // L'ancien ordre sous le nouveau tri tromperait.
      _library = null;
      _libraryNext = null;
      _libraryRead = 0;
    });
    unawaited(_loadLibrary());
  }

  void _openLibraryItem(AggregatedItem item) {
    context.push(
      Destinations.item(item.id, serverId: item.serverId.isEmpty ? null : item.serverId),
    );
  }

  void _pickFilter(int i) {
    final again = i == _filter;
    // Une autre liste commence par le haut : une affiche à moitié défilée sous
    // les filtres attirerait la télécommande.
    if (!again) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _tabScroll.hasClients) _tabScroll.jumpTo(0);
      });
    }
    setState(() {
      _filter = i;
      // Reprise en haut : une page suffit, pas toute la longueur déjà lue. La
      // liste gardée s'y tient aussi, pour ne pas raccourcir sous les yeux.
      if (!again) {
        _libraryRead = 0;
        _library = _library?.take(ServerLibrary.pageSize).toList();
      }
    });
    if (i == _serverFilter && (!again || _libraryFailed)) unawaited(_loadLibrary());
    if (i == _tvFilter || i == 0) unawaited(_loadTv());
    if (i == _soonFilter) unawaited(_loadUpcoming());
    if (_failed) _retry();
  }

  Future<void> _playChannel(List<MaTvChannel> list, int index) async {
    await Navigator.of(context, rootNavigator: true).push(
      maTvRoute<void>(
        (_) => MaTvPlayerScreen(channels: list, startIndex: index, categoryId: 'all', categoryLabel: ''),
      ),
    );
  }

  /// The « Télé et replay » cards: on now, next, then the replay.
  List<Widget> _tvCards(double s, double w) {
    final now = DateTime.now();
    final hm = DateFormat.Hm();
    // Two hours later, back from a film, what was on is over: the card then
    // says what follows, or only which channel it opens.
    Widget channel(List<MaTvChannel> list, int i, {bool upNext = false}) {
      final c = list[i];
      final soon = upNext && (c.next?.start.isAfter(now) ?? false) ? c.next : null;
      final on = soon == null ? c.programAt(now) : null;
      final p = soon ?? on;
      final image = p?.image ?? '';
      return VjodWideCard(
        width: w,
        scale: s,
        image: image.isNotEmpty ? image : null,
        logo: c.logo,
        fallback: p?.title ?? c.name,
        corner: '${c.number} · ${c.name}',
        live: on != null,
        progress: on == null ? null : directProgress(on, now),
        status: soon != null
            ? 'À ${hm.format(soon.start)} sur ${c.name}'
            : on != null
            ? 'En ce moment sur ${c.name}'
            : 'En direct sur ${c.name}',
        statusColor: soon != null ? AppColorScheme.statusRequested : const Color(0xFFFF5A5F),
        title: p?.title ?? c.name,
        onTap: () => unawaited(_playChannel(list, i)),
      );
    }

    return [
      for (var i = 0; i < _tvNow.length; i++) channel(_tvNow, i),
      for (var i = 0; i < _tvNext.length; i++) channel(_tvNext, i, upNext: true),
      for (final e in _tvReplay ?? const <ReplayItem>[])
        VjodWideCard(
          width: w,
          scale: s,
          image: e.image.isNotEmpty ? e.image : null,
          fallback: e.show,
          corner: 'REPLAY · ${_tvReplayNames[e.chan] ?? e.chan}',
          status: e.dayLabel.isEmpty ? 'Replay' : 'Replay · ${e.dayLabel}',
          statusColor: AppColorScheme.statusAvailable,
          title: widget.isTv && e.title.isNotEmpty && e.title != e.show ? '${e.show} · ${e.title}' : e.show,
          onTap: () => unawaited(playReplay(context, e)),
        ),
    ];
  }

  @override
  void dispose() {
    _whileSeen.dispose();
    _moreRetryFocus.dispose();
    _tabScroll.dispose();
    for (final n in _posters.values) {
      n.dispose();
    }
    XtreamCatalog.loaded.removeListener(_onIptvAnswers);
    ForYouService.instance.requestedChanges.removeListener(_regroup);
    _iptvRedraw?.cancel();
    super.dispose();
  }

  void _retry() {
    setState(() => _failed = false);
    unawaited(_load(_firstPages));
  }

  /// The « Voir plus » or « Réessayer » pressed goes while it loads, and the
  /// focus goes back to a card. On a failure it comes to « Réessayer »,
  /// unless the viewer has moved on.
  Future<void> _loadMore() async {
    if (_loading) return;
    final loading = _load(_morePages);
    if (!PlatformDetection.isTV) return loading;
    await WidgetsBinding.instance.endOfFrame;
    final left = FocusManager.instance.primaryFocus;
    await loading;
    if (!mounted || !_moreFailed) return;
    await WidgetsBinding.instance.endOfFrame;
    if (mounted && identical(FocusManager.instance.primaryFocus, left)) {
      _moreRetryFocus.requestFocus();
    }
  }

  Future<void> _load(int pages) async {
    if (_loading || _end) return;
    setState(() {
      _loading = true;
      _moreFailed = false;
    });
    try {
      final repo = await GetIt.instance.getAsync<SeerrRepository>();
      await repo.ensureInitialized();
      if (!repo.isAvailable) throw StateError('Seerr unavailable');
      final from = _nextPage;
      final results = await Future.wait([
        for (var p = from; p < from + pages; p++)
          widget.isTv ? repo.discoverTv(page: p) : repo.discoverMovies(page: p),
      ]);
      if (!mounted) return;
      var added = 0;
      for (final page in results) {
        for (final item in page.results) {
          if (item.adult || item.isBlacklisted || !_seen.add(item.id)) continue;
          _items.add(item);
          added++;
        }
      }
      _nextPage = from + pages;
      _end = added == 0;
      _loading = false;
      _regroup();
    } catch (e) {
      debugPrint('[Catalogue] Failed to load: $e');
      if (mounted) {
        setState(() {
          _loading = false;
          _failed = _items.isEmpty;
          _moreFailed = !_failed;
        });
      }
    }
  }

  String get _mediaType => widget.isTv ? 'tv' : 'movie';

  CatalogueAvailability _availabilityOf(SeerrDiscoverItem item) => catalogueAvailability(
    seerrStatus: ForYouService.instance.shownStatus(
      item.mediaInfo?.status,
      _mediaType,
      item.id,
    ),
    hasIptv: providerCopyNow(series: widget.isTv, tmdbId: '${item.id}') != null,
    // La liste, chargée avant, ignore encore ce qui vient d'être demandé.
    askedHere: ForYouService.instance.isRequested(_mediaType, item.id),
  );

  /// Simple mode: « Regarder » on an IPTV film plays it at once; anything
  /// else opens the title's page, where the one big button waits.
  void _tap(SeerrDiscoverItem item, CatalogueAvailability a) {
    // Serveur injoignable : la fiche ne s'ouvrirait pas, le film Ma TV se
    // lance directement.
    if ((vjodSimpleMode() || !providerFichesReachable()) &&
        a == CatalogueAvailability.iptv &&
        playProviderCopy(context, series: widget.isTv, tmdbId: '${item.id}')) {
      return;
    }
    _open(item);
  }

  String _sortName(ServerLibrarySort sort) => switch (sort) {
    ServerLibrarySort.recent => vjodText(context, fr: 'Ajouts récents', en: 'Recently added', ru: 'Недавние', zh: '最近添加'),
    ServerLibrarySort.name => vjodText(context, fr: 'De A à Z', en: 'A to Z', ru: 'По алфавиту', zh: '按名称'),
    ServerLibrarySort.rating => vjodText(context, fr: 'Mieux notés', en: 'Top rated', ru: 'По оценке', zh: '评分最高'),
    ServerLibrarySort.year => vjodText(context, fr: 'Par année', en: 'By year', ru: 'По году', zh: '按年份'),
  };

  String get _sortWord => vjodText(context, fr: 'Trier', en: 'Sort', ru: 'Сортировка', zh: '排序');

  Future<void> _pickSort() async {
    final picked = await showVjodActionSheet(
      context,
      title: _sortWord,
      current: _librarySort.name,
      actions: [
        for (final sort in ServerLibrarySort.values)
          VjodSheetAction(
            sort.name,
            sort == _librarySort ? Icons.check_rounded : Icons.sort_rounded,
            _sortName(sort),
          ),
      ],
    );
    if (!mounted || picked == null) return;
    _sortLibrary(ServerLibrarySort.values.byName(picked));
  }

  /// « Plus » : les filtres qu'on ne voit pas et la bibliothèque entière.
  Future<void> _more(List<String> names, String wholeLibrary) async {
    final library = widget.libraryRoute;
    final picked = await showVjodActionSheet(
      context,
      title: AppLocalizations.of(context).more,
      actions: [
        VjodSheetAction('$_tvFilter', Icons.live_tv_rounded, names[_tvFilter]),
        VjodSheetAction('$_soonFilter', Icons.calendar_month_outlined, names[_soonFilter]),
        VjodSheetAction('$_askFilter', Icons.add_rounded, names[_askFilter]),
        if (library != null) VjodSheetAction('library', Icons.video_library_outlined, wholeLibrary),
      ],
    );
    if (!mounted || picked == null) return;
    if (picked == 'library' && library != null) {
      unawaited(context.push(library));
      return;
    }
    final filter = int.tryParse(picked);
    if (filter != null) _pickFilter(filter);
  }

  /// D'où vient un titre, quand la liste mélange tout (« Bientôt »).
  (String, Color) _labelOf(AppLocalizations l10n, String onServer, CatalogueAvailability a) => switch (a) {
    CatalogueAvailability.server => (onServer, AppColorScheme.statusAvailable),
    CatalogueAvailability.iptv => ('IPTV', vjodIptvColor),
    CatalogueAvailability.requested => (l10n.seerrTagRequested, AppColorScheme.statusRequested),
    CatalogueAvailability.toRequest => (l10n.vjodToRequest, AppColorScheme.accent),
  };

  String _detailOf(SeerrDiscoverItem item, String locale) {
    final date = item.releaseDate ?? item.firstAirDate ?? '';
    return _noteAndYear(item.voteAverage, date.length >= 4 ? date.substring(0, 4) : null, locale);
  }

  /// « ★ 8,1 · 2024 ».
  String _noteAndYear(double? note, String? year, String locale) => [
    if (note != null && note > 0)
      '★ ${note.toStringAsFixed(1).replaceAll('.', locale.startsWith('fr') ? ',' : '.')}',
    ?year,
  ].join(' · ');

  void _open(SeerrDiscoverItem item) {
    context.push(
      Destinations.seerrMedia(
        '${item.id}',
        mediaType: _mediaType,
        title: item.title ?? item.name,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColorScheme.background,
      body: NavigationLayout(
        activeRoute: Destinations.catalogue,
        child: Stack(
          fit: StackFit.expand,
          children: [
            VjodFicheGlow(series: widget.isTv),
            LayoutBuilder(builder: _buildBody),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context, BoxConstraints box) {
    final l10n = AppLocalizations.of(context);
    final prefs = GetIt.instance<UserPreferences>();
    final isMobile = PlatformDetection.useMobileUi;
    final width = MediaQuery.sizeOf(context).width;
    final s = isMobile ? 0.8 : (width / 1280).clamp(0.6, 1.2);
    final navbarIsTop = prefs.get(UserPreferences.navbarPosition) == NavbarPosition.top;
    final navbarHeight = navbarIsTop
        ? (PlatformDetection.isTV ? 95.0 : (isMobile ? 60.0 : 80.0))
        : 0.0;
    final left = isMobile ? 16.0 : 64 * s;
    final top = MediaQuery.paddingOf(context).top + navbarHeight + 12;

    final onServer = vjodText(context, fr: 'Sur le serveur', en: 'On the server', ru: 'На сервере', zh: '服务器上');
    final library = widget.libraryRoute;
    // Simple mode: no filter, posters say Regarder or Demander.
    final simple = vjodSimpleMode();

    final wholeLibrary = vjodText(
      context,
      fr: 'Toute ma bibliothèque',
      en: 'My whole library',
      ru: 'Вся моя библиотека',
      zh: '我的全部片库',
    );
    // Tous les filtres, dans l'ordre de [_filter]. Trois restent en vue, les
    // autres sont dans « Plus » ; celui qu'on y choisit s'ajoute à la suite.
    final names = [
      l10n.all,
      onServer,
      'IPTV',
      vjodText(context, fr: 'Télé et replay', en: 'TV and replay', ru: 'ТВ и повтор', zh: '电视与回看'),
      l10n.vjodTabSoon,
      l10n.vjodToRequest,
    ];
    final pills = cataloguePills(_filter);

    final title = Text(
      (widget.isTv ? l10n.vjodTabSeries : l10n.vjodTabMovies).toUpperCase(),
      style: vjodDisplay(48 * s),
    );
    // Combien de titres a le serveur : un mot discret, pas un bouton.
    final count = _filter == _serverFilter && _library != null && _libraryTotal > 1
        ? Text(
            '$_libraryTotal ${(widget.isTv ? l10n.vjodTabSeries : l10n.vjodTabMovies).toLowerCase()}',
            style: TextStyle(color: vjodInk.withValues(alpha: 0.65), fontSize: 18 * s),
          )
        : null;
    final filters = VjodSegmented(
      scale: s,
      options: [for (final f in pills) names[f]],
      selected: pills.indexOf(_filter),
      onSelect: (i) => _pickFilter(pills[i]),
    );
    final more = VjodFocusable(
      onTap: () => unawaited(_more(names, wholeLibrary)),
      builder: (context, focused) => VjodButton(
        label: l10n.more,
        icon: Icons.more_horiz_rounded,
        compact: true,
        ringed: focused,
        scale: s,
        onTap: () => unawaited(_more(names, wholeLibrary)),
      ),
    );
    // Le tri dit ce qu'il fait ; sur un téléphone, le mot seul tient à côté de
    // « Plus ».
    final phone = width < 600;
    final sort = _filter != _serverFilter
        ? null
        : VjodFocusable(
            onTap: () => unawaited(_pickSort()),
            builder: (context, focused) => VjodButton(
              label: phone ? _sortWord : '$_sortWord : ${_sortName(_librarySort)}',
              icon: Icons.sort_rounded,
              compact: true,
              ringed: focused,
              scale: s,
              onTap: () => unawaited(_pickSort()),
            ),
          );
    final header = Padding(
      padding: EdgeInsets.fromLTRB(left, top, left, 16 * s),
      child: !simple && phone
          // Sur un téléphone, « Plus » se range à droite du titre : une seule
          // rangée de boutons au-dessus des affiches.
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    // En gros texte, tout rétrécit ensemble : rien n'est coupé.
                    Expanded(
                      flex: 2,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: title,
                      ),
                    ),
                    SizedBox(width: 8 * s),
                    Expanded(
                      flex: 3,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (sort != null) ...[sort, SizedBox(width: 8 * s)],
                            more,
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                filters,
              ],
            )
          : Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 20 * s,
              runSpacing: 10,
              children: [
                title,
                if (!simple) ...[
                  // Largeur bornée : sur un écran étroit les filtres passent à
                  // la ligne au lieu de sortir de l'écran.
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: width - 2 * left),
                    child: filters,
                  ),
                  more,
                  ?sort,
                  // Au bout : il arrive sans pousser les boutons.
                  ?count,
                ] else if (library != null)
                  VjodFocusable(
                    onTap: () => context.push(library),
                    builder: (context, focused) => VjodButton(
                      label: wholeLibrary,
                      icon: Icons.video_library_outlined,
                      compact: true,
                      ringed: focused,
                      scale: s,
                      onTap: () => context.push(library),
                    ),
                  ),
              ],
            ),
    );

    Widget content;
    if (_items.isEmpty && _filter != _tvFilter && _filter != _serverFilter) {
      // « Télé et replay » vient de Ma TV, « Sur le serveur » de Jellyfin :
      // ils marchent même sans Seerr.
      // Au démarrage Seerr peut ne pas répondre tout de suite : on propose
      // de réessayer au lieu de laisser la page vide.
      content = _failed
          ? Center(
              child: VjodRetry(
                art: VjodEmptyArt.server,
                title: vjodText(
                  context,
                  fr: 'Le serveur ne répond pas',
                  en: 'The server isn’t answering',
                  ru: 'Сервер не отвечает',
                  zh: '服务器没有响应',
                ),
                message: l10n.enRouteFailed,
                onRetry: _retry,
                scale: s,
                autofocus: PlatformDetection.isTV,
              ),
            )
          : const Center(child: CircularProgressIndicator());
    } else {
      final tagged = [for (final item in _items) (item, _availabilityOf(item))];
      final shown = [for (final t in tagged) if (catalogueFilterKeeps(_logicFilter, t.$2)) t];
      final room = box.maxWidth - 2 * left;
      final kind = widget.isTv ? VjodShelfKind.series : VjodShelfKind.films;
      final films = kind == VjodShelfKind.films;
      final narrow = width < 600;
      final film = vjodFilmGrid(room, s, narrow: narrow);
      final serie = vjodSeriesGrid(room, s, narrow: narrow);
      Widget posters(
        int count,
        ({
          Object id,
          String? image,
          String title,
          String detail,
          bool dimmed,
          String? label,
          Color? color,
          Widget? action,
          VoidCallback onTap,
        }) Function(int i) at, {
        bool first = false,
      }) => VjodShelves(
        kind: kind,
        width: room,
        cell: films ? film.cell : serie.cell,
        lastCell: films ? null : serie.poster,
        posterHeight: (films ? film.frame : serie.poster) * 1.5,
        scale: s,
        count: count,
        card: (i) {
          final c = at(i);
          final node = _posterNode(c.id);
          // L'affiche emporte sa sélection quand elle change de rangée.
          final key = GlobalObjectKey(node);
          final autofocus = first && i == 0 && PlatformDetection.isTV;
          return films
              ? VjodFilmFrame(
                  key: key,
                  imageUrl: c.image,
                  title: c.title,
                  detail: c.detail,
                  dimmed: c.dimmed,
                  label: c.label,
                  labelColor: c.color,
                  action: c.action,
                  frameWidth: film.frame,
                  scale: s,
                  focusNode: node,
                  autofocus: autofocus,
                  onTap: c.onTap,
                )
              : VjodShelfPoster(
                  key: key,
                  imageUrl: c.image,
                  title: c.title,
                  detail: c.detail,
                  dimmed: c.dimmed,
                  label: c.label,
                  labelColor: c.color,
                  action: c.action,
                  width: serie.poster,
                  scale: s,
                  focusNode: node,
                  autofocus: autofocus,
                  onTap: c.onTap,
                );
        },
      );

      Widget shelves(
        List<(SeerrDiscoverItem, CatalogueAvailability)> list, {
        bool first = false,
        bool labels = false,
      }) => posters(list.length, first: first, (i) {
        final (item, a) = list[i];
        final (label, color) = _labelOf(l10n, onServer, a);
        return (
          id: item.id,
          image: item.posterPath == null ? null : '$_tmdbPoster${item.posterPath}',
          title: item.title ?? item.name ?? '',
          detail: _detailOf(item, l10n.localeName),
          dimmed: catalogueFilterKeeps(3, a),
          label: labels || a == CatalogueAvailability.requested ? label : null,
          color: color,
          action: simple ? _SimpleActionLabel(action: simpleActionFor(a), scale: s) : null,
          onTap: () => _tap(item, a),
        );
      });

      Widget section(String title) => Padding(
        padding: EdgeInsets.only(top: 24 * s, bottom: 10 * s),
        child: Text(title, style: TextStyle(color: vjodInk, fontSize: 22 * s, fontWeight: FontWeight.w700)),
      );
      // A short word in place of the cards, at the start of the line.
      Widget note(Widget child) => Padding(
        padding: EdgeInsets.only(top: 24 * s),
        child: Align(alignment: Alignment.centerLeft, child: child),
      );
      // « Tout »: what the server has first, then the rest.
      final children = <Widget>[];
      if (simple) {
        final now = [for (final t in shown) if (simpleActionFor(t.$2) == SimpleAction.watch) t];
        final later = [for (final t in shown) if (simpleActionFor(t.$2) != SimpleAction.watch) t];
        if (now.isNotEmpty) {
          children
            ..add(section(vjodText(context, fr: 'À regarder tout de suite', en: 'Watch right now', ru: 'Смотреть сейчас', zh: '立即观看')))
            ..add(shelves(now, first: true));
        }
        if (later.isNotEmpty) {
          children
            ..add(section(l10n.vjodToRequest))
            ..add(shelves(later, first: now.isEmpty));
        }
      } else if (_filter == _tvFilter) {
        // VJOD 5.39 : sur téléphone, des vignettes deux par ligne comme les
        // affiches de Films et Séries, plus de grandes cartes pleine largeur.
        final gap = isMobile ? 12 * s : 16 * s;
        final tvW = isMobile ? ((width - 2 * left - gap) / 2).floorToDouble() : 300 * s;
        final cards = _tvCards(s, tvW);
        if (cards.isEmpty && _tvFailed) {
          children.add(note(VjodRetry(
            message: _tvUnset
                ? vjodText(
                    context,
                    fr: 'Ma TV n\'est pas configurée sur cet appareil pour le moment.',
                    en: 'Ma TV isn\'t set up on this device right now.',
                    ru: 'Ma TV пока не настроен на этом устройстве.',
                    zh: '此设备暂未配置 Ma TV。',
                  )
                : vjodText(
                    context,
                    fr: 'Ma TV ne répond pas pour le moment.',
                    en: 'Ma TV can\'t be reached right now.',
                    ru: 'Ma TV сейчас недоступен.',
                    zh: '暂时无法连接 Ma TV。',
                  ),
            onRetry: () => unawaited(_loadTv()),
            scale: s,
            alignment: CrossAxisAlignment.start,
          )));
        } else if (cards.isEmpty) {
          children.add(note(
            _tvLoading || _tvReplay == null
                ? const CircularProgressIndicator()
                : Text(
                    vjodText(
                      context,
                      fr: 'Rien de ce genre à la télé ni en replay pour le moment.',
                      en: 'Nothing like that on TV or in replay right now.',
                      ru: 'Сейчас ничего такого нет ни в эфире, ни в повторе.',
                      zh: '目前电视和回看中都没有。',
                    ),
                    style: TextStyle(color: vjodInk.withValues(alpha: 0.6), fontSize: 16 * s),
                  ),
          ));
        } else {
          children.add(VjodCardLines(
            width: room,
            cardWidth: tvW,
            spacing: gap,
            runSpacing: 18 * s,
            count: cards.length,
            card: (i) => cards[i],
          ));
          if (_tvFailed) {
            children.add(note(VjodRetry(
              message: vjodText(
                context,
                fr: 'Ma TV n\'a pas tout donné : liste incomplète.',
                en: 'Ma TV didn\'t send everything: this list is incomplete.',
                ru: 'Ma TV передал не всё: список неполный.',
                zh: 'Ma TV 未返回全部内容：列表不完整。',
              ),
              onRetry: () => unawaited(_loadTv()),
              scale: s,
              alignment: CrossAxisAlignment.start,
            )));
          }
        }
      } else if (_filter == _serverFilter) {
        final library = _library;
        final failed = !_libraryFailed
            ? null
            : note(VjodRetry(
                message: vjodText(
                  context,
                  fr: 'Le serveur ne répond pas',
                  en: 'The server isn’t answering',
                  ru: 'Сервер не отвечает',
                  zh: '服务器没有响应',
                ),
                onRetry: () => unawaited(_loadLibrary(more: _libraryMore)),
                scale: s,
                alignment: CrossAxisAlignment.start,
              ));
        // Une relecture ratée se dit en haut, une suite ratée en bas.
        if (failed != null && !_libraryMore) children.add(failed);
        if (library != null && library.isNotEmpty) {
          final images = GetIt.instance<MediaServerClient>().imageApi;
          children.add(posters(library.length, first: true, (i) {
            final item = library[i];
            // La suite arrive avant qu'on touche le bas de la liste.
            if (i >= library.length - 15 && _libraryNext != null && !_libraryLoading && !_libraryFailed) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && !_libraryFailed) unawaited(_loadLibrary(more: true));
              });
            }
            final tag = item.primaryImageTag;
            return (
              id: item.id,
              image: tag == null ? null : images.getPrimaryImageUrl(item.id, maxWidth: 342, tag: tag),
              title: item.name,
              detail: _noteAndYear(item.communityRating, item.productionYear?.toString(), l10n.localeName),
              dimmed: false,
              label: null,
              color: null,
              action: null,
              onTap: () => _openLibraryItem(item),
            );
          }));
        }
        if (failed != null) {
          if (_libraryMore) children.add(failed);
        } else if (library == null || (_libraryLoading && _libraryMore)) {
          children.add(note(const CircularProgressIndicator()));
        } else if (library.isEmpty) {
          children.add(note(Text(
            _libraryHidden > 0
                ? vjodText(
                    context,
                    fr: 'Le contrôle parental cache tous les titres.',
                    en: 'Parental controls hide every title.',
                    ru: 'Родительский контроль скрывает все названия.',
                    zh: '家长控制隐藏了所有内容。',
                  )
                : vjodText(
                    context,
                    fr: 'Rien sur le serveur pour le moment.',
                    en: 'Nothing on the server yet.',
                    ru: 'На сервере пока ничего нет.',
                    zh: '服务器上暂无内容。',
                  ),
            style: TextStyle(color: vjodInk.withValues(alpha: 0.6), fontSize: 16 * s),
          )));
        }
      } else if (_filter == _soonFilter) {
        final soon = _upcoming;
        if (_upcomingFailed && (soon == null || soon.isEmpty)) {
          children.add(note(VjodRetry(
            message: l10n.enRouteFailed,
            onRetry: () => unawaited(_loadUpcoming()),
            scale: s,
            alignment: CrossAxisAlignment.start,
          )));
        } else if (soon == null || (soon.isEmpty && _upcomingLoading)) {
          children.add(note(const CircularProgressIndicator()));
        } else {
          if (soon.isEmpty) {
            children.add(note(Text(
              vjodText(
                context,
                fr: 'Rien à venir pour le moment.',
                en: 'Nothing coming up right now.',
                ru: 'Пока ничего не ожидается.',
                zh: '目前没有即将上映的内容。',
              ),
              style: TextStyle(color: vjodInk.withValues(alpha: 0.6), fontSize: 16 * s),
            )));
          }
          children.add(shelves([for (final item in soon) (item, _availabilityOf(item))], first: true, labels: true));
          children.add(Padding(
            padding: EdgeInsets.only(top: 24 * s),
            child: Align(
              alignment: Alignment.centerLeft,
              child: VjodFocusable(
                onTap: () => context.push(Destinations.bientot),
                builder: (context, focused) => VjodButton(
                  label: vjodText(context, fr: 'Tout le calendrier', en: 'The whole calendar', ru: 'Весь календарь', zh: '完整日历'),
                  icon: Icons.calendar_month_outlined,
                  compact: true,
                  ringed: focused,
                  scale: s,
                  onTap: () => context.push(Destinations.bientot),
                ),
              ),
            ),
          ));
        }
      } else if (_filter == 0) {
        final server = [for (final t in shown) if (t.$2 == CatalogueAvailability.server) t];
        final now = [for (final t in shown) if (t.$2 == CatalogueAvailability.iptv) t];
        final rest = [for (final t in shown) if (catalogueFilterKeeps(3, t.$2)) t];
        // Ce qui est sur le serveur ouvre la page, sans titre : c'est prêt.
        if (server.isNotEmpty) children.add(shelves(server, first: true));
        if (now.isNotEmpty) {
          children
            ..add(section(vjodText(context, fr: 'À regarder tout de suite', en: 'Watch right now', ru: 'Смотреть сейчас', zh: '立即观看')))
            ..add(shelves(now, first: server.isEmpty));
        }
        // « Tout » shows a line of what is on TV or in replay, the filter
        // has the rest.
        final tv = _tvCards(s, isMobile ? (width - 2 * left) * 0.44 : 300 * s);
        if (tv.isNotEmpty) {
          children
            ..add(section(vjodText(context, fr: 'Télé et replay', en: 'TV and replay', ru: 'ТВ и повтор', zh: '电视与回看')))
            ..add(SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              padding: EdgeInsets.symmetric(vertical: 6 * s),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [for (final c in tv.take(12)) Padding(padding: EdgeInsets.only(right: 16 * s), child: c)],
              ),
            ));
        }
        if (rest.isNotEmpty) {
          children
            ..add(section(l10n.vjodToRequest))
            ..add(shelves(rest, first: server.isEmpty && now.isEmpty));
        }
      } else if (shown.isEmpty) {
        children.add(Padding(
          padding: EdgeInsets.only(top: 24 * s),
          child: Text(
            vjodText(
              context,
              fr: 'Rien de ce genre parmi les titres chargés. Appuie sur « Voir plus ».',
              en: 'Nothing like that among the titles loaded. Press « See more ».',
              ru: 'Среди загруженных ничего такого нет. Нажми «Показать ещё».',
              zh: '已加载的作品中没有这类。点「查看更多」。',
            ),
            style: TextStyle(color: vjodInk.withValues(alpha: 0.6), fontSize: 16 * s),
          ),
        ));
      } else {
        children.add(shelves(shown, first: true));
      }
      if (!_end && _filter != _tvFilter && _filter != _soonFilter && _filter != _serverFilter) {
        children.add(Padding(
          padding: EdgeInsets.only(top: 24 * s),
          child: Align(
            alignment: Alignment.centerLeft,
            child: _loading
                ? const CircularProgressIndicator()
                : _moreFailed
                ? VjodRetry(
                    message: l10n.enRouteFailed,
                    onRetry: () => unawaited(_loadMore()),
                    scale: s,
                    alignment: CrossAxisAlignment.start,
                    focusNode: _moreRetryFocus,
                  )
                : VjodFocusable(
                    onTap: () => unawaited(_loadMore()),
                    builder: (context, focused) => VjodButton(
                      label: vjodText(context, fr: 'Voir plus', en: 'See more', ru: 'Показать ещё', zh: '查看更多'),
                      icon: Icons.expand_more_rounded,
                      compact: true,
                      ringed: focused,
                      scale: s,
                      onTap: () => unawaited(_loadMore()),
                    ),
                  ),
          ),
        ));
      }
      // VJOD 5.42 : sur téléphone, le titre et les filtres défilent avec la
      // liste : fixes, ils prenaient la moitié de l'écran du Fold fermé.
      content = VjodCardPage(
        controller: _tabScroll,
        // La rangée du dessous existe toujours avant que la télécommande y
        // descende.
        cacheExtent: 700 * s,
        margin: left,
        parts: [
          if (isMobile) Padding(padding: EdgeInsets.fromLTRB(0, top, 0, 16 * s), child: header.child),
          ...children,
        ],
      );
      if (isMobile) return content;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [header, Expanded(child: content)],
    );
  }
}

/// Simple mode, under each poster: what pressing it does, and nothing else.
class _SimpleActionLabel extends StatelessWidget {
  final SimpleAction action;
  final double scale;

  const _SimpleActionLabel({required this.action, required this.scale});

  @override
  Widget build(BuildContext context) {
    final s = scale;
    final (label, icon, filled) = switch (action) {
      SimpleAction.watch => (
        vjodText(context, fr: 'Regarder', en: 'Watch', ru: 'Смотреть', zh: '观看'),
        Icons.play_arrow_rounded,
        true,
      ),
      SimpleAction.request => (
        vjodText(context, fr: 'Demander', en: 'Request', ru: 'Запросить', zh: '申请'),
        Icons.add_rounded,
        false,
      ),
      SimpleAction.requested => (
        vjodText(context, fr: 'Demandé', en: 'Requested', ru: 'Запрошено', zh: '已申请'),
        Icons.check_rounded,
        false,
      ),
    };
    final ink = filled ? const Color(0xFF141414) : vjodInk;
    return Container(
      padding: EdgeInsets.symmetric(vertical: 6 * s),
      decoration: BoxDecoration(
        color: filled
            ? Colors.white
            : vjodInk.withValues(alpha: action == SimpleAction.requested ? 0.08 : 0.16),
        borderRadius: BorderRadius.circular(5 * s),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 18 * s, color: ink.withValues(alpha: action == SimpleAction.requested ? 0.6 : 1)),
          SizedBox(width: 4 * s),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: ink.withValues(alpha: action == SimpleAction.requested ? 0.6 : 1),
                fontSize: 15 * s,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
