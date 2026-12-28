// VJOD's own live TV, fed by IPTV Checker's "Ma TV": categories on the left,
// the channels of the category in the middle with what's on, the channel
// under the cursor on the right. OK plays it; the player zaps inside the
// category. When Ma TV isn't set up or can't be reached, the Jellyfin guide
// stays one button away.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../widgets/vjod/vjod_section.dart';
import '../../../data/services/sport/sport_hub.dart';
import '../../../data/services/vjod/ma_tv.dart';
import '../../../data/services/vjod/ma_tv_health.dart';
import '../../../data/services/vjod/tv_sources.dart' show maTvAccessCut;
import '../../../util/focus/dpad_keys.dart';
import '../../../util/focus/remote_list_nav.dart';
import '../../../util/platform_detection.dart';
import '../../navigation/destinations.dart';
import '../../widgets/navigation_layout.dart';
import 'ma_tv_guide.dart';
import 'ma_tv_player_screen.dart';
import 'ma_tv_recordings_screen.dart';
import 'ma_tv_search_screen.dart';
import 'ma_tv_sports_screen.dart';
import 'ma_tv_widgets.dart';
import '../../../util/vjod_text.dart';

String _tn(String fr, String en, String ru, String zh) =>
    vjodTextNow(fr: fr, en: en, ru: ru, zh: zh);


/// Where the TV entries of the app land: Ma TV when the seedbox hands it out,
/// the Jellyfin guide ([fallback]) otherwise.
/// Entries of the list that open a page rather than list channels.
bool maTvIsAction(MaTvCategory c) => c.kind == 'search' || c.kind == 'rec' || c.kind == 'sports';

/// The category the TV tab opens on: the last one watched, else the
/// favourites, France, or the first list of channels. Never Rechercher,
/// Sports or Enregistrements: their column is empty and the remote seemed
/// stuck there.
int maTvStartCategory(List<MaTvCategory> cats, String last) {
  if (cats.isEmpty) return 0;
  final i = cats.indexWhere((c) => c.id == last && !maTvIsAction(c));
  if (i >= 0) return i;
  final fav = cats.indexWhere((c) => c.id == 'fav');
  if (fav >= 0) return fav;
  final fr = cats.indexWhere((c) => c.id == 'c:FR');
  if (fr >= 0) return fr;
  final first = cats.indexWhere((c) => !maTvIsAction(c));
  return first >= 0 ? first : 0;
}

class MaTvEntryScreen extends StatefulWidget {
  final Widget Function() fallback;

  /// Opened from the "VJOD TV" icon: straight onto the last channel.
  final bool autoplay;

  /// Kids Mode: the Jeunesse channels only.
  final bool kids;

  const MaTvEntryScreen({super.key, required this.fallback, this.autoplay = false, this.kids = false});

  @override
  State<MaTvEntryScreen> createState() => _MaTvEntryScreenState();
}

enum _Entry { checking, maTv, fallback, denied }

class _MaTvEntryScreenState extends State<MaTvEntryScreen> {
  _Entry _entry = MaTvClient().isConfigured ? _Entry.maTv : _Entry.checking;

  @override
  void initState() {
    super.initState();
    unawaited(_decide());
  }

  Future<void> _decide() async {
    final configured = await ensureMaTvConfigured();
    if (!configured) {
      if (mounted) setState(() => _entry = _Entry.fallback);
      return;
    }
    final allowed = await MaTvAccess.allowed();
    if (!mounted) return;
    setState(() => _entry = allowed ? _Entry.maTv : _Entry.denied);
  }

  @override
  Widget build(BuildContext context) {
    switch (_entry) {
      case _Entry.checking:
        return const Scaffold(backgroundColor: Colors.black, body: Center(child: CircularProgressIndicator(strokeWidth: 2)));
      case _Entry.fallback:
        return widget.fallback();
      case _Entry.denied:
        return Scaffold(
          backgroundColor: Colors.black,
          body: NavigationLayout(
            activeRoute: Destinations.liveTvGuide,
            child: VjodSectionPage(
              VjodSection.direct,
              child: Center(
                child: Text(
                  _tn('La TV en direct n\'est pas ouverte pour ce profil.\nDemande à l\'administrateur de Jellyfin de l\'autoriser.', 'Live TV isn\'t open for this profile.\nAsk the Jellyfin administrator to allow it.', 'Прямой эфир закрыт для этого профиля.\nПопроси администратора Jellyfin открыть его.', '此账户未开放直播电视。\n请让 Jellyfin 管理员开启。'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: MaTvColors.mute, fontSize: 17),
                ),
              ),
            ),
          ),
        );
      case _Entry.maTv:
        return MaTvBrowserScreen(autoplay: widget.autoplay, kids: widget.kids);
    }
  }
}

class MaTvBrowserScreen extends StatefulWidget {
  final bool autoplay;
  final bool kids;

  static const kidsCategory = MaTvCategory(id: 't:Jeunesse', label: 'Dessins animés et jeunesse', kind: 'theme', count: 0);

  const MaTvBrowserScreen({super.key, this.autoplay = false, this.kids = false});

  @override
  State<MaTvBrowserScreen> createState() => _MaTvBrowserScreenState();
}

class _MaTvBrowserScreenState extends State<MaTvBrowserScreen> {
  final _client = MaTvClient();
  final _focus = FocusNode(debugLabel: 'MaTvBrowser');
  final _catScroll = ScrollController();
  final _chanScroll = ScrollController();

  List<MaTvCategory> _cats = const [];
  List<MaTvChannel> _chans = const [];
  int _cat = 0;
  int _chan = 0;
  int _column = 1;
  bool _loading = true;
  bool _failed = false;
  bool _loadingChans = false;
  bool _chansFailed = false;
  int _chanRequest = 0;
  DateTime _now = DateTime.now();
  Timer? _clock;
  Timer? _detailsTimer;
  String? _detailsFor;
  List<MaTvProgram> _details = const [];
  Set<String> _favorites = {};
  String? _toast;
  Timer? _toastTimer;

  static int _idx(int i, int len) => len == 0 ? 0 : i.clamp(0, len - 1);

  bool get _wide => MediaQuery.sizeOf(context).width >= 1000;
  bool get _narrow => MediaQuery.sizeOf(context).width < 700;

  @override
  void initState() {
    super.initState();
    _favorites = MaTvMemory.favorites.toSet();
    _clock = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
    // What this device plays and what the connection carries, for the relay.
    unawaited(MaTvDevice.caps().then((_) => MaTvDevice.measure(_client)));
    unawaited(_load());
    MaTvHealth.instance.down.addListener(_onHealth);
  }

  /// Ma TV est revenue : l'écran resté vide se remplit sans « Réessayer ».
  void _onHealth() {
    if (!mounted || MaTvHealth.instance.down.value) return;
    if (_failed) {
      unawaited(_load(fresh: true));
    } else if (_cats.isNotEmpty && _chans.isEmpty && !_isAction(_cats[_cat])) {
      unawaited(_openCategory(_cat, fresh: true));
    }
  }

  @override
  void dispose() {
    MaTvHealth.instance.down.removeListener(_onHealth);
    _clock?.cancel();
    _detailsTimer?.cancel();
    _toastTimer?.cancel();
    _focus.dispose();
    _catScroll.dispose();
    _chanScroll.dispose();
    super.dispose();
  }

  List<MaTvCategory> _localCats(List<MaTvCategory> server) {
    if (widget.kids) {
      final n = server.where((c) => c.id == 't:Jeunesse').firstOrNull?.count ?? 0;
      return [
        MaTvCategory(
          id: MaTvBrowserScreen.kidsCategory.id,
          label: _tn('Dessins animés et jeunesse', 'Cartoons and kids', 'Мультфильмы и детское', '动画和少儿'),
          kind: 'theme',
          count: n,
        ),
      ];
    }
    final fav = MaTvMemory.favorites;
    final recent = MaTvMemory.recent;
    return [
      // First of the list: OK on it opens the search.
      MaTvCategory(id: 'search', label: _tn('Rechercher', 'Search', 'Поиск', '搜索'), kind: 'search', count: 0),
      // The day's matches with the score, the odds and the channel (Ma TV
      // 3.55). VJOD 5.33 : quand l'onglet Sport est là, les matchs y vivent ;
      // TV garde les chaînes (dont la catégorie des chaînes de sport).
      if (!sportTabVisible())
        MaTvCategory(id: 'sports', label: _tn('Sports', 'Sports', 'Спорт', '体育'), kind: 'sports', count: 0),
      // Opens the recordings Ma TV made on the seedbox, and those to come.
      MaTvCategory(id: 'rec', label: _tn('Enregistrements', 'Recordings', 'Записи', '录像'), kind: 'rec', count: 0),
      if (fav.isNotEmpty) MaTvCategory(id: 'fav', label: _tn('Favoris', 'Favourites', 'Избранное', '收藏'), kind: 'fav', count: fav.length),
      if (recent.isNotEmpty) MaTvCategory(id: 'recent', label: _tn('Récentes', 'Recent', 'Недавние', '最近'), kind: 'recent', count: recent.length),
      ...server,
    ];
  }

  Future<void> _load({bool fresh = false}) async {
    // VJOD 4.20: the lists last seen come up at once, the fresh ones follow.
    if (_cats.isEmpty && !fresh) {
      final saved = await _client.categoriesSaved();
      if (saved != null && saved.isNotEmpty && mounted && _cats.isEmpty) {
        final cats = _localCats(saved);
        final start = maTvStartCategory(cats, widget.kids ? '' : MaTvMemory.lastCategory);
        final chans = await _savedChannelsOf(cats[start]);
        if (mounted && _cats.isEmpty) {
          final last = MaTvMemory.lastChannel;
          final at = (chans ?? const <MaTvChannel>[]).indexWhere((c) => c.id == last);
          setState(() {
            _cats = cats;
            _cat = start;
            _column = maTvIsAction(cats[start]) ? 0 : _column;
            _chans = chans ?? const [];
            _chan = at >= 0 ? at : 0;
            _loading = false;
          });
          _scrollTo(_chanScroll, _chan, MaTvChannelRow.height + 6);
        }
      }
    }
    setState(() {
      _loading = _cats.isEmpty;
      _failed = false;
    });
    final server = await _client.categories(fresh: fresh);
    if (!mounted) return;
    if (server == null) {
      setState(() {
        _loading = false;
        _failed = true;
      });
      return;
    }
    final cats = _localCats(server);
    final start = maTvStartCategory(cats, widget.kids ? '' : MaTvMemory.lastCategory);
    setState(() {
      _cats = cats;
      _cat = start;
      _column = cats.isNotEmpty && maTvIsAction(cats[start]) ? 0 : _column;
      _loading = false;
    });
    await _openCategory(start, fresh: fresh);
    if (widget.autoplay && mounted) _autoplay();
  }

  void _autoplay() {
    final last = MaTvMemory.lastChannel;
    final i = _chans.indexWhere((c) => c.id == last);
    if (i >= 0) {
      _play(i);
    } else if (_chans.isNotEmpty) {
      _play(0);
    }
  }

  Future<List<MaTvChannel>?> _channelsOf(MaTvCategory c, {bool fresh = false}) async {
    if (_isAction(c)) return const [];
    if (c.kind == 'fav' || c.kind == 'recent') {
      return _client.channelsByIds(c.kind == 'fav' ? MaTvMemory.favorites : MaTvMemory.recent);
    }
    return _client.channels(c.id, fresh: fresh);
  }

  Future<List<MaTvChannel>?> _savedChannelsOf(MaTvCategory c) async {
    if (_isAction(c) || c.kind == 'fav' || c.kind == 'recent') return null;
    return _client.channelsSaved(c.id);
  }

  Future<void> _openCategory(int index, {bool fresh = false}) async {
    if (index < 0 || index >= _cats.length) return;
    final request = ++_chanRequest;
    final wasShowing = _cat == index && _chans.isNotEmpty;
    setState(() {
      _cat = index;
      _loadingChans = !wasShowing;
    });
    // The list last seen at once, the fresh one in its place after.
    if (!wasShowing && !fresh) {
      final saved = await _savedChannelsOf(_cats[index]);
      if (!mounted || request != _chanRequest) return;
      if (saved != null && saved.isNotEmpty) {
        final last = MaTvMemory.lastChannel;
        final at = saved.indexWhere((c) => c.id == last);
        setState(() {
          _chans = saved;
          _chan = at >= 0 ? at : 0;
          _loadingChans = false;
        });
        _scrollTo(_chanScroll, _chan, MaTvChannelRow.height + 6);
      }
    }
    final shownId = _chans.isNotEmpty ? _chans[_chan.clamp(0, _chans.length - 1)].id : null;
    final chans = await _channelsOf(_cats[index], fresh: fresh);
    if (!mounted || request != _chanRequest) return;
    if (chans == null && _chans.isNotEmpty && !_loadingChans) return;
    final last = shownId ?? MaTvMemory.lastChannel;
    final at = (chans ?? const <MaTvChannel>[]).indexWhere((c) => c.id == last);
    setState(() {
      _chans = chans ?? const [];
      _chan = at >= 0 ? at : 0;
      _loadingChans = false;
      _chansFailed = chans == null;
    });
    _scrollTo(_chanScroll, _chan, MaTvChannelRow.height + 6);
    _scheduleDetails();
  }

  void _scheduleDetails() {
    _detailsTimer?.cancel();
    if (!_wide || _chans.isEmpty) return;
    final ch = _chans[_chan.clamp(0, _chans.length - 1)];
    if (_detailsFor == ch.id) return;
    _detailsTimer = Timer(const Duration(milliseconds: 350), () async {
      final now = DateTime.now();
      final progs = await _client.programs([ch.id], now.subtract(const Duration(hours: 1)), now.add(const Duration(hours: 8)));
      if (!mounted) return;
      setState(() {
        _detailsFor = ch.id;
        _details = progs?[ch.id] ?? const [];
      });
    });
  }

  void _scrollTo(ScrollController c, int index, double extent) {
    if (!c.hasClients) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (c.hasClients) _scrollTo(c, index, extent);
      });
      return;
    }
    final view = c.position.viewportDimension;
    final top = index * extent;
    var target = c.offset;
    if (top < c.offset + extent) target = top - extent;
    if (top + extent > c.offset + view - extent) target = top + 2 * extent - view;
    c.jumpTo(target.clamp(0.0, c.position.maxScrollExtent));
  }

  void _say(String text) {
    _toastTimer?.cancel();
    setState(() => _toast = text);
    _toastTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _toast = null);
    });
  }

  Future<void> _toggleFavorite(int index) async {
    if (index < 0 || index >= _chans.length) return;
    final ch = _chans[index];
    final on = await MaTvMemory.toggleFavorite(ch.id);
    if (!mounted) return;
    setState(() {
      _favorites = MaTvMemory.favorites.toSet();
      final server = _cats.where((c) => c.kind != 'fav' && c.kind != 'recent' && !_isAction(c)).toList();
      final current = _cats[_cat].id;
      _cats = _localCats(server);
      _cat = _idx(_cats.indexWhere((c) => c.id == current), _cats.length);
    });
    _say(on ? '${ch.name} · ${_tn('ajoutée aux favoris', 'added to favourites', 'добавлен в избранное', '已加入收藏')}' : '${ch.name} · ${_tn('retirée des favoris', 'removed from favourites', 'убран из избранного', '已取消收藏')}');
  }

  /// Entries of the list that open a page rather than list channels.
  static bool _isAction(MaTvCategory c) => maTvIsAction(c);

  bool get _onAction => _cats.isNotEmpty && _isAction(_cats[_cat]);

  void _openAction(MaTvCategory c) {
    if (c.kind == 'rec') {
      unawaited(_openRecordings());
    } else if (c.kind == 'sports') {
      unawaited(_openSports());
    } else {
      unawaited(_openSearch());
    }
  }

  Future<void> _openRecordings() async {
    await Navigator.of(context, rootNavigator: true).push<void>(maTvRoute((_) => const MaTvRecordingsScreen()));
    if (mounted) _focus.requestFocus();
  }

  /// The day's matches; « Regarder » on one plays its channel, with the
  /// other channels of the match to zap through.
  Future<void> _openSports() async {
    final pick = await Navigator.of(context, rootNavigator: true).push<MaTvSportsPick>(
      maTvRoute((_) => const MaTvSportsScreen()),
    );
    if (!mounted) return;
    _focus.requestFocus();
    if (pick == null) return;
    setState(() {
      _chans = pick.channels;
      _chan = pick.index;
    });
    await _play(pick.index);
  }

  /// Types a channel's name, number or programme; the one picked plays, with
  /// the other results to zap through.
  Future<void> _openSearch() async {
    final pick = await Navigator.of(context, rootNavigator: true).push<({List<MaTvChannel> channels, int index})>(
      maTvRoute((_) => const MaTvSearchScreen()),
    );
    if (!mounted) return;
    _focus.requestFocus();
    if (pick == null) return;
    setState(() {
      _chans = pick.channels;
      _chan = pick.index;
    });
    await _play(pick.index);
  }

  Future<void> _openGrid() async {
    if (_chans.isEmpty) return;
    final cat = _cats.isEmpty ? null : _cats[_cat];
    final pick = await Navigator.of(context, rootNavigator: true).push<MaTvGuidePick>(
      maTvRoute((_) => MaTvGuideScreen(channels: _chans, startIndex: _chan, categoryLabel: cat?.label ?? '')),
    );
    if (!mounted) return;
    _focus.requestFocus();
    if (pick != null) await _play(pick.index, replay: pick.replay);
  }

  Future<void> _play(int index, {MaTvProgram? replay}) async {
    if (index < 0 || index >= _chans.length) return;
    final cat = _cats.isEmpty ? null : _cats[_cat];
    await Navigator.of(context, rootNavigator: true).push(
      maTvRoute<void>(
        (_) => MaTvPlayerScreen(
          channels: _chans,
          startIndex: index,
          categoryId: cat?.id ?? 'all',
          categoryLabel: cat?.label ?? '',
          categories: [for (final c in _cats) if (!_isAction(c)) c],
          startReplay: replay,
          kids: widget.kids,
        ),
      ),
    );
    if (!mounted) return;
    // Back from the player: land on the channel watched last.
    final last = MaTvMemory.lastChannel;
    final server = _cats.where((c) => c.kind != 'fav' && c.kind != 'recent' && !_isAction(c)).toList();
    final current = _cats.isEmpty ? '' : _cats[_cat].id;
    setState(() {
      _favorites = MaTvMemory.favorites.toSet();
      _cats = _localCats(server);
      final ci = _cats.indexWhere((c) => c.id == MaTvMemory.lastCategory && !_isAction(c));
      _cat = ci >= 0 ? ci : _idx(_cats.indexWhere((c) => c.id == current), _cats.length);
      if (_isAction(_cats[_cat])) _column = 0;
      _now = DateTime.now();
    });
    await _openCategory(_cat);
    final i = _chans.indexWhere((c) => c.id == last);
    if (i >= 0 && mounted) {
      setState(() => _chan = i);
      _scrollTo(_chanScroll, i, MaTvChannelRow.height + 6);
    }
    _focus.requestFocus();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (!event.isActionable || _cats.isEmpty) return KeyEventResult.ignored;
    // Nothing in the channel column (an action entry, an empty category):
    // the keys work on the list of categories instead of doing nothing.
    if (_column == 1 && _chans.isEmpty && !_loadingChans) _column = 0;
    final key = event.logicalKey;
    if (key.isBackKey && _column == 1 && !_narrow) {
      setState(() => _column = 0);
      return KeyEventResult.handled;
    }
    // Haut / Bas, CH+ / CH− et les touches de page : la liste fait le tour
    // sur un appui, s'arrête au bout quand la touche reste enfoncée.
    if (key.isUpKey || key.isDownKey || (remoteListDelta(key) != 0 && _column == 1)) {
      if (_column == 0) {
        final next = remoteListMove(event, _cat, _cats.length) ?? _cat;
        if (next != _cat) {
          unawaited(_openCategory(next));
          _scrollTo(_catScroll, next, MaTvCategoryList.rowHeight);
        }
      } else if (_chans.isNotEmpty) {
        setState(() => _chan = remoteListMove(event, _chan, _chans.length) ?? _chan);
        _scrollTo(_chanScroll, _chan, MaTvChannelRow.height + 6);
        _scheduleDetails();
      }
      return KeyEventResult.handled;
    }
    if ((key.isRightKey || key.isSelectKey) && _column == 0 && _onAction) {
      if (event is KeyDownEvent) _openAction(_cats[_cat]);
      return KeyEventResult.handled;
    }
    if (key.isRightKey) {
      if (_column == 0) {
        setState(() => _column = 1);
      } else {
        // From the channels, RIGHT goes into the hours: the programme grid.
        unawaited(_openGrid());
      }
      return KeyEventResult.handled;
    }
    if (key.isLeftKey) {
      if (_column == 1) {
        setState(() => _column = 0);
        return KeyEventResult.handled;
      }
      // From the categories, LEFT goes on to the app's side menu.
      return KeyEventResult.ignored;
    }
    if (key.isContextMenuKey && _column == 1) {
      unawaited(_toggleFavorite(_chan));
      return KeyEventResult.handled;
    }
    if (key.isSelectKey && event is KeyDownEvent) {
      if (_column == 0) {
        setState(() => _column = 1);
      } else {
        unawaited(_play(_chan));
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _column == 0 || _narrow,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _column == 1) setState(() => _column = 0);
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF0B0B0D),
        body: NavigationLayout(
          activeRoute: Destinations.liveTvGuide,
          child: VjodSectionPage(
            VjodSection.direct,
            child: Focus(
              focusNode: _focus,
              autofocus: true,
              onKeyEvent: _onKey,
              child: SafeArea(child: _body()),
            ),
          ),
        ),
      ),
    );
  }

  Widget _body() {
    if (_loading) return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    if (_failed) return _unreachable();
    return MaTvBrowserView(
      categories: _cats,
      category: _cat,
      channels: _chans,
      channel: _chan,
      column: _column,
      now: _now,
      favorites: _favorites,
      details: _detailsFor != null && _chans.isNotEmpty && _chans[_chan.clamp(0, _chans.length - 1)].id == _detailsFor
          ? _details
          : const [],
      showDetails: _wide,
      narrow: _narrow,
      loadingChannels: _loadingChans,
      channelsFailed: _chansFailed,
      toast: _toast,
      catScroll: _catScroll,
      chanScroll: _chanScroll,
      onCategory: (i) {
        setState(() => _column = 0);
        if (_isAction(_cats[i])) {
          setState(() => _cat = i);
          _openAction(_cats[i]);
          return;
        }
        unawaited(_openCategory(i));
      },
      onChannel: (i) {
        if (_narrow || (i == _chan && _column == 1)) {
          unawaited(_play(i));
        } else {
          setState(() {
            _chan = i;
            _column = 1;
          });
          _scheduleDetails();
        }
      },
      onChannelLongPress: (i) => unawaited(_toggleFavorite(i)),
      onJellyfinGuide: widget.kids ? null : () => context.push('${Destinations.liveTvGuide}?jellyfin=1'),
      onGrid: () => unawaited(_openGrid()),
      title: widget.kids ? _tn('TV des enfants', 'Kids TV', 'Детское ТВ', '少儿电视') : 'Ma TV',
    );
  }

  Widget _unreachable() {
    final cut = maTvAccessCut();
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              cut
                  ? _tn('Accès à Ma TV coupé', 'Ma TV access cut off', 'Доступ к Ma TV отключён', 'Ma TV 访问已被关闭')
                  : _tn('Ma TV ne répond pas', 'Ma TV isn’t responding', 'Ma TV не отвечает', 'Ma TV 无响应'),
              style: const TextStyle(color: MaTvColors.ink, fontSize: 22, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Text(
              cut
                  ? _tn('L\'administrateur a coupé l\'accès de ce profil à la TV et aux films IPTV. Demande-lui de le rétablir.', 'The admin cut this profile off from TV and IPTV films. Ask them to restore it.', 'Администратор отключил этому профилю ТВ и IPTV-фильмы. Попроси вернуть доступ.', '管理员已关闭此用户的电视和 IPTV 影片访问，请联系其恢复。')
                  : _tn('Ma TV n\'a pas répondu. Elle redémarre peut-être, réessaie dans un instant.', 'Ma TV didn\'t answer. It may be restarting, try again in a moment.', 'Ma TV не ответила. Возможно, перезапускается — попробуй чуть позже.', 'Ma TV 没有响应，可能正在重启，请稍后再试。'),
              textAlign: TextAlign.center,
              style: const TextStyle(color: MaTvColors.mute, fontSize: 15),
            ),
            const SizedBox(height: 18),
            Wrap(
              spacing: 12,
              children: [
                FilledButton(autofocus: true, onPressed: () => _load(fresh: true), child: Text(_tn('Réessayer', 'Try again', 'Повторить', '重试'))),
                OutlinedButton(
                  onPressed: () => context.push('${Destinations.liveTvGuide}?jellyfin=1'),
                  child: Text(_tn('Guide Jellyfin', 'Jellyfin guide', 'Гид Jellyfin', 'Jellyfin 指南')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The browser's layout, drawn from plain data (the captures use it as is).
class MaTvBrowserView extends StatelessWidget {
  final List<MaTvCategory> categories;
  final int category;
  final List<MaTvChannel> channels;
  final int channel;
  final int column;
  final DateTime now;
  final Set<String> favorites;
  final List<MaTvProgram> details;
  final bool showDetails;
  final bool narrow;
  final bool loadingChannels;

  /// Ma TV didn't answer for the list (as opposed to an empty category).
  final bool channelsFailed;
  final String? toast;
  final ScrollController? catScroll;
  final ScrollController? chanScroll;
  final ValueChanged<int>? onCategory;
  final ValueChanged<int>? onChannel;
  final ValueChanged<int>? onChannelLongPress;
  final VoidCallback? onJellyfinGuide;
  final VoidCallback? onGrid;
  final String title;

  const MaTvBrowserView({
    super.key,
    required this.categories,
    required this.category,
    required this.channels,
    required this.channel,
    required this.column,
    required this.now,
    this.favorites = const {},
    this.details = const [],
    this.showDetails = true,
    this.narrow = false,
    this.loadingChannels = false,
    this.channelsFailed = false,
    this.toast,
    this.catScroll,
    this.chanScroll,
    this.onCategory,
    this.onChannel,
    this.onChannelLongPress,
    this.onJellyfinGuide,
    this.onGrid,
    this.title = 'Ma TV',
  });

  @override
  Widget build(BuildContext context) {
    final cat = categories.isEmpty ? null : categories[category.clamp(0, categories.length - 1)];
    final selected = channels.isEmpty ? null : channels[channel.clamp(0, channels.length - 1)];
    final header = Padding(
      padding: EdgeInsets.fromLTRB(narrow ? 16 : 28, 18, narrow ? 16 : 28, 12),
      child: Row(
        children: [
          Text(title, style: const TextStyle(color: MaTvColors.ink, fontSize: 26, fontWeight: FontWeight.w800)),
          const SizedBox(width: 14),
          if (cat != null)
            Flexible(
              child: Text(
                '${cat.label} · ${channels.length} ${_tn('chaînes', 'channels', 'каналов', '个频道')}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: MaTvColors.mute, fontSize: 15),
              ),
            ),
          const Spacer(),
          if (!narrow && !PlatformDetection.isWeb)
            Text(_tn('OK regarder · DROITE grille · MENU favori', 'OK watch · RIGHT guide · MENU favourite', 'OK смотреть · ВПРАВО сетка · МЕНЮ избранное', '确定 观看 · 右 节目表 · 菜单 收藏'), style: const TextStyle(color: MaTvColors.faint, fontSize: 12.5)),
          const SizedBox(width: 14),
          if (onGrid != null)
            TextButton.icon(
              onPressed: onGrid,
              icon: const Icon(Icons.grid_view_rounded, size: 18, color: MaTvColors.mute),
              label: Text(_tn('Grille', 'Guide', 'Сетка', '节目表'), style: const TextStyle(color: MaTvColors.mute)),
            ),
          if (onJellyfinGuide != null)
            TextButton(
              onPressed: onJellyfinGuide,
              child: Text(_tn('Guide Jellyfin', 'Jellyfin guide', 'Гид Jellyfin', 'Jellyfin 指南'), style: const TextStyle(color: MaTvColors.mute)),
            ),
          const SizedBox(width: 8),
          Text(maTvTime(now), style: const TextStyle(color: MaTvColors.ink, fontSize: 20, fontWeight: FontWeight.w700)),
        ],
      ),
    );
    final list = loadingChannels && channels.isEmpty
        ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
        : MaTvChannelList(
            channels: channels,
            selected: channel,
            focused: column == 1,
            now: now,
            favorites: favorites,
            controller: chanScroll,
            onTap: onChannel,
            onLongPress: onChannelLongPress,
            emptyText: channelsFailed
                ? _tn('Ma TV ne répond pas pour le moment. Reviens sur la catégorie pour réessayer.', 'Ma TV isn’t responding right now. Come back to the category to try again.', 'Ma TV пока не отвечает. Вернись в категорию, чтобы повторить.', 'Ma TV 暂无响应，返回该分类重试。')
                : cat?.kind == 'search'
                ? _tn('OK pour chercher une chaîne par son nom, son numéro ou un programme.', 'OK to find a channel by name, number or programme.', 'OK — найти канал по названию, номеру или передаче.', '按确定按名称、编号或节目查找频道。')
                : cat?.kind == 'sports'
                ? _tn('OK pour voir les matchs du jour : score en direct, cotes et chaîne qui le diffuse.', 'OK to see today’s matches: live score, odds and the channel showing it.', 'OK — матчи дня: счёт, коэффициенты и канал трансляции.', '按确定查看今日比赛：实时比分、赔率和直播频道。')
                : cat?.kind == 'rec'
                ? _tn('OK pour voir les enregistrements et en programmer (la télé peut rester éteinte).', 'OK to see recordings and plan some (the TV can stay off).', 'OK — записи и планирование (телевизор можно выключить).', '按确定查看和安排录制（电视可以关着）。')
                : cat?.kind == 'fav'
                ? _tn('Pas encore de favori : MENU (ou appui long) sur une chaîne pour l’ajouter.', 'No favourites yet: MENU (or long press) on a channel to add it.', 'Избранного пока нет: МЕНЮ (или долгое нажатие) на канале.', '还没有收藏：在频道上按菜单（或长按）添加。')
                : null,
          );
    Widget body;
    if (narrow) {
      body = Column(
        children: [
          SizedBox(
            height: 46,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: categories.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, i) {
                final on = i == category;
                return GestureDetector(
                  onTap: onCategory == null ? null : () => onCategory!(i),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: on ? MaTvColors.ink : MaTvColors.row,
                      borderRadius: BorderRadius.circular(22),
                    ),
                    child: Text(
                      categories[i].label,
                      style: TextStyle(color: on ? Colors.black : MaTvColors.ink, fontWeight: FontWeight.w600),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: list)),
        ],
      );
    } else {
      body = Padding(
        padding: const EdgeInsets.fromLTRB(28, 0, 28, 18),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 230,
              child: MaTvCategoryList(
                categories: categories,
                selected: category,
                focused: column == 0,
                controller: catScroll,
                onTap: onCategory,
              ),
            ),
            const SizedBox(width: 18),
            Expanded(child: list),
            if (showDetails) ...[
              const SizedBox(width: 18),
              SizedBox(
                width: 380,
                child: SingleChildScrollView(
                  child: MaTvDetailsPane(channel: selected, programs: details, now: now),
                ),
              ),
            ],
          ],
        ),
      );
    }
    return Stack(
      children: [
        Column(children: [header, Expanded(child: body)]),
        if (toast != null)
          Positioned(
            bottom: 28,
            left: 0,
            right: 0,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                decoration: BoxDecoration(color: MaTvColors.panel, borderRadius: BorderRadius.circular(22)),
                child: Text(toast!, style: const TextStyle(color: MaTvColors.ink, fontSize: 15)),
              ),
            ),
          ),
      ],
    );
  }
}
