// VJOD 5.33 : « Direct », la TV et le Replay au même endroit, au style de
// Films et Séries : le grand titre, les filtres en pilules, puis des rangées
// de cartes. Le guide, la liste des chaînes et tout le replay restent à un
// appui (boutons du haut) : rien de ce qui existait n'est perdu.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../data/services/vjod/direct_hub.dart';
import '../../../data/services/vjod/ma_tv.dart';
import '../../../data/services/vjod/ma_tv_replay.dart';
import '../../../preference/preference_constants.dart';
import '../../../preference/user_preferences.dart';
import '../../../util/platform_detection.dart';
import '../../navigation/destinations.dart';
import '../../widgets/navigation_layout.dart';
import '../../widgets/vjod/vjod_widgets.dart';
import 'ma_tv_player_screen.dart';
import 'ma_tv_replay_screen.dart' show playReplay;
import 'ma_tv_widgets.dart' show maTvRoute;

class DirectScreen extends StatefulWidget {
  const DirectScreen({super.key});

  @override
  State<DirectScreen> createState() => _DirectScreenState();
}

class _DirectScreenState extends State<DirectScreen> {
  final _client = MaTvClient();
  DirectFilter _filter = DirectFilter.all;

  /// Favourites and recent channels, else the first theme: what « En ce
  /// moment » and « Juste après » are drawn from.
  List<MaTvChannel> _mine = const [];
  List<MaTvCategory> _themes = const [];
  int _theme = 0;
  List<MaTvChannel> _themeChans = const [];
  bool _themeLoading = false;
  int _themeRequest = 0;
  List<ReplayItem> _catchUp = const [];
  Map<String, String> _replayNames = const {};
  bool _loading = true;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    unawaited(_loadReplay());
    // What is on changes: the cards follow, once a minute.
    _tick = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) unawaited(_refreshMine());
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final saved = await _client.categoriesSaved();
    if (saved != null && mounted) _setThemes(saved);
    final cats = await _client.categories();
    if (!mounted) return;
    if (cats != null) _setThemes(cats);
    await _refreshMine();
    if (_themes.isNotEmpty) await _openTheme(_theme);
    if (mounted) setState(() => _loading = false);
  }

  void _setThemes(List<MaTvCategory> server) {
    setState(() {
      _themes = directThemes(
        server,
        hasFavorites: MaTvMemory.favorites.isNotEmpty,
        hasRecent: MaTvMemory.recent.isNotEmpty,
      );
      if (_theme >= _themes.length) _theme = 0;
    });
  }

  Future<void> _refreshMine() async {
    final ids = <String>{...MaTvMemory.favorites, ...MaTvMemory.recent}.toList();
    List<MaTvChannel>? chans;
    if (ids.isNotEmpty) chans = await _client.channelsByIds(ids);
    // Nothing chosen yet: the first theme (usually the general channels).
    if ((chans == null || chans.isEmpty) && _themes.isNotEmpty) {
      final first = _themes.firstWhere((c) => c.kind != 'fav' && c.kind != 'recent', orElse: () => _themes.first);
      chans = await _client.channels(first.id);
    }
    if (!mounted || chans == null) return;
    setState(() => _mine = chans!);
  }

  Future<void> _openTheme(int i) async {
    if (i < 0 || i >= _themes.length) return;
    final request = ++_themeRequest;
    final c = _themes[i];
    setState(() {
      _theme = i;
      _themeLoading = true;
    });
    List<MaTvChannel>? chans;
    if (c.kind == 'fav' || c.kind == 'recent') {
      chans = await _client.channelsByIds(c.kind == 'fav' ? MaTvMemory.favorites : MaTvMemory.recent);
    } else {
      chans = await _client.channelsSaved(c.id);
      if (mounted && request == _themeRequest && chans != null && chans.isNotEmpty) {
        setState(() => _themeChans = chans!.take(40).toList());
      }
      chans = await _client.channels(c.id);
    }
    if (!mounted || request != _themeRequest) return;
    setState(() {
      _themeChans = (chans ?? const <MaTvChannel>[]).take(40).toList();
      _themeLoading = false;
    });
  }

  Future<void> _loadReplay() async {
    final kids = GetIt.instance.isRegistered<UserPreferences>() &&
        GetIt.instance<UserPreferences>().get(UserPreferences.kidsModeEnabled);
    final replay = MaTvReplay();
    final saved = await replay.pageSaved(kids: kids);
    if (saved != null && mounted) _setReplay(saved);
    final page = await replay.page(kids: kids);
    if (page != null && mounted) _setReplay(page);
  }

  void _setReplay(ReplayPage p) {
    final seen = <String>{};
    final items = <ReplayItem>[
      for (final e in [...p.hero, for (final r in p.rows) ...r.items])
        if (seen.add(e.id)) e,
    ];
    setState(() {
      _catchUp = items.take(24).toList();
      _replayNames = {for (final c in p.channels) c.chan: c.name};
    });
  }

  Future<void> _play(List<MaTvChannel> list, int index, {MaTvCategory? cat}) async {
    await Navigator.of(context, rootNavigator: true).push(
      maTvRoute<void>(
        (_) => MaTvPlayerScreen(
          channels: list,
          startIndex: index,
          categoryId: cat?.id ?? 'all',
          categoryLabel: cat?.label ?? '',
          categories: [for (final c in _themes) if (c.kind != 'fav' && c.kind != 'recent') c],
        ),
      ),
    );
    if (mounted) unawaited(_refreshMine());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColorScheme.background,
      body: NavigationLayout(
        activeRoute: Destinations.direct,
        child: _body(context),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final prefs = GetIt.instance<UserPreferences>();
    final isMobile = PlatformDetection.useMobileUi;
    final width = MediaQuery.sizeOf(context).width;
    final s = isMobile ? 0.8 : (width / 1280).clamp(0.6, 1.2);
    final navbarIsTop = prefs.get(UserPreferences.navbarPosition) == NavbarPosition.top;
    final navbarHeight = navbarIsTop ? (PlatformDetection.isTV ? 95.0 : (isMobile ? 60.0 : 80.0)) : 0.0;
    final left = isMobile ? 16.0 : 64 * s;
    final top = MediaQuery.paddingOf(context).top + navbarHeight + 12;
    final now = DateTime.now();
    final hm = DateFormat.Hm();
    // Wide cards: three and a bit across a TV, under two on a phone.
    final cardW = isMobile ? (width - 2 * left) * 0.62 : 300 * s;
    final chanW = isMobile ? (width - 2 * left) * 0.44 : 220 * s;

    final nowRow = directNowRow(_mine, now);
    final nextRow = directNextRow(_mine, now);

    final header = Padding(
      padding: EdgeInsets.fromLTRB(left, top, left, 8 * s),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 20 * s,
        runSpacing: 10,
        children: [
          Text('DIRECT', style: vjodDisplay(48 * s)),
          VjodSegmented(
            scale: s,
            options: const ['Tout', 'En ce moment', 'Rattraper', 'Chaînes'],
            selected: _filter.index,
            onSelect: (i) => setState(() => _filter = DirectFilter.values[i]),
          ),
          VjodFocusable(
            onTap: () => context.go(Destinations.liveTvGuide),
            builder: (context, focused) => VjodButton(
              label: 'Guide et chaînes',
              icon: Icons.view_list_rounded,
              light: focused,
              compact: isMobile,
              scale: s,
              onTap: () => context.go(Destinations.liveTvGuide),
            ),
          ),
          VjodFocusable(
            onTap: () => context.go(Destinations.replay),
            builder: (context, focused) => VjodButton(
              label: 'Tout le replay',
              icon: Icons.replay_rounded,
              light: focused,
              compact: isMobile,
              scale: s,
              onTap: () => context.go(Destinations.replay),
            ),
          ),
        ],
      ),
    );

    final lead = Padding(
      padding: EdgeInsets.fromLTRB(left, 0, left, 6 * s),
      child: Text(
        'La télé et le replay au même endroit.',
        style: TextStyle(color: vjodInk.withValues(alpha: 0.55), fontSize: 17 * s),
      ),
    );

    final rows = <Widget>[];
    var first = true;
    bool takeFocus() {
      final f = first && PlatformDetection.isTV;
      first = false;
      return f;
    }

    if (directShowsNow(_filter) && nowRow.isNotEmpty) {
      rows.add(_Row(
        title: 'En ce moment',
        scale: s,
        left: left,
        children: [
          for (final (i, c) in nowRow.indexed)
            _Card(
              width: cardW,
              scale: s,
              autofocus: i == 0 && takeFocus(),
              image: c.now!.image.isNotEmpty ? c.now!.image : null,
              logo: c.logo,
              fallback: c.name,
              corner: '${c.number} · ${c.name}',
              live: true,
              progress: directProgress(c.now!, now),
              status: '${c.name} · ${directRemaining(c.now!, now)}',
              statusColor: const Color(0xFFFF5A5F),
              title: c.now!.title,
              onTap: () => _play(nowRow, i),
            ),
        ],
      ));
    }
    if (directShowsNext(_filter) && nextRow.isNotEmpty) {
      rows.add(_Row(
        title: 'Juste après',
        scale: s,
        left: left,
        children: [
          for (final (i, c) in nextRow.indexed)
            _Card(
              width: cardW,
              scale: s,
              autofocus: i == 0 && takeFocus(),
              image: c.next!.image.isNotEmpty ? c.next!.image : null,
              logo: c.logo,
              fallback: c.name,
              corner: '${c.number} · ${c.name}',
              status: 'À ${hm.format(c.next!.start)} sur ${c.name}',
              statusColor: AppColorScheme.statusRequested,
              title: c.next!.title,
              onTap: () => _play(nextRow, i),
            ),
        ],
      ));
    }
    if (directShowsCatchUp(_filter) && _catchUp.isNotEmpty) {
      rows.add(_Row(
        title: 'Rattraper',
        scale: s,
        left: left,
        children: [
          for (final (i, e) in _catchUp.indexed)
            _Card(
              width: cardW,
              scale: s,
              autofocus: i == 0 && takeFocus(),
              image: e.image.isNotEmpty ? e.image : null,
              fallback: e.show,
              corner: 'REPLAY · ${_replayNames[e.chan] ?? e.chan}',
              status: 'Replay · ${e.dayLabel}',
              statusColor: AppColorScheme.statusAvailable,
              title: e.show,
              onTap: () => unawaited(playReplay(context, e)),
            ),
          _Card(
            width: cardW,
            scale: s,
            fallback: 'TOUT LE REPLAY →',
            status: 'Chaîne par chaîne, par catégorie',
            statusColor: vjodInk.withValues(alpha: 0.6),
            title: 'Tout le replay',
            onTap: () => context.go(Destinations.replay),
          ),
        ],
      ));
    }
    if (directShowsChannels(_filter) && _themes.isNotEmpty) {
      final cat = _themes[_theme];
      rows.add(Padding(
        padding: EdgeInsets.only(top: 22 * s),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(left, 0, left, 10 * s),
              child: Text('Choisir une chaîne', style: TextStyle(color: vjodInk, fontSize: 24 * s, fontWeight: FontWeight.w700)),
            ),
            SizedBox(
              height: 52 * s,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: EdgeInsets.symmetric(horizontal: left),
                children: [
                  for (final (i, t) in _themes.indexed)
                    Padding(
                      padding: EdgeInsets.only(right: 10 * s),
                      child: VjodFocusable(
                        autofocus: i == 0 && takeFocus(),
                        onTap: () => unawaited(_openTheme(i)),
                        builder: (context, focused) => _Chip(
                          label: t.label,
                          selected: i == _theme,
                          focused: focused,
                          scale: s,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            SizedBox(height: 12 * s),
            if (_themeLoading && _themeChans.isEmpty)
              Padding(
                padding: EdgeInsets.symmetric(horizontal: left, vertical: 20 * s),
                child: const CircularProgressIndicator(),
              )
            else
              _Row(
                title: null,
                scale: s,
                left: left,
                children: [
                  for (final (i, c) in _themeChans.indexed)
                    _Card(
                      width: chanW,
                      scale: s,
                      logo: c.logo,
                      fallback: c.name,
                      corner: '${c.number}',
                      live: c.now != null,
                      progress: c.now == null ? null : directProgress(c.now!, now),
                      status: c.now?.title ?? 'Programme non annoncé',
                      statusColor: c.now == null ? vjodInk.withValues(alpha: 0.5) : const Color(0xFFFF5A5F),
                      title: '${c.number} · ${c.name}',
                      onTap: () => _play(_themeChans, i, cat: cat),
                    ),
                ],
              ),
          ],
        ),
      ));
    }

    final Widget content;
    if (rows.isEmpty) {
      content = Center(
        child: _loading
            ? const CircularProgressIndicator()
            : Text(
                _client.isConfigured ? 'Rien à montrer pour le moment.' : 'Ma TV n’est pas reliée.',
                style: TextStyle(color: vjodInk.withValues(alpha: 0.7), fontSize: 18 * s),
              ),
      );
    } else {
      content = ListView(
        padding: EdgeInsets.only(bottom: 40 * s),
        children: rows,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [header, lead, Expanded(child: content)],
    );
  }
}

class _Row extends StatelessWidget {
  final String? title;
  final double scale;
  final double left;
  final List<Widget> children;

  const _Row({required this.title, required this.scale, required this.left, required this.children});

  @override
  Widget build(BuildContext context) {
    final s = scale;
    return Padding(
      padding: EdgeInsets.only(top: title == null ? 0 : 22 * s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null)
            Padding(
              padding: EdgeInsets.fromLTRB(left, 0, left, 10 * s),
              child: Text(title!, style: TextStyle(color: vjodInk, fontSize: 24 * s, fontWeight: FontWeight.w700)),
            ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            padding: EdgeInsets.symmetric(horizontal: left, vertical: 6 * s),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final c in children) Padding(padding: EdgeInsets.only(right: 16 * s), child: c),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  final String label;
  final bool selected;
  final bool focused;
  final double scale;

  const _Chip({required this.label, required this.selected, required this.focused, required this.scale});

  @override
  Widget build(BuildContext context) {
    final s = scale;
    final light = selected || focused;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      height: 46 * s,
      padding: EdgeInsets.symmetric(horizontal: 20 * s),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: light ? vjodInk : vjodButton,
        borderRadius: BorderRadius.circular(999),
        boxShadow: vjodFocusRing(s, on: focused),
      ),
      child: Text(
        label,
        style: TextStyle(color: light ? vjodPage : vjodInk, fontSize: 17 * s, fontWeight: FontWeight.w700),
      ),
    );
  }
}

/// A wide card: the picture (or the channel's logo, or its name in VJOD's
/// face), a corner label, a progress bar for what is on, then a coloured dot
/// with what it is and the title, as under Films' posters.
class _Card extends StatelessWidget {
  final double width;
  final double scale;
  final bool autofocus;
  final String? image;
  final String? logo;
  final String fallback;
  final String? corner;
  final bool live;
  final double? progress;
  final String status;
  final Color statusColor;
  final String title;
  final VoidCallback onTap;

  const _Card({
    required this.width,
    required this.scale,
    this.autofocus = false,
    this.image,
    this.logo,
    required this.fallback,
    this.corner,
    this.live = false,
    this.progress,
    required this.status,
    required this.statusColor,
    required this.title,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final s = scale;
    Widget picture;
    if (image != null) {
      picture = Image.network(image!, fit: BoxFit.cover, errorBuilder: (_, _, _) => _name(s));
    } else if (logo != null && logo!.isNotEmpty) {
      picture = Padding(
        padding: EdgeInsets.all(24 * s),
        child: Image.network(logo!, fit: BoxFit.contain, errorBuilder: (_, _, _) => _name(s)),
      );
    } else {
      picture = _name(s);
    }
    return VjodFocusable(
      autofocus: autofocus,
      onTap: onTap,
      onFocusChange: (f) {
        if (f) {
          Scrollable.ensureVisible(context, alignment: 0.5, duration: const Duration(milliseconds: 160));
        }
      },
      builder: (context, focused) => SizedBox(
        width: width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              height: width * 9 / 16,
              decoration: BoxDecoration(
                color: AppColorScheme.surface,
                borderRadius: BorderRadius.circular(4),
                boxShadow: vjodFocusRing(s, on: focused),
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  picture,
                  if (corner != null)
                    Positioned(
                      left: 8 * s,
                      top: 8 * s,
                      child: Container(
                        padding: EdgeInsets.symmetric(horizontal: 8 * s, vertical: 3 * s),
                        decoration: BoxDecoration(
                          color: live ? const Color(0xFFE5303A) : const Color(0xD90B0B0D),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          corner!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: Colors.white, fontSize: 13 * s, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                  if (progress != null)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: 5 * s,
                      child: LinearProgressIndicator(
                        value: progress,
                        backgroundColor: Colors.white24,
                        color: const Color(0xFFE5303A),
                      ),
                    ),
                ],
              ),
            ),
            SizedBox(height: 7 * s),
            Row(
              children: [
                Container(
                  width: 7 * s,
                  height: 7 * s,
                  decoration: BoxDecoration(color: statusColor, shape: BoxShape.circle),
                ),
                SizedBox(width: 6 * s),
                Flexible(
                  child: Text(
                    status,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: statusColor, fontSize: 15 * s, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: vjodInk.withValues(alpha: 0.75), fontSize: 15 * s),
            ),
          ],
        ),
      ),
    );
  }

  Widget _name(double s) => Container(
    color: AppColorScheme.surfaceVariant,
    alignment: Alignment.bottomLeft,
    padding: EdgeInsets.all(12 * s),
    child: Text(fallback.toUpperCase(), maxLines: 3, overflow: TextOverflow.ellipsis, style: vjodDisplay(26 * s)),
  );
}
