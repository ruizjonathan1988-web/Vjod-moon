import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../data/repositories/seerr_repository.dart';
import '../../../data/services/seerr/for_you_service.dart';
import '../../../data/services/seerr/seerr_api_models.dart';
import '../../../data/services/sport/sport_hub.dart';
import '../../../data/services/sport/sportarr_client.dart' as arr;
import '../../../l10n/app_localizations.dart';
import '../../../preference/preference_constants.dart';
import '../../../preference/user_preferences.dart';
import '../../../util/platform_detection.dart';
import '../../../util/vjod_text.dart';
import '../../navigation/destinations.dart';
import '../../widgets/navigation_layout.dart';
import '../../widgets/offline_aware_image.dart';
import '../../widgets/vjod/vjod_card_lines.dart';
import '../../widgets/vjod/vjod_retry.dart';
import '../../widgets/vjod/vjod_widgets.dart';
import '../../navigation/tab_scroll_memory.dart';

const _tmdbPoster = 'https://image.tmdb.org/t/p/w342';

class _Coming {
  final SeerrDiscoverItem? item;
  final bool isTv;
  final DateTime date;

  /// VJOD 5.34 : un événement suivi par Sportarr (match, combat, Grand Prix).
  final arr.SportEvent? event;

  const _Coming(SeerrDiscoverItem this.item, this.isTv, this.date) : event = null;
  _Coming.sport(arr.SportEvent this.event)
      : item = null,
        isTv = false,
        date = event.date;

  bool get isSport => event != null;
  String get title => event?.title ?? item?.title ?? item?.name ?? '';
  String? get posterUrl {
    if (event != null) return event!.imageUrl;
    final p = item?.posterPath;
    return p == null ? null : '$_tmdbPoster$p';
  }
}

/// Bientôt's filters, in the order shown: Tout, Films, Séries, then Sport
/// when Sportarr is linked. A pure function, tested.
bool bientotShows({required int filter, required bool isTv, required bool isSport}) => switch (filter) {
  0 => true,
  1 => !isTv && !isSport,
  2 => isTv,
  _ => isSport,
};

/// Bientôt, as in the mock-up: what comes out in the months ahead, month by
/// month, each with its date and a press to ask for it before it's out.
class BientotScreen extends StatefulWidget {
  const BientotScreen({super.key});

  @override
  State<BientotScreen> createState() => _BientotScreenState();
}

class _BientotScreenState extends State<BientotScreen> {

  void _onRequested() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    ForYouService.instance.requestedChanges.removeListener(_onRequested);
    _tabScroll.dispose();
    super.dispose();
  }

  late final ScrollController _tabScroll = TabScrollMemory.controller('bientot');
  List<_Coming>? _all;
  List<_Coming> _sport = const [];

  /// Seerr, or Sportarr, left something unanswered.
  bool _failed = false;
  bool _sportFailed = false;
  int _filter = 0;

  /// Une réponse est attendue : une page vide ne dit pas encore « rien ».
  bool _loading = false, _sportLoading = false;

  late final arr.SportarrClient? _arr =
      GetIt.instance.isRegistered<arr.SportarrClient>() ? GetIt.instance<arr.SportarrClient>() : null;
  bool get _sportOn => (_arr?.isConfigured ?? false) && sportTabVisible();

  @override
  void initState() {
    super.initState();
    ForYouService.instance.requestedChanges.addListener(_onRequested);
    unawaited(_load());
    unawaited(_loadSport());
  }

  /// The events Sportarr follows, from today on: one calendar for films,
  /// series and sport.
  Future<void> _loadSport() async {
    final client = _arr;
    if (client == null || !_sportOn) return;
    _sportLoading = true;
    try {
      final events = await client.upcoming();
      final today = DateTime.now();
      final start = DateTime(today.year, today.month, today.day);
      final list = [
        for (final e in events)
          if (!e.date.isBefore(start)) _Coming.sport(e),
      ];
      _sportLoading = false;
      if (mounted) setState(() => _sport = list);
    } catch (e) {
      debugPrint('[Bientot] Sportarr: $e');
      _sportLoading = false;
      if (mounted) setState(() => _sportFailed = true);
    }
  }

  void _retry() {
    final seerr = _failed, sport = _sportFailed;
    setState(() => _failed = _sportFailed = false);
    if (seerr) unawaited(_load());
    if (sport) unawaited(_loadSport());
  }

  void _pickFilter(int i) {
    setState(() => _filter = i);
    if (_failed || _sportFailed) _retry();
  }

  Future<void> _load() async {
    _loading = true;
    try {
      final repo = await GetIt.instance.getAsync<SeerrRepository>();
      await repo.ensureInitialized();
      if (!repo.isAvailable) throw StateError('Seerr unavailable');
      // A page that didn't come leaves the five others on screen.
      Future<SeerrDiscoverPage?> orNull(Future<SeerrDiscoverPage> page) =>
          page.then<SeerrDiscoverPage?>((p) => p, onError: (Object _) => null);
      final pages = await Future.wait([
        for (var p = 1; p <= 3; p++) ...[
          orNull(repo.getUpcomingMovies(page: p)),
          orNull(repo.getUpcomingTv(page: p)),
        ],
      ]);
      if (pages.every((page) => page == null)) {
        throw StateError('Seerr unavailable');
      }
      final today = DateTime.now();
      final start = DateTime(today.year, today.month, today.day);
      final seen = <String>{};
      final all = <_Coming>[];
      for (final (i, page) in pages.indexed) {
        final isTv = i.isOdd;
        for (final item in page?.results ?? const <SeerrDiscoverItem>[]) {
          if (item.adult) continue;
          final raw = isTv ? item.firstAirDate : item.releaseDate;
          final date = raw == null ? null : DateTime.tryParse(raw);
          if (date == null || date.isBefore(start)) continue;
          if (!seen.add('${isTv ? 'tv' : 'movie'}:${item.id}')) continue;
          all.add(_Coming(item, isTv, date));
        }
      }
      all.sort((a, b) => a.date.compareTo(b.date));
      if (!mounted) return;
      setState(() {
        _loading = false;
        _all = all;
        _failed = pages.contains(null);
      });
    } catch (e) {
      debugPrint('[Bientot] Failed to load upcoming titles: $e');
      if (mounted) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
    }
  }

  void _open(_Coming c) {
    final item = c.item;
    if (item == null) {
      context.navigateTopLevel(Destinations.sport);
      return;
    }
    context.push(
      Destinations.seerrMedia(
        '${item.id}',
        mediaType: c.isTv ? 'tv' : 'movie',
        title: c.title,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColorScheme.background,
      body: NavigationLayout(
        activeRoute: Destinations.bientot,
        child: LayoutBuilder(builder: _buildBody),
      ),
    );
  }

  Widget _buildBody(BuildContext context, BoxConstraints box) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final prefs = GetIt.instance<UserPreferences>();
    final isMobile = PlatformDetection.useMobileUi;
    final width = MediaQuery.sizeOf(context).width;
    final s = isMobile ? 0.8 : (width / 1280).clamp(0.6, 1.2);
    final navbarIsTop =
        prefs.get(UserPreferences.navbarPosition) == NavbarPosition.top;
    final navbarHeight = navbarIsTop
        ? (PlatformDetection.isTV ? 95.0 : (isMobile ? 60.0 : 80.0))
        : 0.0;
    final left = isMobile ? 16.0 : 64 * s;
    final top = MediaQuery.paddingOf(context).top + navbarHeight + 12;

    final all = _all == null && _sport.isEmpty
        ? null
        : ([...?_all, ..._sport]..sort((a, b) => a.date.compareTo(b.date)));
    final shown = all == null
        ? const <_Coming>[]
        : [
            for (final c in all)
              if (bientotShows(filter: _filter, isTv: c.isTv, isSport: c.isSport)) c,
          ];
    final months = <String, List<_Coming>>{};
    for (final c in shown) {
      final key = DateFormat.yMMMM(locale).format(c.date);
      (months[key] ??= []).add(c);
    }

    final header = Padding(
      padding: EdgeInsets.fromLTRB(left, top, left, 16 * s),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 20 * s,
        runSpacing: 10,
        children: [
          Text(
            l10n.vjodTabSoon.toUpperCase(),
            style: vjodDisplay(48 * s),
          ),
          VjodSegmented(
            scale: s,
            options: [
              l10n.all,
              l10n.vjodTabMovies,
              l10n.vjodTabSeries,
              if (_sportOn) vjodText(context, fr: 'Sport', en: 'Sport', ru: 'Спорт', zh: '体育'),
            ],
            selected: _filter,
            onSelect: _pickFilter,
          ),
          Text(
            l10n.vjodSoonHint,
            style: TextStyle(
              color: vjodInk.withValues(alpha: 0.55),
              fontSize: 17 * s,
            ),
          ),
        ],
      ),
    );

    Widget content;
    if (all == null) {
      content = _failed
          ? Center(
              child: VjodRetry(
                message: l10n.enRouteFailed,
                onRetry: _retry,
                scale: s,
                autofocus: PlatformDetection.isTV,
              ),
            )
          : const Center(child: CircularProgressIndicator());
    } else {
      final cardW = 165 * s * (isMobile ? 1.0 : 1);
      // What the chosen filter is missing, said under what did come.
      final missing = _failed && _filter != 3
          ? l10n.enRouteFailed
          : _sportFailed && (_filter == 0 || _filter == 3)
          ? vjodText(
              context,
              fr: 'Impossible de joindre Sportarr pour le moment.',
              en: 'Sportarr can\'t be reached right now.',
              ru: 'Sportarr сейчас недоступен.',
              zh: '暂时无法连接 Sportarr。',
            )
          : null;
      content = VjodCardPage(
        controller: _tabScroll,
        margin: left,
        parts: [
          for (final (m, entry) in months.entries.indexed) ...[
            Padding(
              padding: EdgeInsets.only(top: m == 0 ? 0 : 24 * s, bottom: 10 * s),
              child: Text(
                entry.key.isEmpty
                    ? entry.key
                    : entry.key[0].toUpperCase() + entry.key.substring(1),
                style: TextStyle(
                  color: vjodInk,
                  fontSize: 22 * s,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            VjodCardLines(
              width: box.maxWidth - 2 * left,
              cardWidth: cardW,
              spacing: 15 * s,
              runSpacing: 18 * s,
              count: entry.value.length,
              card: (i) {
                final c = entry.value[i];
                return _ComingCard(
                  coming: c,
                  width: cardW,
                  scale: s,
                  autofocus: m == 0 && i == 0 && PlatformDetection.isTV,
                  dateLabel: DateFormat.MMMd(locale)
                      .format(c.date)
                      .toUpperCase(),
                  onTap: () => _open(c),
                );
              },
            ),
          ],
          if (shown.isEmpty && missing == null)
            Padding(
              padding: EdgeInsets.only(top: 24 * s),
              child: Align(
                alignment: Alignment.centerLeft,
                child: (_loading && _filter != 3) ||
                        (_sportLoading && (_filter == 0 || _filter == 3))
                    ? const CircularProgressIndicator()
                    : Text(
                        vjodText(
                          context,
                          fr: 'Rien à venir pour le moment.',
                          en: 'Nothing coming up right now.',
                          ru: 'Пока ничего не ожидается.',
                          zh: '目前没有即将上映的内容。',
                        ),
                        style: TextStyle(
                          color: vjodInk.withValues(alpha: 0.6),
                          fontSize: 16 * s,
                        ),
                      ),
              ),
            ),
          if (missing != null)
            Padding(
              padding: EdgeInsets.only(top: 24 * s),
              child: Align(
                alignment: Alignment.centerLeft,
                child: VjodRetry(
                  message: missing,
                  onRetry: _retry,
                  scale: s,
                  alignment: CrossAxisAlignment.start,
                ),
              ),
            ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [header, Expanded(child: content)],
    );
  }
}

class _ComingCard extends StatelessWidget {
  final _Coming coming;
  final double width;
  final double scale;
  final bool autofocus;
  final String dateLabel;
  final VoidCallback onTap;

  const _ComingCard({
    required this.coming,
    required this.width,
    required this.scale,
    required this.autofocus,
    required this.dateLabel,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final s = scale;
    final item = coming.item;
    final status = item == null
        ? null
        : ForYouService.instance.shownStatus(
            item.mediaInfo?.status,
            coming.isTv ? 'tv' : 'movie',
            item.id,
          );
    final (label, color) = coming.isSport
        ? (
            coming.event!.hasFile
                ? l10n.seerrTagReady
                : vjodText(context, fr: 'Arrive tout seul', en: 'Comes by itself', ru: 'Придёт сам', zh: '自动获取'),
            coming.event!.hasFile ? AppColorScheme.statusAvailable : AppColorScheme.statusRequested,
          )
        : switch (status) {
      SeerrMediaStatus.available ||
      SeerrMediaStatus.partiallyAvailable => (
        l10n.seerrTagReady,
        AppColorScheme.statusAvailable,
      ),
      SeerrMediaStatus.pending ||
      SeerrMediaStatus.processing => (
        l10n.seerrTagRequested,
        AppColorScheme.statusRequested,
      ),
      _ => (l10n.vjodToRequest, AppColorScheme.accent),
    };
    final poster = coming.posterUrl;
    return VjodFocusable(
      autofocus: autofocus,
      onTap: onTap,
      builder: (context, focused) => SizedBox(
        width: width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              height: width * 1.5,
              decoration: BoxDecoration(
                color: AppColorScheme.surface,
                borderRadius: BorderRadius.circular(4),
                boxShadow: vjodFocusRing(s, on: focused),
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (poster != null && poster.isNotEmpty)
                    OfflineAwareImage(
                      imageUrl: poster,
                      fit: BoxFit.cover,
                    )
                  else if (coming.isSport)
                    // No picture yet: the competition's name, in VJOD's face.
                    Padding(
                      padding: EdgeInsets.all(10 * s),
                      child: Align(
                        alignment: Alignment.bottomLeft,
                        child: Text(
                          (coming.event!.leagueName ?? coming.title).toUpperCase(),
                          maxLines: 4,
                          style: vjodDisplay(22 * s),
                        ),
                      ),
                    ),
                  Positioned(
                    left: 0,
                    top: 0,
                    child: Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: 8 * s,
                        vertical: 4 * s,
                      ),
                      color: const Color(0xD90B0B0D),
                      child: Text(
                        dateLabel,
                        style: vjodDisplay(17 * s),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(height: 6 * s),
            Row(
              children: [
                Container(
                  width: 7 * s,
                  height: 7 * s,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                ),
                SizedBox(width: 6 * s),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: color == AppColorScheme.accent
                          ? vjodInk
                          : color,
                      fontSize: 15 * s,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            Text(
              coming.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: vjodInk.withValues(alpha: 0.7),
                fontSize: 14 * s,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
