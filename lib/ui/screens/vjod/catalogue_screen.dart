// Films and Séries, as the whole catalogue: VJOD's tabs used to open the
// server's libraries only, and people took them for everything there is.
// Now they show what is popular, each poster saying how to watch it (on the
// server, at once from the IPTV provider, or to ask for), with a filter on
// top. The server's full library, with its sorting, stays one press away.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../data/repositories/seerr_repository.dart';
import '../../../data/services/seerr/seerr_api_models.dart';
import '../../../data/services/vjod/catalogue_availability.dart';
import '../../../data/services/vjod/direct_hub.dart';
import '../../../data/services/vjod/ma_tv.dart';
import '../../../data/services/vjod/ma_tv_replay.dart';
import '../../../data/services/vjod/simple_mode.dart';
import '../../../data/services/vjod/xtream_catalog.dart' show XtreamCatalog;
import '../../../l10n/app_localizations.dart';
import '../../../preference/preference_constants.dart';
import '../../../preference/user_preferences.dart';
import '../../../util/device_performance.dart';
import '../../../util/platform_detection.dart';
import '../../../util/vjod_text.dart';
import '../../navigation/destinations.dart';
import '../../widgets/navigation_layout.dart';
import '../../widgets/vjod/provider_play.dart';
import '../../widgets/vjod/vjod_action_sheet.dart';
import '../../widgets/vjod/vjod_shelf.dart';
import '../../widgets/vjod/vjod_sources_panel.dart' show VjodFicheGlow;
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
  bool _end = false;
  int _filter = 0;

  /// VJOD 5.33 : Films et Séries rangés pareil, avec deux filtres de plus.
  /// Shown: Tout, Sur le serveur, IPTV, Télé et replay, Bientôt, À demander.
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
  bool _tvLoading = false;
  bool _tvFailed = false;

  // « Bientôt »: what comes out, the Bientôt tab's calendar for this kind.
  List<SeerrDiscoverItem>? _upcoming;
  bool _upcomingLoading = false;
  bool _upcomingFailed = false;

  // « Voir plus » n'a rien ramené parce que la demande a échoué.
  bool _moreFailed = false;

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
  final Map<int, FocusNode> _posters = {};

  FocusNode _posterNode(int id) =>
      _posters[id] ??= FocusNode(debugLabel: 'affiche $id');

  void _regroup() {
    final held = [for (final n in _posters.values) if (n.hasFocus) n].firstOrNull;
    setState(() {});
    if (held == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final at = held.context;
      if (!mounted || at == null || !at.mounted) return;
      if (!held.hasFocus) held.requestFocus();
      for (final policy in const [
        ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      ]) {
        unawaited(Scrollable.ensureVisible(at, alignmentPolicy: policy));
      }
    });
  }

  @override
  void initState() {
    super.initState();
    XtreamCatalog.loaded.addListener(_onIptvAnswers);
    unawaited(_load(_firstPages));
    unawaited(_loadTv());
  }

  // VJOD 5.40 : un vrai tri film / série / sport, pas seulement le genre
  // du serveur (les matchs longs passaient pour des films).
  DirectKind get _kind => widget.isTv ? DirectKind.series : DirectKind.film;

  Future<void> _loadTv() async {
    if (_tvLoading || _tvReplay != null) return;
    final client = MaTvClient();
    if (!client.isConfigured) {
      setState(() => _tvReplay = const []);
      return;
    }
    _tvLoading = true;
    _tvFailed = false;
    try {
      final kids = GetIt.instance<UserPreferences>().get(UserPreferences.kidsModeEnabled);
      final page = await MaTvReplay().page(kids: kids);
      final seen = <String>{};
      final replay = <ReplayItem>[
        if (page != null)
          for (final e in [...page.hero, for (final r in page.rows) ...r.items])
            if (directReplayKind(e) == _kind && seen.add(e.id)) e,
      ];
      final cats = await client.categories();
      // Ma TV rend « rien » quand elle ne répond pas.
      if (page == null && cats == null) throw StateError('Ma TV injoignable');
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
      setState(() {
        _tvReplay = replay.take(30).toList();
        _tvReplayNames = {if (page != null) for (final c in page.channels) c.chan: c.name};
        _tvNow = live.take(12).toList();
        _tvNext = next.take(12).toList();
      });
    } catch (e) {
      debugPrint('[Catalogue] Télé et replay : $e');
      if (mounted) setState(() => _tvFailed = true);
    } finally {
      _tvLoading = false;
    }
  }

  Future<void> _loadUpcoming() async {
    if (_upcomingLoading || _upcoming != null) return;
    _upcomingLoading = true;
    _upcomingFailed = false;
    try {
      final repo = await GetIt.instance.getAsync<SeerrRepository>();
      await repo.ensureInitialized();
      if (!repo.isAvailable) throw StateError('Seerr unavailable');
      final pages = await Future.wait([
        for (var p = 1; p <= 2; p++) widget.isTv ? repo.getUpcomingTv(page: p) : repo.getUpcomingMovies(page: p),
      ]);
      final seen = <int>{};
      final list = [
        for (final page in pages)
          for (final item in page.results)
            if (!item.adult && seen.add(item.id)) item,
      ];
      if (mounted) setState(() => _upcoming = list);
    } catch (e) {
      debugPrint('[Catalogue] Bientôt : $e');
      if (mounted) setState(() => _upcomingFailed = true);
    } finally {
      _upcomingLoading = false;
    }
  }

  void _pickFilter(int i) {
    setState(() => _filter = i);
    if (i == _tvFilter) unawaited(_loadTv());
    if (i == _soonFilter) unawaited(_loadUpcoming());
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
    return [
      for (final (i, c) in _tvNow.indexed)
        VjodWideCard(
          width: w,
          scale: s,
          image: c.now!.image.isNotEmpty ? c.now!.image : null,
          logo: c.logo,
          fallback: c.now!.title,
          corner: '${c.number} · ${c.name}',
          live: true,
          progress: directProgress(c.now!, now),
          status: 'En ce moment sur ${c.name}',
          statusColor: const Color(0xFFFF5A5F),
          title: c.now!.title,
          onTap: () => unawaited(_playChannel(_tvNow, i)),
        ),
      for (final (i, c) in _tvNext.indexed)
        VjodWideCard(
          width: w,
          scale: s,
          image: c.next!.image.isNotEmpty ? c.next!.image : null,
          logo: c.logo,
          fallback: c.next!.title,
          corner: '${c.number} · ${c.name}',
          status: 'À ${hm.format(c.next!.start)} sur ${c.name}',
          statusColor: AppColorScheme.statusRequested,
          title: c.next!.title,
          onTap: () => unawaited(_playChannel(_tvNext, i)),
        ),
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
    _tabScroll.dispose();
    for (final n in _posters.values) {
      n.dispose();
    }
    XtreamCatalog.loaded.removeListener(_onIptvAnswers);
    _iptvRedraw?.cancel();
    super.dispose();
  }

  void _retry() {
    setState(() => _failed = false);
    unawaited(_load(_firstPages));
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
      setState(() {
        _nextPage = from + pages;
        _end = added == 0;
        _loading = false;
      });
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
    seerrStatus: item.mediaInfo?.status,
    hasIptv: providerCopyNow(series: widget.isTv, tmdbId: '${item.id}') != null,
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
    final note = item.voteAverage ?? 0;
    final date = item.releaseDate ?? item.firstAirDate ?? '';
    return [
      if (note > 0) '★ ${note.toStringAsFixed(1).replaceAll('.', locale.startsWith('fr') ? ',' : '.')}',
      if (date.length >= 4) date.substring(0, 4),
    ].join(' · ');
  }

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
            Builder(builder: _buildBody),
          ],
        ),
      ),
    );
  }

  /// Une demande a échoué : on le dit, et on propose de réessayer.
  Widget _failure(
    AppLocalizations l10n,
    double s,
    VoidCallback retry, {
    String? message,
    CrossAxisAlignment align = CrossAxisAlignment.start,
  }) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: align,
    children: [
      Text(
        message ?? l10n.enRouteFailed,
        style: TextStyle(color: vjodInk.withValues(alpha: 0.7), fontSize: 16 * s),
      ),
      SizedBox(height: 14 * s),
      VjodFocusable(
        autofocus: PlatformDetection.isTV,
        onTap: retry,
        builder: (context, focused) => VjodButton(
          label: l10n.retry,
          icon: Icons.refresh_rounded,
          compact: true,
          ringed: focused,
          scale: s,
          onTap: retry,
        ),
      ),
    ],
  );

  Widget _buildBody(BuildContext context) {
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

    final header = Padding(
      padding: EdgeInsets.fromLTRB(left, top, left, 16 * s),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 20 * s,
        runSpacing: 10,
        children: [
          Text(
            (widget.isTv ? l10n.vjodTabSeries : l10n.vjodTabMovies).toUpperCase(),
            style: vjodDisplay(48 * s),
          ),
          if (!simple) ...[
            // Largeur bornée : sur un écran étroit les filtres passent à la
            // ligne au lieu de sortir de l'écran.
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: width - 2 * left),
              child: VjodSegmented(
                scale: s,
                options: [for (final f in pills) names[f]],
                selected: pills.indexOf(_filter),
                onSelect: (i) => _pickFilter(pills[i]),
              ),
            ),
            VjodFocusable(
              onTap: () => unawaited(_more(names, wholeLibrary)),
              builder: (context, focused) => VjodButton(
                label: l10n.more,
                icon: Icons.more_horiz_rounded,
                compact: true,
                ringed: focused,
                scale: s,
                onTap: () => unawaited(_more(names, wholeLibrary)),
              ),
            ),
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
    if (_items.isEmpty && _filter != _tvFilter) {
      // « Télé et replay » vient de Ma TV : il marche même sans Seerr.
      // Au démarrage Seerr peut ne pas répondre tout de suite : on propose
      // de réessayer au lieu de laisser la page vide.
      content = _failed
          ? Center(
              child: _failure(
                l10n,
                s,
                _retry,
                align: CrossAxisAlignment.center,
              ),
            )
          : const Center(child: CircularProgressIndicator());
    } else {
      final tagged = [for (final item in _items) (item, _availabilityOf(item))];
      final shown = [for (final t in tagged) if (catalogueFilterKeeps(_logicFilter, t.$2)) t];
      final kind = widget.isTv ? VjodShelfKind.series : VjodShelfKind.films;
      // Le titre se lit sur l'affiche : il n'est réécrit que sous celle qu'on
      // a choisie, ou partout quand on touche l'écran du doigt.
      final named = !PlatformDetection.isTV;
      // Une étagère par ligne d'affiches. [small] : ce qui n'est pas prêt.
      List<Widget> shelves(
        List<(SeerrDiscoverItem, CatalogueAvailability)> list, {
        bool first = false,
        bool small = false,
        bool labels = false,
      }) {
        final cardW = (small ? 128 : 152) * s;
        final fit = vjodShelfFit(width - 2 * left, cardW, (isMobile ? 14 : 26) * s);
        return [
          for (var from = 0; from < list.length; from += fit.columns)
            VjodShelfLine(
              key: ValueKey('etagere-${list[from].$1.id}'),
              kind: kind,
              count: math.min(fit.columns, list.length - from),
              cardWidth: cardW,
              gap: fit.gap,
              scale: s,
              lit: first && from == 0,
              still: _light,
              nodes: [
                for (final (item, _) in list.skip(from).take(fit.columns))
                  _posterNode(item.id),
              ],
              card: (i) {
                final (item, a) = list[from + i];
                final (label, color) = _labelOf(l10n, onServer, a);
                final node = _posterNode(item.id);
                return VjodShelfPoster(
                  // L'affiche emporte sa sélection quand elle change de rangée.
                  key: GlobalObjectKey(node),
                  kind: kind,
                  imageUrl: item.posterPath == null ? null : '$_tmdbPoster${item.posterPath}',
                  title: item.title ?? item.name ?? '',
                  detail: _detailOf(item, l10n.localeName),
                  alwaysNamed: named,
                  label: labels || a == CatalogueAvailability.requested
                      ? label
                      : null,
                  labelColor: color,
                  action: simple ? _SimpleActionLabel(action: simpleActionFor(a), scale: s) : null,
                  width: cardW,
                  scale: s,
                  focusNode: node,
                  autofocus: first && from + i == 0 && PlatformDetection.isTV,
                  onTap: () => _tap(item, a),
                );
              },
            ),
        ];
      }

      Widget section(String title) => Padding(
        padding: EdgeInsets.only(top: 24 * s, bottom: 10 * s),
        child: Text(title, style: TextStyle(color: vjodInk, fontSize: 22 * s, fontWeight: FontWeight.w700)),
      );
      // « Tout »: what the server has first, then the rest.
      final children = <Widget>[];
      if (simple) {
        final now = [for (final t in shown) if (simpleActionFor(t.$2) == SimpleAction.watch) t];
        final later = [for (final t in shown) if (simpleActionFor(t.$2) != SimpleAction.watch) t];
        if (now.isNotEmpty) {
          children
            ..add(section(vjodText(context, fr: 'À regarder tout de suite', en: 'Watch right now', ru: 'Смотреть сейчас', zh: '立即观看')))
            ..addAll(shelves(now, first: true));
        }
        if (later.isNotEmpty) {
          children
            ..add(section(l10n.vjodToRequest))
            ..addAll(shelves(later, first: now.isEmpty));
        }
      } else if (_filter == _tvFilter) {
        // VJOD 5.39 : sur téléphone, des vignettes deux par ligne comme les
        // affiches de Films et Séries, plus de grandes cartes pleine largeur.
        final gap = isMobile ? 12 * s : 16 * s;
        final cards = _tvCards(s, isMobile ? ((width - 2 * left - gap) / 2).floorToDouble() : 300 * s);
        if (cards.isEmpty) {
          children.add(Padding(
            padding: EdgeInsets.only(top: 24 * s),
            child: _tvFailed
                ? _failure(l10n, s, () {
                    setState(() => _tvFailed = false);
                    unawaited(_loadTv());
                  }, message: vjodText(context, fr: 'Impossible de joindre Ma TV pour le moment.', en: 'Ma TV can’t be reached right now.', ru: 'Ma TV сейчас недоступна.', zh: '目前无法连接 Ma TV。'))
                : _tvReplay == null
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
          children.add(Wrap(spacing: gap, runSpacing: 18 * s, children: cards));
        }
      } else if (_filter == _soonFilter) {
        final soon = _upcoming;
        if (_upcomingFailed) {
          children.add(Padding(
            padding: EdgeInsets.only(top: 24 * s),
            child: _failure(l10n, s, () {
              setState(() => _upcomingFailed = false);
              unawaited(_loadUpcoming());
            }),
          ));
        } else if (soon == null) {
          children.add(Padding(padding: EdgeInsets.only(top: 24 * s), child: const CircularProgressIndicator()));
        } else {
          children.addAll(shelves([for (final item in soon) (item, _availabilityOf(item))], first: true, labels: true));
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
        if (server.isNotEmpty) children.addAll(shelves(server, first: true));
        if (now.isNotEmpty) {
          children
            ..add(section(vjodText(context, fr: 'À regarder tout de suite', en: 'Watch right now', ru: 'Смотреть сейчас', zh: '立即观看')))
            ..addAll(shelves(now, first: server.isEmpty));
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
            ..addAll(shelves(rest, first: server.isEmpty && now.isEmpty, small: true));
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
        children.addAll(shelves(shown, first: true));
      }
      if (!_end && _filter != _tvFilter && _filter != _soonFilter) {
        children.add(Padding(
          padding: EdgeInsets.only(top: 24 * s),
          child: Align(
            alignment: Alignment.centerLeft,
            child: _loading
                ? const CircularProgressIndicator()
                : _moreFailed
                ? _failure(l10n, s, () => unawaited(_load(_morePages)))
                : VjodFocusable(
                    onTap: () => unawaited(_load(_morePages)),
                    builder: (context, focused) => VjodButton(
                      label: vjodText(context, fr: 'Voir plus', en: 'See more', ru: 'Показать ещё', zh: '查看更多'),
                      icon: Icons.expand_more_rounded,
                      compact: true,
                      ringed: focused,
                      scale: s,
                      onTap: () => unawaited(_load(_morePages)),
                    ),
                  ),
          ),
        ));
      }
      // VJOD 5.42 : sur téléphone, le titre et les filtres défilent avec la
      // liste : fixes, ils prenaient la moitié de l'écran du Fold fermé.
      content = ListView(
        controller: _tabScroll,
        // La rangée du dessous existe toujours avant que la télécommande y
        // descende.
        scrollCacheExtent: ScrollCacheExtent.pixels(700 * s),
        padding: EdgeInsets.fromLTRB(left, 0, left, 40),
        children: [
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
