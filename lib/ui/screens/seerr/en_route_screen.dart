import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:server_core/server_core.dart';

import '../../../data/repositories/seerr_repository.dart';
import '../../../data/services/row_data_source.dart';
import '../../../data/services/seerr/my_requests.dart';
import '../../../data/services/seerr/seerr_page_cache.dart';
import '../../../data/services/vjod/ma_tv.dart';
import '../../../l10n/app_localizations.dart';
import '../../../preference/preference_constants.dart';
import '../../../preference/user_preferences.dart';
import '../../../util/platform_detection.dart';
import '../../../util/vjod_text.dart';
import '../../../util/while_seen.dart';
import '../../navigation/destinations.dart';
import '../../widgets/bottom_nav/bottom_navbar.dart' show bottomNavContentPadding;
import '../../widgets/navigation_layout.dart';
import '../../widgets/offline_aware_image.dart';
import '../../widgets/vjod/vjod_journey_bar.dart';
import '../../widgets/vjod/vjod_empty.dart';
import '../../widgets/vjod/vjod_retry.dart';
import '../../widgets/vjod/vjod_section.dart';
import '../../widgets/vjod/vjod_widgets.dart';

const _tmdbImage = 'https://image.tmdb.org/t/p/w300';

/// Combien de titres arrivés restent en tête : les derniers, pas l'historique.
const _readyShown = 4;

/// One title on its way, with what the list shows of it.
class _EnRouteEntry {
  final MyRequestEntry entry;
  final String title;
  final String? imageUrl;
  final String? year;
  final Duration? runtime;

  const _EnRouteEntry({
    required this.entry,
    required this.title,
    this.imageUrl,
    this.year,
    this.runtime,
  });

  bool get isTv => entry.request.type == 'tv';
  int? get tmdbId => entry.media.tmdbId;
}

/// En route: what the viewer asked for, from the request to the moment it
/// can be watched, with the download's progress in between. A plain list
/// rather than the Seerr hub, which is about managing everyone's requests.
class EnRouteScreen extends StatefulWidget {
  const EnRouteScreen({super.key});

  @override
  State<EnRouteScreen> createState() => _EnRouteScreenState();
}

class _EnRouteScreenState extends State<EnRouteScreen> {
  List<_EnRouteEntry>? _entries;
  bool _failed = false;
  final _retryFocus = FocusNode(debugLabel: 'enRouteRetry');
  final _firstFocus = FocusNode(debugLabel: 'enRouteFirst');

  Future<void> _retry() async {
    setState(() => _failed = false);
    await _load();
    if (!mounted || !PlatformDetection.isTV) return;
    // Le bouton est parti avec la sélection : elle revient dans la page.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
    if (_entries == null) {
      _retryFocus.requestFocus();
    } else if (_entries!.isNotEmpty) {
      _firstFocus.requestFocus();
    }
  }

  /// La fiche d'un titre ou un film posé par-dessus : la liste attend.
  final _whileSeen = WhileSeen();

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    // VJOD 5.9: Seerr reads the downloads and the library on its own clock;
    // opening En route asks it to look now (an administrator's VJOD only).
    unawaited(_freshen());
    // Downloads move every few seconds, so the bars keep up while open.
    _whileSeen.every(const Duration(seconds: 8), _load);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _whileSeen.follow(context);
  }

  @override
  void dispose() {
    _whileSeen.dispose();
    _retryFocus.dispose();
    _firstFocus.dispose();
    super.dispose();
  }

  Future<void> _freshen() async {
    try {
      final repo = await GetIt.instance.getAsync<SeerrRepository>();
      await repo.ensureInitialized();
      if (!repo.isAvailable) return;
      final user = await repo.getCurrentUser();
      if (!user.isAdmin) return;
      await repo.freshenDownloads();
      if (mounted) unawaited(_load());
    } catch (_) {}
  }

  /// Quand Seerr a répondu pour la dernière fois, et combien de fois de suite
  /// il s'est tu depuis. Une barre figée ferait croire le téléchargement
  /// bloqué.
  DateTime? _answeredAt;
  int _misses = 0;
  static const _missesToSay = 3;

  // VJOD 5.42 : un seul chargement à la fois. Avec une seedbox lente, le
  // rafraîchissement toutes les 8 s lançait un nouveau chargement avant la
  // fin du précédent, et la page restait sur sa roue.
  Future<void>? _running;

  Future<void> _load() =>
      _running ??= _loadOnce().whenComplete(() => _running = null);

  Future<void> _loadOnce() async {
    try {
      final repo = await GetIt.instance.getAsync<SeerrRepository>();
      await repo.ensureInitialized();
      if (!repo.isAvailable) throw StateError('Seerr unavailable');
      final user = await repo.getCurrentUser();
      final response = await repo.getRequests(
        requestedBy: user.id,
        sort: 'modified',
        limit: 50,
      );
      final now = DateTime.now();
      var entries = myRequestEntries(response.results, now: now, limit: 30);

      // Seerr can lag behind the library: a title already in it is ready.
      final client = GetIt.instance<MediaServerClient>();
      final candidates = [
        for (final e in libraryCandidates(entries))
          if (e.media.tmdbId != null) e,
      ];
      if (candidates.isNotEmpty) {
        final inLibrary = await RowDataSource(client)
            .loadLibraryTmdbKeys(client.baseUrl, [
              for (final e in candidates)
                (
                  mediaType: e.request.type == 'tv' ? 'tv' : 'movie',
                  tmdbId: e.media.tmdbId!,
                ),
            ]);
        entries = promoteInLibrary(entries, inLibrary, now: now);
        SeerrPageCache.libraryHolds(inLibrary);
      }

      // VJOD 5.9: where each download really is, read live from Radarr and
      // Sonarr through Ma TV, instead of waiting for Seerr's next scan.
      if (MaTvClient().isConfigured) {
        final live = await MaTvClient().downloads();
        if (live != null) entries = applyLiveDownloads(entries, live, now: now);
      }

      // Ce qui vient d'arriver ouvre la page, prêt à lancer ; tout ce qui est
      // arrivé reste sur l'Accueil, dans « Mes demandes ».
      var arrived = 0;
      entries = [
        for (final e in entries)
          if (e.state != MyRequestState.ready || ++arrived <= _readyShown) e,
      ];

      final previous = {
        for (final e in _entries ?? const <_EnRouteEntry>[]) e.entry.key: e,
      };
      // La liste s'affiche tout de suite avec les titres connus ; les
      // affiches suivent.
      if (_entries == null && mounted) {
        setState(
          () => _entries = [
            for (final e in entries)
              previous[e.key] ??
                  _EnRouteEntry(
                    entry: e,
                    title: e.media.title ?? e.media.name ?? '',
                  ),
          ],
        );
      }
      final enriched = await Future.wait([
        for (final e in entries) _enrich(repo, e, previous[e.key]),
      ]);
      if (!mounted) return;
      setState(() {
        _entries = enriched;
        _failed = false;
        _answeredAt = now;
        _misses = 0;
      });
    } catch (e) {
      debugPrint('[EnRoute] Failed to load requests: $e');
      _misses++;
      if (!mounted) return;
      if (_entries == null) {
        setState(() => _failed = true);
      } else if (_misses == _missesToSay) {
        setState(() {});
      }
    }
  }

  static String? _image(String? path) =>
      path == null ? null : '$_tmdbImage$path';

  /// Title and picture come from the details, which a request doesn't carry.
  /// A title already drawn keeps them rather than fetching them again.
  Future<_EnRouteEntry> _enrich(
    SeerrRepository repo,
    MyRequestEntry e,
    _EnRouteEntry? known,
  ) async {
    if (known != null && known.imageUrl != null) {
      return _EnRouteEntry(
        entry: e,
        title: known.title,
        imageUrl: known.imageUrl,
        year: known.year,
        runtime: known.runtime,
      );
    }
    final fallback = e.media.title ?? e.media.name ?? '';
    final tmdbId = e.media.tmdbId;
    if (tmdbId == null) return _EnRouteEntry(entry: e, title: fallback);
    try {
      if (e.request.type == 'tv') {
        final d = await repo.getTvDetails(tmdbId);
        return _EnRouteEntry(
          entry: e,
          title: d.name ?? d.title ?? fallback,
          imageUrl: _image(d.backdropPath ?? d.posterPath),
          year: d.firstAirDate == null || d.firstAirDate!.length < 4
              ? null
              : d.firstAirDate!.substring(0, 4),
        );
      }
      final d = await repo.getMovieDetails(tmdbId);
      return _EnRouteEntry(
        entry: e,
        title: d.title,
        imageUrl: _image(d.backdropPath ?? d.posterPath),
        year: d.releaseDate == null || d.releaseDate!.length < 4
            ? null
            : d.releaseDate!.substring(0, 4),
        runtime: d.runtime == null ? null : Duration(minutes: d.runtime!),
      );
    } catch (_) {
      return _EnRouteEntry(entry: e, title: fallback);
    }
  }

  void _open(_EnRouteEntry e) {
    final tmdbId = e.tmdbId;
    if (tmdbId == null) return;
    // The Seerr page swaps itself for the library one once the title is in.
    context.push(
      Destinations.seerrMedia(
        '$tmdbId',
        mediaType: e.isTv ? 'tv' : 'movie',
        title: e.title,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColorScheme.background,
      body: NavigationLayout(
        activeRoute: Destinations.enRoute,
        child: Stack(
          children: [
            const Positioned.fill(child: VjodSectionGlow(VjodSection.route)),
            _buildBody(context),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final prefs = GetIt.instance<UserPreferences>();
    final isTv = PlatformDetection.isTV;
    final isMobile = PlatformDetection.useMobileUi;
    final navbarIsTop =
        prefs.get(UserPreferences.navbarPosition) == NavbarPosition.top;
    final navbarHeight = navbarIsTop
        ? (isTv ? 95.0 : (isMobile ? 60.0 : 80.0))
        : 0.0;
    final navbarIsLeft =
        prefs.get(UserPreferences.navbarPosition) == NavbarPosition.left;
    // Same frame as Films, Séries and Bientôt: the scale of the mock-up.
    final s = isMobile
        ? 0.8
        : (MediaQuery.sizeOf(context).width / 1280).clamp(0.6, 1.2);
    final left = isMobile ? 16.0 : (navbarIsLeft ? 120.0 : 64 * s);
    final top = MediaQuery.paddingOf(context).top + navbarHeight + 12;

    final since = _answeredAt;
    final header = Padding(
      padding: EdgeInsets.fromLTRB(left, top, left, 16 * s),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 20 * s,
        runSpacing: 10,
        children: [
          Text(l10n.enRouteTitle.toUpperCase(), style: vjodDisplay(48 * s)),
          if (_misses >= _missesToSay && since != null)
            Text(
              vjodText(
                context,
                fr: 'Seerr ne répond pas : liste de ${since.hour} h ${since.minute.toString().padLeft(2, '0')}.',
                en: 'Seerr isn\'t answering: list from ${since.hour}:${since.minute.toString().padLeft(2, '0')}.',
                ru: 'Seerr не отвечает: список от ${since.hour}:${since.minute.toString().padLeft(2, '0')}.',
                zh: 'Seerr 没有响应：列表更新于 ${since.hour}:${since.minute.toString().padLeft(2, '0')}。',
              ),
              style: TextStyle(
                color: vjodInk.withValues(alpha: 0.55),
                fontSize: 17 * s,
              ),
            ),
        ],
      ),
    );

    final entries = _entries;
    Widget content;
    if (entries == null) {
      content = _failed
          ? VjodRetry(
              art: VjodEmptyArt.server,
              title: vjodText(
                context,
                fr: 'Le serveur ne répond pas',
                en: 'The server isn’t answering',
                ru: 'Сервер не отвечает',
                zh: '服务器没有响应',
              ),
              message: l10n.enRouteFailed,
              scale: s,
              autofocus: isTv,
              focusNode: _retryFocus,
              onRetry: _retry,
            )
          : const Center(child: CircularProgressIndicator());
    } else if (entries.isEmpty) {
      content = VjodEmpty(
        art: VjodEmptyArt.route,
        title: vjodText(context, fr: 'Rien en route', en: 'Nothing on its way', ru: 'Ничего в пути', zh: '没有进行中的请求'),
        message: vjodText(
          context,
          fr: 'Ce que tu demandes se suit ici, de la demande à l’arrivée.',
          en: 'What you ask for is followed here, from request to arrival.',
          ru: 'Здесь видно всё, что ты запрашиваешь, от запроса до готовности.',
          zh: '你申请的内容会在这里显示进度，从申请到就绪。',
        ),
        action: vjodText(context, fr: 'Trouver un film', en: 'Find a film', ru: 'Найти фильм', zh: '找一部电影'),
        icon: Icons.search_rounded,
        scale: s,
        autofocus: isTv,
        onAction: () => context.push(Destinations.catalogueFor(tv: false)),
      );
    } else {
      content = LayoutBuilder(
        builder: (context, box) => _buildList(
          context,
          entries,
          width: box.maxWidth,
          margin: left,
          scale: s,
          compact: isMobile,
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        header,
        Expanded(child: content),
      ],
    );
  }

  Widget _buildList(
    BuildContext context,
    List<_EnRouteEntry> entries, {
    required double width,
    required double margin,
    required double scale,
    required bool compact,
  }) {
    final s = scale;
    final ready = [
      for (final e in entries)
        if (e.entry.state == MyRequestState.ready) e,
    ];
    final coming = [
      for (final e in entries)
        if (e.entry.state != MyRequestState.ready) e,
    ];
    final first = (ready.isEmpty ? coming : ready).first;
    final inner = width - 2 * margin;
    // Deux cartes de front ; sur un téléphone, la suivante dépasse.
    final cardW = compact
        ? (inner * 0.92).clamp(0.0, 420.0)
        : (inner - 22 * s) / 2;
    Widget tile(_EnRouteEntry e) => _EnRouteTile(
      key: ValueKey(e.entry.key),
      entry: e,
      focusNode: identical(e, first) ? _firstFocus : null,
      autofocus: PlatformDetection.isTV && identical(e, first),
      compact: compact,
      tight: cardW < 300,
      scale: s,
      onOpen: () => _open(e),
    );
    Widget title(String text) => Padding(
      padding: EdgeInsets.fromLTRB(margin, 4 * s, margin, 12 * s),
      child: Text(
        text,
        style: TextStyle(
          color: vjodInk,
          fontSize: 22 * s,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
    return ListView(
      padding: EdgeInsets.only(bottom: bottomNavContentPadding(context, 32)),
      children: [
        if (ready.isNotEmpty) ...[
          title(
            vjodText(
              context,
              fr: 'Prêts',
              en: 'Ready',
              ru: 'Готово',
              zh: '已就绪',
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            padding: EdgeInsets.symmetric(horizontal: margin),
            child: Row(
              children: [
                for (final (i, e) in ready.indexed)
                  Padding(
                    padding: EdgeInsets.only(left: i == 0 ? 0 : 22 * s),
                    child: SizedBox(width: cardW, child: tile(e)),
                  ),
              ],
            ),
          ),
          SizedBox(height: 26 * s),
        ],
        if (ready.isNotEmpty && coming.isNotEmpty)
          title(
            vjodText(
              context,
              fr: 'En préparation',
              en: 'On the way',
              ru: 'В пути',
              zh: '准备中',
            ),
          ),
        for (final (i, e) in coming.indexed)
          Padding(
            // La place de l'anneau de la première ligne.
            padding: EdgeInsets.fromLTRB(
              margin,
              i == 0 ? 8 * s : 0,
              margin,
              12 * s,
            ),
            child: tile(e),
          ),
      ],
    );
  }
}

/// Un titre et où il en est : une carte large quand il est prêt à lancer,
/// sinon une ligne.
class _EnRouteTile extends StatelessWidget {
  final _EnRouteEntry entry;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool compact;

  /// Carte trop étroite pour le mot « Regarder » : son triangle suffit.
  final bool tight;
  final double scale;
  final VoidCallback onOpen;

  const _EnRouteTile({
    super.key,
    required this.entry,
    this.focusNode,
    required this.autofocus,
    required this.compact,
    required this.tight,
    required this.scale,
    required this.onOpen,
  });

  /// Ce que dit l'état, à côté de la barre.
  String _state(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final e = entry.entry;
    final progress = e.progress;
    return switch (e.state) {
      MyRequestState.ready => l10n.seerrTagReady,
      MyRequestState.downloading when e.blocked != null => vjodText(
        context,
        fr: 'Pas rangé',
        en: 'Not filed',
        ru: 'Не добавлено',
        zh: '未入库',
      ),
      MyRequestState.downloading when e.episodesIn => vjodText(
        context,
        fr: 'Épisodes rangés',
        en: 'Episodes filed',
        ru: 'Серии добавлены',
        zh: '剧集已入库',
      ),
      MyRequestState.downloading when e.stalled => 'Téléchargement bloqué',
      MyRequestState.downloading => [
        progress == null
            ? l10n.requestStateDownloadingShort
            : '${(progress * 100).round()} %',
        if (e.eta case final eta?) enRouteEtaLabel(eta, DateTime.now()),
      ].where((t) => t.isNotEmpty).join(' · '),
      MyRequestState.approved => l10n.requestStateApproved,
      MyRequestState.pending => l10n.seerrTagRequested,
      MyRequestState.failed => l10n.requestStateFailed,
      MyRequestState.declined => l10n.requestStateDeclined,
    };
  }

  /// « Film · 2024 · 1 h 47 », « Saison 4 · 2024 ».
  String _meta(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final seasons = entry.entry.request.seasons ?? const [];
    return [
      if (!entry.isTv)
        l10n.movie
      else if (seasons.length == 1)
        l10n.seasonNumber(seasons.single.seasonNumber)
      else
        l10n.series,
      ?entry.year,
      if (entry.runtime case final r?)
        r.inHours > 0
            ? '${r.inHours} h ${(r.inMinutes % 60).toString().padLeft(2, '0')}'
            : '${r.inMinutes} min',
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final s = scale;
    final state = entry.entry.state;
    final ready = state == MyRequestState.ready;
    final said = _state(context);
    final meta = _meta(context);
    final why = state == MyRequestState.downloading ? entry.entry.blocked : null;
    final stuck = entry.entry.stalled || why != null;
    final journey = VjodJourneyBar(
      state: state,
      progress: entry.entry.progress,
      stalled: stuck,
      scale: s,
    );
    final bar = why == null
        ? journey
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              journey,
              SizedBox(height: 4 * s),
              Text(
                why,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: vjodInk.withValues(alpha: 0.75),
                  fontSize: 16 * s,
                ),
              ),
            ],
          );
    final thumbW = (ready ? (compact ? 104 : 124) : (compact ? 78 : 74)) * s;
    final thumb = ClipRRect(
      borderRadius: BorderRadius.circular(7 * s),
      child: SizedBox(
        width: thumbW,
        height: thumbW * 9 / 16,
        child: entry.imageUrl == null
            ? ColoredBox(color: AppColorScheme.surfaceVariant)
            : OfflineAwareImage(imageUrl: entry.imageUrl!, fit: BoxFit.cover),
      ),
    );
    final name = Text(
      entry.title,
      maxLines: ready ? 2 : 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: Colors.white,
        fontSize: 18 * s,
        height: 1.2,
        fontWeight: FontWeight.w500,
      ),
    );
    final named = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        name,
        SizedBox(height: 2 * s),
        Text(
          meta,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: vjodInk.withValues(alpha: 0.6),
            fontSize: 16 * s,
          ),
        ),
      ],
    );
    final where = Text(
      said,
      textAlign: TextAlign.end,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: VjodJourneyBar.colorOf(state, stalled: stuck),
        fontSize: 16 * s,
        fontWeight: FontWeight.w600,
      ),
    );

    final Widget inside;
    if (ready) {
      inside = Row(
        children: [
          thumb,
          SizedBox(width: 16 * s),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                name,
                SizedBox(height: 8 * s),
                bar,
              ],
            ),
          ),
          SizedBox(width: 16 * s),
          Container(
            padding: EdgeInsets.fromLTRB(12 * s, 10 * s, 16 * s, 10 * s),
            decoration: BoxDecoration(
              color: vjodInk,
              borderRadius: BorderRadius.circular(8 * s),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.play_arrow_rounded, color: vjodPage, size: 22 * s),
                if (!tight) ...[
                  SizedBox(width: 4 * s),
                  Text(
                    AppLocalizations.of(context).enRouteWatch,
                    style: TextStyle(
                      color: vjodPage,
                      fontSize: 16 * s,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      );
    } else if (compact) {
      inside = Column(
        children: [
          Row(
            children: [
              thumb,
              SizedBox(width: 12 * s),
              Expanded(child: named),
              SizedBox(width: 10 * s),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: 130 * s),
                child: where,
              ),
            ],
          ),
          SizedBox(height: 8 * s),
          bar,
        ],
      );
    } else {
      inside = Row(
        children: [
          thumb,
          SizedBox(width: 18 * s),
          Expanded(flex: 10, child: named),
          SizedBox(width: 18 * s),
          Expanded(flex: 11, child: bar),
          SizedBox(width: 18 * s),
          SizedBox(width: 210 * s, child: where),
        ],
      );
    }

    return Semantics(
      button: true,
      label: [entry.title, meta, said, ?why].join(', '),
      excludeSemantics: true,
      onTap: onOpen,
      child: VjodFocusable(
        focusNode: focusNode,
        autofocus: autofocus,
        onTap: onOpen,
        // Entier à l'écran, anneau et marge compris.
        onFocusChange: (focused) {
          if (focused && PlatformDetection.isTV) {
            unawaited(
              Scrollable.ensureVisible(
                context,
                alignment: 0.5,
                duration: const Duration(milliseconds: 160),
              ),
            );
          }
        },
        builder: (context, focused) => Container(
          padding: EdgeInsets.symmetric(
            horizontal: 14 * s,
            vertical: (ready ? 16 : 10) * s,
          ),
          decoration: BoxDecoration(
            color: const Color(0xFF12131A),
            borderRadius: BorderRadius.circular(10 * s),
            border: Border.all(color: vjodInk.withValues(alpha: 0.12)),
            boxShadow: vjodFocusRing(s, on: focused),
          ),
          child: inside,
        ),
      ),
    );
  }
}

/// VJOD 5.9: when a download should be done, as Radarr or Sonarr guess it:
/// « fini dans 4 min », « fin vers 21:40 », or nothing once it is past.
String enRouteEtaLabel(DateTime eta, DateTime now) {
  final left = eta.difference(now);
  if (left.isNegative) return '';
  if (left.inMinutes < 1) return 'fini dans un instant';
  if (left.inMinutes < 60) return 'fini dans ${left.inMinutes} min';
  final h = eta.hour.toString().padLeft(2, '0');
  final m = eta.minute.toString().padLeft(2, '0');
  // Compare by calendar day: a finish after tomorrow must show its real date,
  // not « demain ». Normalise to midnight so the gap is a day count.
  final today = DateTime(now.year, now.month, now.day);
  final etaDay = DateTime(eta.year, eta.month, eta.day);
  final daysAhead = etaDay.difference(today).inDays;
  if (daysAhead <= 0) return 'fin vers $h:$m';
  if (daysAhead == 1) return 'fin demain vers $h:$m';
  final dd = eta.day.toString().padLeft(2, '0');
  final mo = eta.month.toString().padLeft(2, '0');
  return 'fin le $dd/$mo vers $h:$m';
}
