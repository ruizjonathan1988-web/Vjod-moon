import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import '../../widgets/navigation_layout.dart';
import '../../widgets/offline_aware_image.dart';
import '../../widgets/vjod/vjod_retry.dart';
import '../../widgets/vjod/vjod_widgets.dart';

const _tmdbPoster = 'https://image.tmdb.org/t/p/w342';

/// One title on its way, with what the list shows of it.
class _EnRouteEntry {
  final MyRequestEntry entry;
  final String title;
  final String? posterUrl;
  final String? year;
  final Duration? runtime;

  const _EnRouteEntry({
    required this.entry,
    required this.title,
    this.posterUrl,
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

      // VJOD 5.9: where each download really is, read live from Radarr and
      // Sonarr through Ma TV, instead of waiting for Seerr's next scan.
      if (MaTvClient().isConfigured) {
        final live = await MaTvClient().downloads();
        if (live != null) entries = applyLiveDownloads(entries, live);
      }

      // En route shows what is still on its way. A title that has arrived is
      // no longer en route, so it drops off here as soon as it is ready,
      // instead of lingering. It stays on the home "Mes demandes" row.
      entries = [
        for (final e in entries)
          if (e.state != MyRequestState.ready) e,
      ];

      final previous = {
        for (final e in _entries ?? const <_EnRouteEntry>[]) e.entry.key: e,
      };
      // La liste s'affiche tout de suite avec les titres connus ; les
      // affiches suivent.
      if (_entries == null && mounted) {
        setState(() => _entries = [
              for (final e in entries)
                previous[e.key] ?? _EnRouteEntry(entry: e, title: e.media.title ?? e.media.name ?? ''),
            ]);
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

  /// Title and poster come from the details, which a request doesn't carry.
  /// A title already drawn keeps them rather than fetching them again.
  Future<_EnRouteEntry> _enrich(
    SeerrRepository repo,
    MyRequestEntry e,
    _EnRouteEntry? known,
  ) async {
    if (known != null && known.posterUrl != null) {
      return _EnRouteEntry(
        entry: e,
        title: known.title,
        posterUrl: known.posterUrl,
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
          posterUrl: d.posterPath == null ? null : '$_tmdbPoster${d.posterPath}',
          year: d.firstAirDate == null || d.firstAirDate!.length < 4
              ? null
              : d.firstAirDate!.substring(0, 4),
        );
      }
      final d = await repo.getMovieDetails(tmdbId);
      return _EnRouteEntry(
        entry: e,
        title: d.title,
        posterUrl: d.posterPath == null ? null : '$_tmdbPoster${d.posterPath}',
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
        child: _buildBody(context),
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
    final s = isMobile ? 0.8 : (MediaQuery.sizeOf(context).width / 1280).clamp(0.6, 1.2);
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
          Text(
            l10n.enRouteTitle.toUpperCase(),
            style: vjodDisplay(48 * s),
          ),
          Text(
            // À la place du sous-titre : rien ne bouge en dessous.
            _misses >= _missesToSay && since != null
                ? vjodText(
                    context,
                    fr: 'Seerr ne répond pas : liste de ${since.hour} h ${since.minute.toString().padLeft(2, '0')}.',
                    en: 'Seerr isn\'t answering: list from ${since.hour}:${since.minute.toString().padLeft(2, '0')}.',
                    ru: 'Seerr не отвечает: список от ${since.hour}:${since.minute.toString().padLeft(2, '0')}.',
                    zh: 'Seerr 没有响应：列表更新于 ${since.hour}:${since.minute.toString().padLeft(2, '0')}。',
                  )
                : l10n.enRouteSubtitle,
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
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: VjodRetry(
                  message: l10n.enRouteFailed,
                  autofocus: isTv,
                  focusNode: _retryFocus,
                  onRetry: _retry,
                ),
              ),
            )
          : const Center(child: CircularProgressIndicator());
    } else if (entries.isEmpty) {
      content = _Message(text: l10n.enRouteEmpty);
    } else {
      content = ListView.separated(
        padding: EdgeInsets.fromLTRB(left, 0, left, 32),
        itemCount: entries.length,
        separatorBuilder: (_, _) => const SizedBox(height: 12),
        itemBuilder: (context, i) => _EnRouteTile(
          entry: entries[i],
          focusNode: i == 0 ? _firstFocus : null,
          autofocus: i == 0 && isTv,
          compact: isMobile,
          onOpen: () => _open(entries[i]),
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
}

class _Message extends StatelessWidget {
  final String text;
  const _Message({required this.text});

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(
          color: AppColorScheme.onBackground.withValues(alpha: 0.7),
          fontSize: 17,
        ),
      ),
    ),
  );
}

class _EnRouteTile extends StatefulWidget {
  final _EnRouteEntry entry;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool compact;
  final VoidCallback onOpen;

  const _EnRouteTile({
    required this.entry,
    this.focusNode,
    required this.autofocus,
    required this.compact,
    required this.onOpen,
  });

  @override
  State<_EnRouteTile> createState() => _EnRouteTileState();
}

class _EnRouteTileState extends State<_EnRouteTile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final e = widget.entry;
    final state = e.entry.state;
    final progress = e.entry.progress;
    final ink = AppColorScheme.onBackground;
    final (label, color) = switch (state) {
      MyRequestState.ready => (l10n.seerrTagReady, AppColorScheme.statusAvailable),
      MyRequestState.downloading when e.entry.stalled => (
        'Téléchargement bloqué',
        AppColorScheme.statusError,
      ),
      MyRequestState.downloading => (
        [
          progress == null
              ? l10n.requestStateDownloadingShort
              : l10n.requestStateDownloading((progress * 100).round()),
          if (e.entry.eta case final eta?) enRouteEtaLabel(eta, DateTime.now()),
        ].where((t) => t.isNotEmpty).join(' · '),
        AppColorScheme.statusDownloading,
      ),
      MyRequestState.approved => (
        l10n.requestStateApproved,
        AppColorScheme.statusRequested,
      ),
      MyRequestState.pending => (
        l10n.requestStatePending,
        AppColorScheme.statusPending,
      ),
      MyRequestState.failed || MyRequestState.declined => (
        l10n.requestStateFailed,
        AppColorScheme.statusError,
      ),
    };
    // How far along the whole journey is: asked, approved, downloading, in.
    final journey = switch (state) {
      MyRequestState.ready => 1.0,
      MyRequestState.downloading => 0.35 + 0.6 * (progress ?? 0),
      MyRequestState.approved => 0.25,
      MyRequestState.pending => 0.1,
      MyRequestState.failed || MyRequestState.declined => 0.0,
    };
    final meta = [
      ?e.year,
      e.isTv ? l10n.series : l10n.movie,
      if (e.runtime case final r?)
        r.inHours > 0
            ? '${r.inHours} h ${(r.inMinutes % 60).toString().padLeft(2, '0')}'
            : '${r.inMinutes} min',
    ].join(' · ');
    final posterW = widget.compact ? 64.0 : 92.0;
    final ready = state == MyRequestState.ready;

    return Focus(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      onFocusChange: (f) => setState(() => _focused = f),
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent &&
            (event.logicalKey == LogicalKeyboardKey.select ||
                event.logicalKey == LogicalKeyboardKey.enter)) {
          widget.onOpen();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: widget.onOpen,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppColorScheme.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: _focused ? ink : Colors.transparent,
              width: 3,
            ),
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: SizedBox(
                  width: posterW,
                  height: posterW * 1.5,
                  child: e.posterUrl == null
                      ? ColoredBox(color: AppColorScheme.surfaceVariant)
                      : OfflineAwareImage(
                          imageUrl: e.posterUrl!,
                          fit: BoxFit.cover,
                        ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      e.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: ink,
                        fontSize: widget.compact ? 16 : 20,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    if (meta.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        meta,
                        style: TextStyle(
                          color: ink.withValues(alpha: 0.6),
                          fontSize: widget.compact ? 13 : 15,
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(
                        value: journey,
                        minHeight: 6,
                        backgroundColor: ink.withValues(alpha: 0.12),
                        valueColor: AlwaysStoppedAnimation(color),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: color,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            label,
                            style: TextStyle(
                              color: color,
                              fontSize: widget.compact ? 13 : 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (ready && !widget.compact) ...[
                const SizedBox(width: 16),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: ink,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.play_arrow_rounded,
                        color: AppColorScheme.background,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        l10n.enRouteWatch,
                        style: TextStyle(
                          color: AppColorScheme.background,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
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
