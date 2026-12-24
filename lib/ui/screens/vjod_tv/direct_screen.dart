// VJOD 5.33 : « Direct », la TV et le Replay au même endroit, au style de
// Films et Séries : le grand titre, les filtres en pilules, puis des rangées
// de cartes. Le guide, la liste des chaînes et tout le replay restent à un
// appui (boutons du haut) : rien de ce qui existait n'est perdu.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../data/services/vjod/arena/arena.dart';
import '../../../data/services/vjod/direct_hub.dart';
import '../../../data/services/vjod/ma_tv.dart';
import '../../../data/services/vjod/ma_tv_health.dart';
import '../../../data/services/vjod/ma_tv_recordings.dart';
import '../../../data/services/vjod/ma_tv_replay.dart';
import '../../../preference/preference_constants.dart';
import '../../../preference/user_preferences.dart';
import '../../../util/platform_detection.dart';
import '../../../util/while_seen.dart';
import '../../navigation/destinations.dart';
import '../../widgets/navigation_layout.dart';
import '../../widgets/vjod/vjod_wide_card.dart';
import '../../widgets/vjod/vjod_widgets.dart';
import 'ma_tv_player_screen.dart';
import 'ma_tv_replay_screen.dart' show playReplay;
import 'ma_tv_recordings_screen.dart' show MaTvRecordingsScreen, maTvRecordProgram;
import 'ma_tv_widgets.dart' show maTvRoute;
import '../../navigation/tab_scroll_memory.dart';

class DirectScreen extends StatefulWidget {
  const DirectScreen({super.key});

  /// Un autre Ma TV pour les essais.
  @visibleForTesting
  static MaTvClient? clientForTest;

  @override
  State<DirectScreen> createState() => _DirectScreenState();
}

class _DirectScreenState extends State<DirectScreen> {
  late final ScrollController _tabScroll = TabScrollMemory.controller('direct');
  final _client = DirectScreen.clientForTest ?? MaTvClient();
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
  final _whileSeen = WhileSeen();

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    unawaited(_loadReplay());
    unawaited(_loadArena());
    // What is on changes: the cards follow, once a minute, while they show.
    _whileSeen.every(const Duration(minutes: 1), _everyMinute);
    MaTvHealth.instance.down.addListener(_onHealth);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _whileSeen.follow(context);
  }

  void _everyMinute() {
    unawaited(_refreshMine());
    unawaited(_loadArena());
  }

  /// Ma TV est revenue : les rangées se relisent toutes seules.
  void _onHealth() {
    if (!mounted || MaTvHealth.instance.down.value) return;
    _whileSeen.run(_reload);
  }

  void _reload() {
    unawaited(_load());
    unawaited(_loadReplay());
  }

  @override
  void dispose() {
    MaTvHealth.instance.down.removeListener(_onHealth);
    _tabScroll.dispose();
    _whileSeen.dispose();
    _arenaApi.close();
    super.dispose();
  }

  Future<void> _load() async {
    final saved = await _client.categoriesSaved();
    if (saved != null && mounted) _setThemes(saved);
    // VJOD 5.43 : tes chaînes partent tout de suite, sans attendre la liste
    // des thèmes du serveur (3,4 s à la première ouverture sur le Fold) ; le
    // thème ouvert part aussitôt si les thèmes gardés suffisent.
    final mine = _refreshMine();
    final early = _themes.isNotEmpty ? _openTheme(_theme) : null;
    final cats = await _client.categories();
    if (!mounted) return;
    final before = _themes.isEmpty ? null : _themes[_theme].id;
    if (cats != null) _setThemes(cats);
    final themeChanged = _themes.isNotEmpty && (early == null || _themes[_theme].id != before);
    await Future.wait([
      mine,
      ?early,
      if (themeChanged) _openTheme(_theme),
    ]);
    if (mounted) setState(() => _loading = false);
    await _loadRecordings();
  }

  /// Ce qui est programmé, pour le point rouge des cartes « Juste après ».
  MaTvRecordings? _recs = MaTvRecorder.last;

  Future<void> _loadRecordings() async {
    final r = await MaTvRecorder().list();
    if (mounted && r != null) setState(() => _recs = r);
  }

  /// VJOD 5.89 : les matchs de VJOD Arena en cours. Aucun : pas de rangée.
  final _arenaApi = ArenaApi();
  List<ArenaLive> _arena = const [];

  Future<void> _loadArena() async {
    final lives = (await _arenaApi.home()).value?.lives ?? const <ArenaLive>[];
    if (!mounted || (lives.isEmpty && _arena.isEmpty)) return;
    setState(() => _arena = lives);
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
    // VJOD 5.41 : comme l'Accueil, tes chaînes d'abord ; s'il y en a peu en
    // ce moment, le premier thème (les chaînes générales) complète.
    if (directNowRow(chans ?? const [], DateTime.now()).length < 6 && _themes.isNotEmpty) {
      final first = _themes.firstWhere((c) => c.kind != 'fav' && c.kind != 'recent', orElse: () => _themes.first);
      final more = await _client.channels(first.id);
      // Ma TV n'a pas répondu (box qui se réveille) : on garde les rangées.
      if (chans == null && more == null) return;
      final seen = {for (final c in chans ?? const <MaTvChannel>[]) c.id};
      chans = [...?chans, for (final c in more ?? const <MaTvChannel>[]) if (seen.add(c.id)) c];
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


  void _openRecordings() {
    unawaited(Navigator.of(context, rootNavigator: true)
        .push<void>(maTvRoute((_) => const MaTvRecordingsScreen())));
  }

  Future<void> _recordNext(List<MaTvChannel> row, int i) async {
    final c = row[i];
    final msg = await maTvRecordProgram(context, c, c.next!, onWatch: () => unawaited(_play(row, i)));
    if (!mounted) return;
    unawaited(_loadRecordings());
    if (msg == null) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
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

    final last = MaTvMemory.lastChannel;
    final nowRow = directLastFirst(directNowRow(_mine, now), last);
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
            onTap: () => context.navigateTopLevel(Destinations.liveTvGuide),
            builder: (context, focused) => VjodButton(
              label: 'Guide et chaînes',
              icon: Icons.view_list_rounded,
              light: focused,
              compact: isMobile,
              scale: s,
              onTap: () => context.navigateTopLevel(Destinations.liveTvGuide),
            ),
          ),
          VjodFocusable(
            onTap: _openRecordings,
            builder: (context, focused) => VjodButton(
              label: 'Enregistrements',
              icon: Icons.fiber_manual_record_rounded,
              light: focused,
              compact: isMobile,
              scale: s,
              onTap: _openRecordings,
            ),
          ),
          VjodFocusable(
            onTap: () => context.navigateTopLevel(Destinations.replay),
            builder: (context, focused) => VjodButton(
              label: 'Tout le replay',
              icon: Icons.replay_rounded,
              light: focused,
              compact: isMobile,
              scale: s,
              onTap: () => context.navigateTopLevel(Destinations.replay),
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
            VjodWideCard(
              width: cardW,
              scale: s,
              autofocus: i == 0 && takeFocus(),
              image: c.now!.image.isNotEmpty ? c.now!.image : null,
              logo: c.logo,
              fallback: c.name,
              corner: '${c.number} · ${c.name}',
              live: true,
              progress: directProgress(c.now!, now),
              status: i == 0 && c.id == last
                  ? 'Reprendre ${c.name} · ${directRemaining(c.now!, now)}'
                  : '${c.name} · ${directRemaining(c.now!, now)}',
              statusColor: const Color(0xFFFF5A5F),
              title: c.now!.title,
              onTap: () => _play(nowRow, i),
            ),
        ],
      ));
    }
    if (directShowsNow(_filter) && _arena.isNotEmpty) {
      rows.add(_Row(
        title: 'VJOD Arena',
        scale: s,
        left: left,
        children: [
          for (final l in _arena)
            VjodWideCard(
              width: cardW,
              scale: s,
              fallback: 'ARENA',
              corner: 'ARENA',
              live: true,
              status: '${l.roundName} · ${l.game}',
              statusColor: const Color(0xFFFF5A5F),
              title: '${l.a} contre ${l.b}',
              onTap: () => context.push(Destinations.arenaChannelOf(cup: l.cup, match: l.match)),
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
            VjodWideCard(
              width: cardW,
              scale: s,
              autofocus: i == 0 && takeFocus(),
              image: c.next!.image.isNotEmpty ? c.next!.image : null,
              logo: c.logo,
              fallback: c.name,
              corner: '${c.number} · ${c.name}',
              status: _recs?.of(c.id, c.next!.start) != null
                  ? '⏺ Enregistrement prévu · ${hm.format(c.next!.start)}'
                  : 'À ${hm.format(c.next!.start)} sur ${c.name}',
              statusColor: _recs?.of(c.id, c.next!.start) != null
                  ? vjodRed
                  : AppColorScheme.statusRequested,
              title: c.next!.title,
              // VJOD 5.37 : pas encore commencé, donc on peut le programmer
              // (la seedbox enregistre, même télé éteinte) ou regarder la
              // chaîne tout de suite.
              onTap: () => unawaited(_recordNext(nextRow, i)),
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
            VjodWideCard(
              width: cardW,
              scale: s,
              autofocus: i == 0 && takeFocus(),
              image: e.image.isNotEmpty ? e.image : null,
              fallback: e.show,
              corner: 'REPLAY · ${_replayNames[e.chan] ?? e.chan}',
              status: e.dayLabel.isEmpty ? 'Replay' : 'Replay · ${e.dayLabel}',
              statusColor: AppColorScheme.statusAvailable,
              title: e.show,
              onTap: () => unawaited(playReplay(context, e)),
            ),
          VjodWideCard(
            width: cardW,
            scale: s,
            fallback: 'TOUT LE REPLAY →',
            status: 'Chaîne par chaîne, par catégorie',
            statusColor: vjodInk.withValues(alpha: 0.6),
            title: 'Tout le replay',
            onTap: () => context.navigateTopLevel(Destinations.replay),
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
                    VjodWideCard(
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
        controller: _tabScroll,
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

  /// Toutes de la même largeur.
  final List<VjodWideCard> children;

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
          if (children.isNotEmpty) _cards(s),
        ],
      ),
    );
  }

  /// Seules les cartes qu'on approche sont construites. Une liste de côté ne
  /// connaît pas sa hauteur : une carte vide, invisible, la donne.
  Widget _cards(double s) {
    final width = children.first.width;
    final extent = width + 16 * s;
    final edge = EdgeInsets.symmetric(horizontal: left, vertical: 6 * s);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Visibility(
          visible: false,
          maintainState: true,
          maintainAnimation: true,
          maintainSize: true,
          child: ExcludeFocus(
            // Toute la largeur : c'est la rangée entière qui en dépend.
            child: Container(
              width: double.infinity,
              alignment: Alignment.topLeft,
              padding: EdgeInsets.symmetric(vertical: 6 * s),
              child: VjodWideCard(
                width: width,
                scale: s,
                fallback: '',
                // Ce rond rouge peut agrandir sa ligne.
                status: children.any((c) => c.status.startsWith('⏺')) ? '⏺ À' : 'À',
                statusColor: vjodInk,
                title: 'À',
                onTap: () {},
              ),
            ),
          ),
        ),
        Positioned.fill(
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            padding: edge,
            itemExtent: extent,
            // Quelques cartes d'avance, pour la touche « droite » maintenue.
            scrollCacheExtent: ScrollCacheExtent.pixels(extent * 3),
            itemCount: children.length,
            itemBuilder: (context, i) => OverflowBox(
              alignment: Alignment.topLeft,
              minWidth: 0,
              minHeight: 0,
              maxHeight: double.infinity,
              child: children[i],
            ),
          ),
        ),
      ],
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
