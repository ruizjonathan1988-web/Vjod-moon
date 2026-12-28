// VJOD 5.33 : « Direct », la TV et le Replay au même endroit. Nouveau design :
// la chaîne choisie en grand, tes chaînes à côté, puis des rangées d'images.
// Le guide reste en vue ; « En ce moment », les enregistrements, tout le
// replay, la multivue et l'Arena sont dans « Plus ».
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../data/services/vjod/arena/arena.dart';
import '../../../data/services/vjod/direct_hub.dart';
import '../../../data/services/vjod/ma_tv.dart';
import '../../../data/services/vjod/ma_tv_health.dart';
import '../../../data/services/vjod/ma_tv_multiview.dart';
import '../../../data/services/vjod/ma_tv_recordings.dart';
import '../../../data/services/vjod/ma_tv_replay.dart';
import '../../../preference/preference_constants.dart';
import '../../../preference/user_preferences.dart';
import '../../../util/platform_detection.dart';
import '../../../util/while_seen.dart';
import '../../navigation/destinations.dart';
import '../../widgets/bottom_nav/bottom_navbar.dart' show bottomNavContentPadding;
import '../../widgets/navigation_layout.dart';
import '../../widgets/vjod/vjod_action_sheet.dart';
import '../../widgets/vjod/vjod_empty.dart';
import '../../widgets/vjod/vjod_retry.dart';
import '../../widgets/vjod/vjod_section.dart';
import '../../widgets/vjod/vjod_widgets.dart';
import '../../../l10n/app_localizations.dart';
import 'direct_widgets.dart';
import 'ma_tv_multiview_screen.dart';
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

  /// Le thème dont [_themeChans] sont les chaînes.
  String? _themeOf;
  bool _themeLoading = false;
  int _themeRequest = 0;
  List<ReplayItem> _catchUp = const [];
  Map<String, String> _replayNames = const {};
  bool _loading = true;

  /// Ma TV n'a rien rendu : ni chaînes, ni thèmes.
  bool _failed = false;
  bool _themeFailed = false;
  bool _replayLoading = true;
  bool _replayFailed = false;
  final _whileSeen = WhileSeen();

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
    unawaited(_loadArena());
    // Si la multivue tient sur cet appareil, pour « Plus ».
    unawaited(MaTvMultiview.resolve());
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

  void _retry() {
    setState(() => _loading = _replayLoading = true);
    unawaited(_reload());
  }

  Future<void> _reload() async {
    // Pas encore reliée : ses réglages se lisent d'abord, sinon « Réessayer »
    // ne redemandait rien.
    if (!_client.isConfigured) await ensureMaTvConfigured();
    if (!mounted) return;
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
    if (mounted) {
      setState(() {
        _loading = false;
        _failed = cats == null || _mineFailed;
      });
    }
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

  /// Ni tes chaînes ni celles du thème n'ont répondu, même quand la liste des
  /// thèmes, gardée, s'affiche encore.
  bool _mineFailed = false;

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
      if (chans == null && more == null) {
        _mineFailed = true;
        return;
      }
      final seen = {for (final c in chans ?? const <MaTvChannel>[]) c.id};
      chans = [...?chans, for (final c in more ?? const <MaTvChannel>[]) if (seen.add(c.id)) c];
    }
    if (!mounted) return;
    _mineFailed = chans == null && ids.isNotEmpty;
    if (chans == null) return;
    setState(() {
      _mine = chans!;
      // Elle répond : la panne notée à l'ouverture est passée.
      _failed = false;
    });
  }

  Future<void> _openTheme(int i) async {
    if (i < 0 || i >= _themes.length) return;
    final request = ++_themeRequest;
    final c = _themes[i];
    setState(() {
      _theme = i;
      _themeLoading = true;
      _themeFailed = false;
    });
    List<MaTvChannel>? chans;
    if (c.kind == 'fav' || c.kind == 'recent') {
      chans = await _client.channelsByIds(c.kind == 'fav' ? MaTvMemory.favorites : MaTvMemory.recent);
    } else {
      chans = await _client.channelsSaved(c.id);
      if (mounted && request == _themeRequest && chans != null && chans.isNotEmpty) {
        setState(() {
          _themeChans = chans!.take(40).toList();
          _themeOf = c.id;
        });
      }
      chans = await _client.channels(c.id);
    }
    if (!mounted || request != _themeRequest) return;
    setState(() {
      // Sans réponse, les chaînes gardées restent ; sinon la panne se dit.
      if (chans != null) {
        _themeChans = chans.take(40).toList();
        _themeOf = c.id;
      } else if (_themeOf != c.id) {
        _themeChans = const [];
      }
      _themeFailed = chans == null && _themeChans.isEmpty;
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
    if (!mounted) return;
    if (page != null) _setReplay(page);
    setState(() {
      _replayLoading = false;
      _replayFailed = page == null;
    });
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

  /// « Plus » : ce qui ne tient pas en vue.
  Future<void> _more() async {
    final tiles = _multiviewList.isEmpty ? 0 : MaTvMultiview.tiles;
    final picked = await showVjodActionSheet(
      context,
      title: AppLocalizations.of(context).more,
      actions: [
        const VjodSheetAction('now', Icons.live_tv_rounded, 'En ce moment'),
        const VjodSheetAction('rec', Icons.fiber_manual_record_rounded, 'Enregistrements'),
        const VjodSheetAction('replay', Icons.replay_rounded, 'Tout le replay'),
        if (tiles > 0) const VjodSheetAction('multi', Icons.grid_view_rounded, 'Multivue'),
        if (_arena.isNotEmpty)
          const VjodSheetAction('arena', Icons.emoji_events_outlined, 'La chaîne Arena, en direct'),
      ],
    );
    if (!mounted || picked == null) return;
    switch (picked) {
      case 'now':
        setState(() => _filter = DirectFilter.now);
      case 'rec':
        _openRecordings();
      case 'replay':
        context.navigateTopLevel(Destinations.replay);
      case 'multi':
        await _openMultiview(tiles);
      case 'arena':
        if (_arena.isNotEmpty) _openArena(_arena.first);
    }
  }

  void _openArena(ArenaLive l) =>
      context.push(Destinations.arenaChannelOf(cup: l.cup, match: l.match));

  List<MaTvChannel> get _multiviewList => _mine.isNotEmpty ? _mine : _themeChans;

  /// « Plein écran » sur une case rend sa chaîne : elle s'ouvre dans le
  /// lecteur.
  Future<void> _openMultiview(int tiles) async {
    final list = _multiviewList;
    if (list.isEmpty) return;
    final last = MaTvMemory.lastChannel;
    final pick = await Navigator.of(context, rootNavigator: true).push<MaTvChannel>(
      maTvRoute((_) => MaTvMultiviewScreen(
        channels: list,
        first: list.firstWhere((c) => c.id == last, orElse: () => list.first),
        tiles: tiles,
      )),
    );
    if (!mounted || pick == null) return;
    final i = list.indexWhere((c) => c.id == pick.id);
    await _play(i < 0 ? [pick, ...list] : list, i < 0 ? 0 : i);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColorScheme.background,
      body: NavigationLayout(
        activeRoute: Destinations.direct,
        child: Stack(
          fit: StackFit.expand,
          children: [
            const VjodSectionGlow(VjodSection.direct),
            LayoutBuilder(builder: _body),
          ],
        ),
      ),
    );
  }

  Widget _body(BuildContext context, BoxConstraints box) {
    final prefs = GetIt.instance<UserPreferences>();
    final isMobile = PlatformDetection.useMobileUi;
    final s = isMobile ? 0.8 : (MediaQuery.sizeOf(context).width / 1280).clamp(0.6, 1.2);
    // La place qui reste à côté du menu, quand il est sur le côté.
    final width = box.maxWidth;
    final navbarIsTop = prefs.get(UserPreferences.navbarPosition) == NavbarPosition.top;
    final navbarHeight = navbarIsTop ? (PlatformDetection.isTV ? 95.0 : (isMobile ? 60.0 : 80.0)) : 0.0;
    final navbarIsLeft = prefs.get(UserPreferences.navbarPosition) == NavbarPosition.left;
    final left = isMobile ? 16.0 : (navbarIsLeft ? 120.0 : 64 * s);
    final top = MediaQuery.paddingOf(context).top + navbarHeight + 12;
    final now = DateTime.now();
    final hm = DateFormat.Hm();
    // Un peu plus de trois images sur une télé, moins de deux sur un
    // téléphone, trois sur le Fold ouvert.
    final cardW = isMobile
        ? (width < 600 ? (width - 2 * left) * 0.62 : (width - 2 * left) * 0.31)
        : 300 * s;

    final last = MaTvMemory.lastChannel;
    final nowRow = directLastFirst(directNowRow(_mine, now), last);
    final nextRow = directNextRow(_mine, now);

    final pills = directPills(_filter);
    final header = Padding(
      padding: EdgeInsets.fromLTRB(left, top, left, 10 * s),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 20 * s,
        runSpacing: 10,
        children: [
          Text('DIRECT', style: vjodDisplay(48 * s)),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: width - 2 * left),
            child: VjodSegmented(
              scale: s,
              options: [for (final f in pills) f.label],
              selected: pills.indexOf(_filter),
              onSelect: (i) => setState(() => _filter = pills[i]),
            ),
          ),
          VjodFocusable(
            touchTarget: true,
            onTap: () => context.navigateTopLevel(Destinations.liveTvGuide),
            builder: (context, focused) => VjodButton(
              label: 'Guide',
              icon: Icons.calendar_month_outlined,
              compact: true,
              ringed: focused,
              scale: s,
              onTap: () => context.navigateTopLevel(Destinations.liveTvGuide),
            ),
          ),
          VjodFocusable(
            touchTarget: true,
            onTap: () => unawaited(_more()),
            builder: (context, focused) => VjodButton(
              label: AppLocalizations.of(context).more,
              icon: Icons.more_horiz_rounded,
              compact: true,
              ringed: focused,
              scale: s,
              onTap: () => unawaited(_more()),
            ),
          ),
        ],
      ),
    );

    final rows = <Widget>[];
    var first = true;
    bool takeFocus() {
      final f = first && PlatformDetection.isTV;
      first = false;
      return f;
    }

    // La grande image et les premières chaînes, puis les autres en rangée.
    void stage(String key, List<MaTvChannel> list, String others, {MaTvCategory? cat, bool all = true}) {
      final shown = _filter == DirectFilter.all ? 5 : 6;
      rows.add(DirectStage(
        key: ValueKey(key),
        channels: list.take(shown).toList(),
        now: now,
        scale: s,
        left: left,
        stacked: width < 600,
        autofocus: takeFocus(),
        last: last,
        onPlay: (i) => unawaited(_play(list, i, cat: cat)),
      ));
      if (!all || list.length <= shown) return;
      rows.add(DirectRow(
        title: others,
        scale: s,
        left: left,
        cardWidth: cardW,
        count: list.length - shown,
        card: (i) => _channelCard(list, shown + i, now, cardW, s, cat: cat),
      ));
    }

    if (directShowsNow(_filter) && nowRow.isNotEmpty) {
      stage('mes-chaines', nowRow, 'Aussi en ce moment', all: _filter == DirectFilter.now);
    }
    if (directShowsNow(_filter) && _arena.isNotEmpty) {
      rows.add(DirectRow(
        title: 'VJOD Arena',
        scale: s,
        left: left,
        cardWidth: cardW,
        count: _arena.length,
        card: (i) {
          final l = _arena[i];
          return DirectCard(
            width: cardW,
            scale: s,
            autofocus: i == 0 && takeFocus(),
            title: '${l.a} contre ${l.b}',
            line: 'En direct · ${l.roundName} · ${l.game}',
            onTap: () => _openArena(l),
          );
        },
      ));
    }
    if (directShowsNext(_filter) && nextRow.isNotEmpty) {
      final focusFirst = takeFocus();
      rows.add(DirectRow(
        title: 'Juste après',
        scale: s,
        left: left,
        cardWidth: cardW,
        count: nextRow.length,
        card: (i) {
          final c = nextRow[i];
          final p = c.next!;
          final recorded = _recs?.of(c.id, p.start) != null;
          return DirectCard(
            width: cardW,
            scale: s,
            autofocus: i == 0 && focusFirst,
            title: p.title,
            line: recorded
                ? 'Enregistrement prévu · ${hm.format(p.start)}'
                : '${hm.format(p.start)} sur ${c.name}',
            lineIcon: recorded ? Icons.fiber_manual_record_rounded : null,
            lineColor: recorded ? vjodRed : null,
            image: p.image,
            logo: c.logo,
            // VJOD 5.37 : pas encore commencé, donc on peut le programmer
            // (la seedbox enregistre, même télé éteinte) ou regarder la
            // chaîne tout de suite.
            onTap: () => unawaited(_recordNext(nextRow, i)),
          );
        },
      ));
    }
    if (directShowsCatchUp(_filter) && _catchUp.isNotEmpty) {
      final focusFirst = takeFocus();
      rows.add(DirectRow(
        title: 'Rattraper',
        scale: s,
        left: left,
        cardWidth: cardW,
        count: _catchUp.length + 1,
        card: (i) {
          if (i == _catchUp.length) {
            return DirectCard(
              width: cardW,
              scale: s,
              title: 'Tout le replay',
              line: 'Chaîne par chaîne, par catégorie',
              onTap: () => context.navigateTopLevel(Destinations.replay),
            );
          }
          final e = _catchUp[i];
          return DirectCard(
            width: cardW,
            scale: s,
            autofocus: i == 0 && focusFirst,
            title: e.show,
            line: [
              _replayNames[e.chan] ?? e.chan,
              if (e.dayLabel.isNotEmpty) e.dayLabel,
            ].join(' · '),
            image: e.image,
            onTap: () => unawaited(playReplay(context, e)),
          );
        },
      ));
    } else if (_replayFailed && (_filter == DirectFilter.catchUp || rows.isNotEmpty) && directShowsCatchUp(_filter)) {
      rows.add(DirectRowTitle('Rattraper', scale: s, left: left));
      rows.add(Padding(
        padding: EdgeInsets.symmetric(horizontal: left, vertical: 8 * s),
        child: VjodRetry(
          message: 'Ma TV n’a pas donné le replay.',
          onRetry: _retryReplay,
          scale: s,
          alignment: CrossAxisAlignment.start,
          autofocus: takeFocus(),
        ),
      ));
    }
    if (directShowsChannels(_filter) && _themes.isNotEmpty) {
      final cat = _themes[_theme];
      final alone = _filter == DirectFilter.channels;
      if (!alone) rows.add(DirectRowTitle('Choisir une chaîne', scale: s, left: left));
      rows.add(SizedBox(
        height: isMobile ? 64 : 64 * s,
        child: ListView(
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          padding: EdgeInsets.symmetric(horizontal: left, vertical: 8 * s),
          children: [
            for (final (i, t) in _themes.indexed)
              Padding(
                padding: EdgeInsets.only(right: 10 * s),
                child: VjodFocusable(
                  touchTarget: true,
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
      ));
      if (_themeLoading && (_themeChans.isEmpty || _themeOf != cat.id)) {
        rows.add(Padding(
          padding: EdgeInsets.symmetric(horizontal: left, vertical: 20 * s),
          child: const Align(alignment: Alignment.centerLeft, child: CircularProgressIndicator()),
        ));
      } else if (_themeFailed) {
        rows.add(Padding(
          padding: EdgeInsets.symmetric(horizontal: left, vertical: 8 * s),
          child: VjodRetry(
            message: 'Ma TV n’a pas donné ces chaînes.',
            onRetry: () => unawaited(_openTheme(_theme)),
            scale: s,
            alignment: CrossAxisAlignment.start,
          ),
        ));
      } else if (_themeChans.isEmpty) {
        rows.add(Padding(
          padding: EdgeInsets.symmetric(horizontal: left, vertical: 16 * s),
          child: Text(
            'Aucune chaîne ici pour le moment.',
            style: TextStyle(color: vjodInk.withValues(alpha: 0.7), fontSize: 16 * s),
          ),
        ));
      } else if (alone) {
        stage('theme-${cat.id}', _themeChans, 'Les autres chaînes', cat: cat);
      } else {
        rows.add(DirectRow(
          key: ValueKey('rangee-${cat.id}'),
          scale: s,
          left: left,
          cardWidth: cardW,
          count: _themeChans.length,
          card: (i) => _channelCard(_themeChans, i, now, cardW, s, cat: cat),
        ));
      }
    }

    final Widget content;
    if (rows.isEmpty) {
      final waiting = _filter == DirectFilter.catchUp ? _replayLoading : _loading;
      content = Center(
        child: waiting
            ? const CircularProgressIndicator()
            : !_client.isConfigured
            ? VjodRetry(
                art: VjodEmptyArt.direct,
                title: 'Aucune chaîne pour l’instant',
                message: 'Ma TV n’est pas reliée. Dès qu’elle le sera, tes chaînes s’afficheront ici.',
                onRetry: _retry,
                scale: s,
                autofocus: PlatformDetection.isTV,
              )
            : _failed || (_filter == DirectFilter.catchUp && _replayFailed)
            ? VjodRetry(
                art: VjodEmptyArt.server,
                title: 'Ma TV ne répond pas',
                message: 'Tes chaînes reviendront dès qu’elle sera de nouveau en ligne.',
                onRetry: _retry,
                scale: s,
                autofocus: PlatformDetection.isTV,
              )
            : VjodRetry(
                art: VjodEmptyArt.direct,
                title: 'Rien à montrer',
                message: 'Aucun programme pour le moment.',
                onRetry: _retry,
                scale: s,
                autofocus: PlatformDetection.isTV,
              ),
      );
    } else {
      content = ListView(
        controller: _tabScroll,
        padding: EdgeInsets.only(bottom: bottomNavContentPadding(context, 40 * s)),
        children: rows,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [header, Expanded(child: content)],
    );
  }

  void _retryReplay() {
    setState(() {
      _replayLoading = true;
      _replayFailed = false;
    });
    unawaited(_loadReplay());
  }

  /// Une chaîne en image large : ce qui y passe, ou son logo.
  Widget _channelCard(
    List<MaTvChannel> list,
    int i,
    DateTime now,
    double width,
    double scale, {
    MaTvCategory? cat,
  }) {
    final c = list[i];
    final p = directOnNow(c, now);
    return DirectCard(
      width: width,
      scale: scale,
      title: p?.title ?? c.name,
      line: [
        '${c.number}',
        if (p != null) c.name else 'Programme non annoncé',
        if (p != null) directRemaining(p, now),
      ].join(' · '),
      image: p?.image ?? '',
      logo: c.logo,
      progress: p == null ? null : directProgress(p, now),
      onTap: () => unawaited(_play(list, i, cat: cat)),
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
