// The live player of Ma TV, like TiviMate: DOWN / UP zap inside the category
// (CH+ / CH- too), OK opens the channel list over the picture, LEFT / RIGHT go
// back or forward 30 s in the live (out of the seedbox's buffer of the last
// minutes), a long OK or MENU the options (sources, favourite, watch from the
// start, replay, guide grid, quality), PLAY/PAUSE pauses and picks up where it
// stopped, BACK closes what is open, then returns to live, then leaves. Digits
// jump to a number. The relay on the seedbox does the rest: best source
// first, the next one if it drops, one connection shared by everyone.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';

import '../../../data/services/sport/match_catch_up.dart';
import '../../../data/services/sport/score_guard.dart';
import '../../../data/services/vjod/ma_tv.dart';
import '../../../data/services/vjod/ma_tv_ceiling.dart';
import '../../../data/services/vjod/ma_tv_health.dart';
import '../../../platform/pip_service.dart';
import '../../../data/services/vjod/background_playback.dart';
import '../../../data/services/vjod/ma_tv_multiview.dart';
import '../../../data/services/vjod/ma_tv_recordings.dart';
import '../../../data/services/vjod/ma_tv_reports.dart';
import '../../../data/services/vjod/playback_trouble.dart';
import '../../../data/services/vjod/ma_tv_sports.dart';
import '../../../data/services/vjod/stall_memory.dart';
import '../../../data/services/vjod/tv_sources.dart';
import '../../../util/focus/dpad_keys.dart';
import '../../../util/focus/remote_list_nav.dart';
import '../../../util/fullscreen_helper.dart';
import '../../../util/platform_detection.dart';
import '../../../util/system_ui.dart';
import '../../../util/vjod_text.dart';
import '../../screensaver/screensaver_controller.dart';
import '../../widgets/live_tv/tv_sources_panel.dart';
import '../../widgets/vjod/report_problem.dart';
import 'ma_tv_guide.dart';
import 'ma_tv_multiview_screen.dart';
import 'ma_tv_recordings_screen.dart';
import 'ma_tv_widgets.dart';
import 'tv_engine.dart';
import 'vjod_player_band.dart';
import '../../../util/vjod_sleep_timer.dart';
import '../../../playback/second_screen/second_screen.dart';
import '../../../playback/second_screen/second_screen_state.dart';
import '../../widgets/vjod/second_screen_dialog.dart';
import '../../../playback/media3_fallback.dart';
import '../../../playback/app_away.dart';
import '../../../playback/iptv_exo_policy.dart';
import '../../../playback/remote_play_yield.dart';

enum _Overlay { none, guide, list, sources, replay }

class MaTvPlayerScreen extends StatefulWidget {
  final List<MaTvChannel> channels;
  final int startIndex;
  final String categoryId;
  final String categoryLabel;
  final List<MaTvCategory> categories;

  /// A past programme to open in replay rather than the live channel.
  final MaTvProgram? startReplay;

  /// VJOD 5.78 : le match à rattraper dès l'ouverture (fiche de Sport).
  final SportEvent? catchUp;

  /// Kids Mode: only the channels given, no sources, no other categories.
  final bool kids;

  /// Le moteur et le serveur des essais.
  @visibleForTesting
  static TvEngine Function()? engineForTest;
  @visibleForTesting
  static MaTvClient? clientForTest;

  const MaTvPlayerScreen({
    super.key,
    required this.channels,
    required this.startIndex,
    required this.categoryId,
    required this.categoryLabel,
    this.categories = const [],
    this.startReplay,
    this.catchUp,
    this.kids = false,
  });

  @override
  State<MaTvPlayerScreen> createState() => _MaTvPlayerScreenState();
}

/// Après une saccade : passé à une source encore reposée, à une qui a déjà
/// saccadé (toutes l'ont fait), ou à aucune.
enum _Switched { fresh, again, none }

class _MaTvPlayerScreenState extends State<MaTvPlayerScreen> with ImmersiveSystemUi {
  static const _zapDelay = Duration(milliseconds: 420);
  static const _bannerTime = Duration(seconds: 5);
  // In a browser, Ma TV first prepares the HLS version (a few seconds more).
  static final _noPictureRetry = Duration(seconds: WebTvEngine.wanted ? 30 : 14);
  static final _noPictureGiveUp = Duration(seconds: WebTvEngine.wanted ? 60 : 30);

  final _client = MaTvPlayerScreen.clientForTest ?? MaTvClient();
  // Built each time: the caps it carries follow the quality chosen and the
  // connection measured.
  TvSourcesClient get _sources => _client.sourcesClient();
  final _focus = FocusNode(debugLabel: 'MaTvPlayer');
  final _listCatScroll = ScrollController();
  final _listChanScroll = ScrollController();
  final _replayScroll = ScrollController();

  // The picture engine: ExoPlayer first (TiviMate's), mpv for a channel
  // ExoPlayer doesn't bring a picture for. See tv_engine.dart.
  TvEngine? _exo;
  TvEngine? _mpv;
  TvEngine? _apple;
  late TvEngine _engine;
  final Set<String> _mpvChannels = {};
  // Since when ExoPlayer plays the sound of the channel open without a picture.
  DateTime? _exoSoundSince;
  final List<StreamSubscription<Object?>> _subs = [];

  late List<MaTvChannel> _list;
  late int _index;
  late String _catId;
  late String _catLabel;

  DateTime _now = DateTime.now();
  Timer? _clock;
  Timer? _zapTimer;
  // VJOD 5.54 : minuterie de sommeil.
  Timer? _sleepTimer;
  DateTime? _sleepAt;
  int _sleepStep = 0;
  // VJOD 5.55 : l'image du zapping ne reste que le temps du zapping (4 s au
  // plus), pour ne jamais rester par-dessus une chaîne qui joue.
  bool _zapCover = false;
  Timer? _zapCoverTimer;
  Timer? _bannerTimer;
  Timer? _watchdog;
  Timer? _summaryTimer;
  Timer? _numberTimer;
  Timer? _refreshTimer;

  // Sports (Ma TV 3.55): the match on this channel, a word on a goal, and
  // kick-off of a match asked about. Read every minute, never in Kids Mode.
  Timer? _sportsTimer;
  Timer? _flashTimer;
  Timer? _sportSoon;
  SportEvent? _sport;
  String? _sportFlash;
  DateTime? _momentSeen;
  final Map<String, String> _sportStates = {};
  SportsChoices _sportsChoices = const SportsChoices(banner: false);
  bool _banner = true;

  // VJOD 5.44 : la pastille du bandeau sous le cadre de la télécommande, et
  // la chaîne d'avant (Retour y revient une fois, comme sur IPTV Deck).
  String _bandFocus = 'list';
  final List<GlobalKey> _bandKeys = [];
  String? _tunedId;
  ({List<MaTvChannel> list, int index, String catId, String catLabel})? _tunedSnap;
  ({List<MaTvChannel> list, int index, String catId, String catLabel})? _prev;
  String? _said;
  Timer? _statusTimer;

  /// Le message à l'écran. Pendant la lecture il s'efface au bout de quelques
  /// secondes : le bandeau dit alors de nouveau « Différé » ou « En pause ».
  String? get _status => _said;
  set _status(String? text) {
    _said = text;
    _statusTimer?.cancel();
    if (text != null) _statusTimer = Timer(_statusFor, _forgetStatus);
  }

  static const _statusFor = Duration(seconds: 8);

  void _forgetStatus() {
    if (!mounted) return;
    if (_failed || !_picture || _waiting || _looking || _pausedAt != null) {
      _statusTimer = Timer(_statusFor, _forgetStatus);
      return;
    }
    setState(() => _status = null);
  }

  // Back in time: how far behind live the picture is (zero = live), and
  // when it was paused.
  Duration _delay = Duration.zero;
  DateTime? _pausedAt;
  Duration _pendingDelay = Duration.zero;
  bool _seekPending = false;
  Timer? _seekTimer;
  DateTime? _selectDownAt;
  bool _selectLongFired = false;
  String? _sourceLine;
  int _tuneSeq = 0;
  DateTime? _openedAt;
  bool _picture = false;
  bool _retried = false;
  bool _failed = false;
  bool _nextSourceInFlight = false;
  DateTime? _reconnectAfter;
  MaTvChannel? _openedCh;
  final Set<String> _tried = {};
  String? _playingId;

  /// Une demande de lecture (zapper, reculer, replay, numéro…) périme les
  /// précédentes : une réponse en retard de Ma TV ne reprend plus la main.
  int _intent = 0;

  /// Le retour à la chaîne d'avant n'est pas lui-même un zapping.
  bool _goingBack = false;
  bool _leaving = false;

  /// Le moteur a été arrêté (veille, appli réduite) : « Lecture » doit rouvrir.
  bool _engineStopped = false;
  late final AppAway _away = AppAway(onAway: _onAway, onBack: _onBack);
  DateTime? _awayAt;

  /// Le flux a lâché pendant que le panneau Sources était ouvert.
  bool _reconnectMissed = false;

  /// Pendant une pause du direct, Ma TV est priée de garder la suite.
  Timer? _holdTimer;
  static const _holdEvery = Duration(seconds: 45);

  // Le replay ouvert : l'heure de son début, et ses reprises après coupure.
  DateTime? _replayFrom;
  final List<DateTime> _replayCuts = [];
  Timer? _replayTimer;
  Timer? _replayWait;
  DateTime? _replayStoppedAt;
  DateTime? _replayEndedAt;

  /// « Replay terminé » : rien ne le rouvre tout seul.
  bool _replayDone = false;
  Uri? _openedUri;

  /// Secondes passées en pause avant la première image.
  int _pausedFor = 0;
  int _numberAsk = 0;
  bool _looking = false;
  String _number = '';
  Set<String> _favorites = {};

  _Overlay _overlay = _Overlay.none;
  List<MaTvProgram> _guidePrograms = const [];
  String _guideChannel = '';
  int _guideAction = 0;

  // Channel list opened with LEFT.
  int _listColumn = 1;
  int _listCat = 0;
  List<MaTvChannel> _listChans = const [];
  int _listChan = 0;
  String _listCatId = '';

  // Replay: the past programmes of the channel, and the one playing.
  List<MaTvProgram> _replayPrograms = const [];
  int _replayIndex = 0;
  MaTvProgram? _replaying;

  MaTvChannel get _channel => _list[_index.clamp(0, _list.length - 1)];

  /// The picture never came: Ma TV hears which channel, with which player,
  /// and what the screen said.
  void _reportFailure() {
    _trouble.failed();
    final ch = _channel;
    MaTvReports.instance.play(
      _status ?? 'Pas d’image',
      channel: '${ch.number} ${ch.name}',
      player: _playerName,
      source: _sourceKind,
    );
  }

  String get _playerName => _engine.runtimeType.toString().replaceAll('TvEngine', '');
  String get _sourceKind => _replaying != null ? 'replay' : (_delay > Duration.zero ? 'différé' : 'direct');

  /// VJOD 5.91 : coupures et démarrages trop longs, envoyés tout seuls à Ma TV.
  late final PlaybackTrouble _trouble = PlaybackTrouble(
    where: 'tv',
    now: () => (player: _playerName, position: Duration.zero),
  );
  bool get _touch => !PlatformDetection.isTV;

  /// A computer (or its browser): a mouse moves over the picture, the window
  /// can go full screen.
  // Not a phone's browser: there a double tap would toggle full screen by
  // surprise and every single tap would wait for it.
  bool get _bigScreen => _touch && PlatformDetection.useDesktopUi;

  /// VJOD 5.44 : téléphone tenu droit. L'image passe en haut, les boutons et
  /// les chaînes voisines en dessous, comme sur la maquette.
  bool get _portrait {
    if (!_touch || _bigScreen) return false;
    final size = MediaQuery.sizeOf(context);
    return size.height > size.width;
  }

  /// Les chaînes qui suivent celle en cours, pour le panneau du téléphone.
  List<MaTvChannel> get _nextChannels {
    if (_list.length < 2) return const [];
    final n = _list.length - 1 < 3 ? _list.length - 1 : 3;
    return [for (var k = 1; k <= n; k++) _list[(_index + k) % _list.length]];
  }

  /// The sound level of the player, 0 to 100, kept while the app is open.
  static double _volume = 100;
  bool _volumeOpen = false;
  bool _fullscreen = false;

  Future<void> _setVolume(double v) async {
    setState(() => _volume = v.clamp(0, 100).toDouble());
    _showBanner();
    await _engine.setVolume(_volume);
  }

  Future<void> _toggleFullscreen() async {
    final next = !(await FullscreenHelper.isFullscreen());
    await FullscreenHelper.setFullscreen(next);
    if (mounted) setState(() => _fullscreen = next);
  }

  /// The mouse moved over the picture: bring the controls back for a while.
  void _wake() {
    if (!_bigScreen || _overlay != _Overlay.none) return;
    if (_banner) {
      _bannerTimer?.cancel();
      _bannerTimer = Timer(_bannerTime, () {
        if (mounted && _overlay == _Overlay.none && _number.isEmpty) setState(() => _banner = false);
      });
    } else {
      _showBanner();
    }
  }

  @override
  void initState() {
    super.initState();
    unawaited(loadSupportNumber());
    if (_bigScreen) {
      unawaited(FullscreenHelper.isFullscreen().then((v) {
        if (mounted) setState(() => _fullscreen = v);
      }));
    }
    _list = List.of(widget.channels);
    _index = widget.startIndex.clamp(0, _list.isEmpty ? 0 : _list.length - 1);
    _catId = widget.categoryId;
    _catLabel = widget.categoryLabel;

    _favorites = MaTvMemory.favorites.toSet();
    // What is scheduled, so the menu shows « Enregistrement prévu ».
    if (!widget.kids) unawaited(MaTvRecorder().list());
    // Whether Multiview may show (read once per launch).
    if (!widget.kids) unawaited(MaTvMultiview.resolve().then((_) {}));
    setImmersive(true);
    _screensaver(true);
    _away.attach();
    MaTvHealth.instance.down.addListener(_onHealth);
    _startPip();
    _startBackground();
    _engine = MaTvPlayerScreen.engineForTest != null
        ? (_apple = _attach(MaTvPlayerScreen.engineForTest!()))
        : WebTvEngine.wanted
        ? (_apple = _attach(WebTvEngine()))
        : AppleTvEngine.wanted
        ? (_apple = _attach(AppleTvEngine()))
        : _useExo
        ? (_exo = _attach(ExoTvEngine()))
        : (_mpv = _attach(MpvTvEngine()));
    _clock = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
    _refreshTimer = Timer.periodic(const Duration(minutes: 5), (_) => _refreshList());
    SecondScreen.instance.attach(this, SecondScreenSource(read: _secondScreenNow, stats: _client.matchStats));
    RemotePlayYield.attach(this);
    if (!widget.kids) {
      _sportsChoices = SportsChoices.read();
      final c = _sportsChoices;
      if (c.on || c.banner || c.teams.isNotEmpty || c.reminders.isNotEmpty) {
        unawaited(_readSports());
        _sportsTimer = Timer.periodic(const Duration(seconds: 60), (_) => unawaited(_readSports()));
      }
    }
    if (_list.isNotEmpty) {
      final replay = widget.startReplay;
      final missed = widget.catchUp;
      if (missed != null && !WebTvEngine.wanted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_startCatchUp(missed));
        });
      } else if (replay != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _playReplay(replay);
        });
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _tune(immediate: true);
        });
      }
    }
  }

  bool get _useExo => TvEngineChoice.exoWanted;

  /// The engine for [ch]: mpv when chosen, or when ExoPlayer brought no
  /// picture for this channel earlier in the session.
  TvEngine _engineFor(MaTvChannel ch) {
    // In a browser, Ma TV's relay; on the Mac and iPhone, Moonfin's Apple
    // player. Both kept in [_apple]: the single engine of those platforms.
    if (MaTvPlayerScreen.engineForTest != null) return _apple!;
    if (WebTvEngine.wanted) return _apple ??= _attach(WebTvEngine());
    if (AppleTvEngine.wanted) return _apple ??= _attach(AppleTvEngine());
    final mpv = !_useExo || (TvEngineChoice.value == 'auto' && _mpvChannels.contains(ch.id));
    if (mpv) return _mpv ??= _attach(MpvTvEngine());
    // A crash from here on is ExoPlayer's in IPTV (VJOD 5.14).
    unawaited(Media3Fallback.instance.playing(Media3Fallback.iptvMark));
    return _exo ??= _attach(ExoTvEngine());
  }

  /// Listens to [e]; only the engine on screen is heard.
  TvEngine _attach(TvEngine e) {
    _subs.add(e.firstFrame.listen((_) {
      if (!identical(e, _engine) || _picture) return;
      _picture = true;
      _failed = false;
      _reconnectMissed = false;
      _trouble.picture();
      _zapCover = false;
      _armSmooth(_waiting);
      // La réserve se remplit encore derrière la première image : ce n'est pas
      // une saccade, sauf si cela dure.
      if (_waiting && _replaying == null && _delay == Duration.zero) _armFreeze(_longFreeze);
      final opened = _openedAt;
      if (!mounted) return;
      // How long the picture took, shown a moment: the number to compare
      // from one source, channel or box to another.
      final secs = opened == null ? null : DateTime.now().difference(opened).inMilliseconds / 1000;
      final shown = secs == null
          ? null
          : '${_t('Image en', 'Picture in', 'Картинка за', '画面用时')} ${secs.toStringAsFixed(1).replaceAll('.', ',')} s · ${e.name}';
      setState(() => _status = shown);
      Timer(const Duration(seconds: 4), () {
        if (mounted && shown != null && _status == shown) setState(() => _status = null);
      });
    }));
    // Le moteur redit la même chose à chaque nouvelle (plusieurs fois par
    // seconde sur ExoPlayer) : seuls les changements comptent.
    _subs.add(e.buffering.listen((b) {
      if (!identical(e, _engine) || b == _waiting) return;
      _waiting = b;
      if (!mounted || !_picture) return;
      final label = _t('Mise en mémoire…', 'Buffering…', 'Буферизация…', '缓冲中…');
      if (b || _status == label) setState(() => _status = b ? label : null);
      if (_pausedAt == null) _trouble.buffering(b);
      _onBuffering(b);
    }));
    _subs.add(e.errors.listen((_) {
      if (!identical(e, _engine) || !mounted) return;
      final wasPlaying = _picture;
      if (_pausedAt != null) {
        // En pause : « Lecture » rouvrira au même endroit, pas avant.
        if (_replaying != null && wasPlaying && e.position > Duration.zero) _replayPos = e.position;
        _picture = false;
        _engineStopped = true;
        return;
      }
      // Un écho du même échec : le message affiché dit déjà ce qui se passe.
      if (!wasPlaying && (_failed || _engineStopped || _reconnectAfter != null || (_replayWait?.isActive ?? false))) {
        return;
      }
      // Before the picture, mpv only when ExoPlayer itself is at fault (decoder,
      // format), or after a retry for an error that tells nothing; a source
      // that doesn't answer is retried by the watchdog, then the next source.
      if (!wasPlaying &&
          e is ExoTvEngine &&
          IptvExoPolicy.onExoError(e.lastTrouble, retried: _retried) == IptvStep.toMpv &&
          _fallBackToMpv()) {
        return;
      }
      setState(() => _status = wasPlaying ? _t('Lecture interrompue, reconnexion…', 'Playback interrupted, reconnecting…', 'Воспроизведение прервано, переподключение…', '播放中断，正在重连…') : _t('Le flux ne démarre pas, nouvel essai…', 'The stream won’t start, trying again…', 'Поток не запускается, новая попытка…', '流无法启动，正在重试…'));
      if (wasPlaying) {
        // Back to no picture: a recovery before the reconnect delay sets it
        // again and cancels the reopen.
        _picture = false;
        _trouble.interrupted();
        if (_replaying != null) {
          _replayCut(e.position);
        } else {
          _reconnect();
        }
      }
    }));
    // The picture had started and the stream ended anyway (the link to the
    // seedbox dropped, the provider closed…): open the same address again.
    _subs.add(e.completed.listen((done) {
      if (identical(e, _engine) && done == true && mounted && _catchUp && _replaying != null && _picture) {
        _catchReplayEnded();
        return;
      }
      if (identical(e, _engine) && done == true && mounted && _replaying != null && _picture) {
        _replayEnded(e.position);
        return;
      }
      if (!identical(e, _engine) || done != true || !mounted || _replaying != null || _pausedAt != null || !_picture) {
        return;
      }
      _picture = false;
      _trouble.interrupted();
      _reconnect();
    }));
    return e;
  }

  /// ExoPlayer brought no picture for the channel open: mpv takes over for
  /// it, for the rest of the session. False when there is nothing to fall
  /// back to.
  bool _fallBackToMpv() {
    final ch = _openedCh;
    if (ch == null || TvEngineChoice.value != 'auto' || _engine is! ExoTvEngine) return false;
    // Un replay ou un différé passe à mpv à la même adresse.
    final uri = _openedUri;
    if (uri == null) return false;
    _mpvChannels.add(ch.id);
    setState(() => _status = _t('Pas d’image avec ExoPlayer : essai avec mpv…', 'No picture with ExoPlayer: trying mpv…', 'Нет картинки с ExoPlayer: пробуем mpv…', 'ExoPlayer 无画面：改用 mpv…'));
    unawaited(_open(ch, uri));
    return true;
  }

  // ---------------------------------------------------------------- adapting to the connection
  final List<DateTime> _stalls = [];
  final StallMemory _stalled = StallMemory();
  bool _waiting = false;

  /// Le temps laissé à la source qu'on vient de prendre.
  Timer? _switchRest;

  /// Les sources essayées depuis que l'image est bloquée.
  final Set<String> _frozenOn = {};
  bool _frozenSaid = false;
  Timer? _freezeTimer;

  static const _stallWindow = Duration(seconds: 45);
  static const _stallsToSwitch = 2;
  static const _longFreeze = Duration(seconds: 5);
  static const _afterSwitch = Duration(seconds: 8);

  /// The picture stops to fill its buffer. Two stops within 45 seconds, or
  /// one that lasts [_longFreeze], move the channel to another source; the
  /// relay changes it under the picture, nothing to reopen.
  void _onBuffering(bool b) {
    _freezeTimer?.cancel();
    _freezeTimer = null;
    _armSmooth(b);
    if (!b) {
      _frozenOn.clear();
      if (_frozenSaid) {
        _frozenSaid = false;
        // En pause, le message de la pause reste.
        if (_pausedAt == null) {
          setState(() => _status = null);
          _showBanner(time: const Duration(seconds: 2));
        }
      }
    }
    if (!b || _replaying != null || _delay > Duration.zero) return;
    final now = DateTime.now();
    _stalls
      ..removeWhere((t) => now.difference(t) > _stallWindow)
      ..add(now);
    if (_stalls.length >= _stallsToSwitch) {
      unawaited(_switchAndWatch(_t('saccades répétées', 'repeated stutters', 'частые подтормаживания', '反复卡顿')));
      return;
    }
    _armFreeze(_longFreeze);
  }

  /// Toujours bloquée après [after] : une autre source, puis la suivante tant
  /// que l'image ne repart pas. Un seul tour : après la dernière ([last]), on
  /// le dit et on s'arrête.
  void _armFreeze(Duration after, {bool last = false}) {
    _freezeTimer?.cancel();
    _freezeTimer = Timer(after, () {
      if (!last) {
        unawaited(_switchAndWatch(_t('image bloquée', 'frozen picture', 'картинка застыла', '画面冻结')));
        return;
      }
      _frozenSaid = true;
      setState(() => _status = _t('Image bloquée sur toutes les sources · essaie une autre chaîne', 'Picture frozen on every source · try another channel', 'Картинка застыла на всех источниках · попробуй другой канал', '所有片源画面均冻结 · 请换其他频道'));
      _reportFailure();
      _showBanner(time: const Duration(minutes: 5));
    });
  }

  Future<void> _switchAndWatch(String why) async {
    final seq = _tuneSeq;
    final got = await _switchForStalls(why);
    if (!mounted || seq != _tuneSeq || !_waiting || !_picture || _pausedAt != null) return;
    if (got != _Switched.none) _armFreeze(_afterSwitch, last: got == _Switched.again);
  }

  /// Plafond appris : [_smoothFor] d'image sans saccade sur une source 4K
  /// comptent comme une lecture 4K fluide (le compteur repart à zéro).
  Timer? _smoothTimer;
  static const _smoothFor = Duration(minutes: 10);

  void _armSmooth(bool stalled) {
    _smoothTimer?.cancel();
    _smoothTimer = null;
    if (stalled || _replaying != null || _delay > Duration.zero) return;
    _smoothTimer = Timer(_smoothFor, () {
      _smoothTimer = null;
      unawaited(_countSmooth());
    });
  }

  Future<void> _countSmooth() async {
    final ch = _channel;
    final data = await _sources.channel(ch.number);
    if (!mounted || data == null || _channel.id != ch.id || !_picture) return;
    await MaTvCeiling.smooth(data.current?.height);
  }

  Future<_Switched> _switchForStalls(String why) async {
    final now = DateTime.now();
    if (_switchRest?.isActive ?? false) return _Switched.fresh;
    _switchRest = Timer(_afterSwitch, () {});
    _stalls.clear();
    final ch = _channel;
    final data = await _sources.channel(ch.number);
    if (!mounted || data == null || _channel.id != ch.id) return _Switched.fresh;
    final cur = data.current;
    if (cur != null) {
      _stalled.remember(ch.id, cur.key, now);
      // Plafond appris : une saccade de plus sur une source 4K de cet appareil.
      unawaited(MaTvCeiling.stalled(cur.height));
      // The box keeps a note of what its connection held, for the next picks.
      if ((cur.kbps ?? 0) > 0) MaTvDevice.lowerTo((cur.kbps! * 0.9).round());
    }
    int weight(TvSource x) => (x.kbps ?? 0) > 0 ? x.kbps! : ((x.height ?? 0) > 0 ? x.height! * 6 : 4000);
    final curWeight = cur == null ? 1 << 30 : weight(cur);
    // A source that stuttered rests 10 minutes; when they all rest, the one that
    // stuttered longest ago is tried again rather than giving up.
    final next = _stalled.candidates(ch.id, data.sources, cur?.key, now);
    final rest = next.sources;
    if (rest.isEmpty) {
      setState(() => _status = '${_t('Ça saccade', 'Stuttering', 'Подтормаживает', '卡顿')} ($why) ${_t('et aucune autre source à essayer', 'and no other source to try', 'и других источников нет', '且没有其他片源可试')}');
      _reportFailure();
      _showBanner(time: const Duration(seconds: 6));
      return _Switched.none;
    }
    // Same picture or lighter first (the connection may be what's short),
    // in the relay's own order; heavier ones after.
    final lighter = rest.where((x) => weight(x) <= curWeight).toList();
    final pick = lighter.isNotEmpty ? lighter.first : rest.first;
    setState(() => _status = '${_t('Ça saccade', 'Stuttering', 'Подтормаживает', '卡顿')} ($why) : '
        '${next.retry ? '${_t('toutes ont saccadé, on réessaie', 'all stuttered, trying again', 'все подтормаживали, пробуем снова', '都卡过，重试')} ' : ''}'
        '${_t('source', 'source', 'источник', '片源')} ${pick.rank}/${data.sources.length} '
        '${pick.resolutionLabel.isEmpty ? pick.quality : pick.resolutionLabel}…');
    _showBanner(time: const Duration(seconds: 6));
    await _sources.prefer(data.id, pick.key);
    if (cur != null) _frozenOn.add(cur.key);
    return _frozenOn.add(pick.key) ? _Switched.fresh : _Switched.again;
  }

  void _screensaver(bool on) {
    final getIt = GetIt.instance;
    if (!getIt.isRegistered<ScreensaverController>()) return;
    final saver = getIt<ScreensaverController>();
    on ? saver.holdPlayback(this) : saver.releasePlayback(this);
  }

  // ------------------------------------------------------- image dans l'image
  /// On a phone or tablet, leaving the app (home, another app) keeps the
  /// channel in a small window; back in VJOD, the player is as it was.
  PipService? _pip;
  bool _inPip = false;
  final List<StreamSubscription<Object?>> _pipSubs = [];

  void _startPip() {
    if (!PlatformDetection.isAndroid || PlatformDetection.isTV) return;
    if (!GetIt.instance.isRegistered<PipService>()) return;
    final pip = _pip = GetIt.instance<PipService>();
    unawaited(pip.enableAutoPiP(true, owner: this));
    _pipSubs.add(pip.onPiPChanged.listen((on) {
      if (!mounted) return;
      setState(() {
        _inPip = on;
        // Panels and banners would only clutter the small window.
        if (on) {
          _overlay = _Overlay.none;
          _banner = false;
        }
      });
      if (!on) _showBanner();
      // La petite fenêtre a fermé le panneau Sources : ce qui avait lâché
      // derrière repart.
      if (on && _reconnectMissed && !_picture) _reopenHere();
    }));
    _pipSubs.add(pip.onPiPAction.listen((action) {
      if (action == 'playPause') _playPause();
    }));
  }

  /// Screen off or app reduced: the channel plays on, with its notification.
  void _startBackground() {
    final ch = _list.isEmpty ? null : _channel;
    unawaited(VjodBackgroundPlayback.start(
      this,
      title: ch == null ? 'VJOD' : '${ch.number}  ${ch.name}',
      text: ch?.programAt(DateTime.now())?.title ?? 'TV en direct',
      onCommand: (cmd) {
        if (!mounted) return;
        if (cmd == 'playPause') {
          _playPause();
        } else if (cmd == 'pause') {
          // VJOD 5.55 : écouteurs débranchés, ou son pas autorisé en fond
          // (là, [_away] s'en charge).
          if (_inMultiview) {
            MaTvMultiviewScreen.goAway();
          } else if (!_away.isAway) {
            _setPlaying(false);
          }
        } else if (cmd == 'stop') {
          _leave();
        }
      },
    ));
  }

  void _stopPip() {
    for (final s in _pipSubs) {
      unawaited(s.cancel());
    }
    _pipSubs.clear();
    final pip = _pip;
    if (pip != null) unawaited(pip.enableAutoPiP(false, owner: this));
  }

  @override
  void dispose() {
    _trouble.close();
    _stopPip();
    unawaited(VjodBackgroundPlayback.stop(this));
    _screensaver(false);
    _releaseHold();
    _away.detach();
    MaTvHealth.instance.down.removeListener(_onHealth);
    for (final t in [_statusTimer, _switchRest, _holdTimer, _replayTimer, _replayWait, _zapCoverTimer, _sleepTimer, _clock, _zapTimer, _bannerTimer, _watchdog, _summaryTimer, _numberTimer, _refreshTimer, _seekTimer, _freezeTimer, _smoothTimer, _sportsTimer, _flashTimer, _sportSoon]) {
      t?.cancel();
    }
    for (final s in _subs) {
      s.cancel();
    }
    _stopCatchUp();
    SecondScreen.instance.detach(this);
    RemotePlayYield.detach(this);
    final exo = _exo, mpv = _mpv, apple = _apple;
    if (exo != null) unawaited(exo.dispose());
    if (mpv != null) unawaited(mpv.dispose());
    if (apple != null) unawaited(apple.dispose());
    _focus.dispose();
    _listCatScroll.dispose();
    _listChanScroll.dispose();
    _replayScroll.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- quitter, revenir
  /// Ferme vraiment le lecteur : menu, guide, multivue et replay compris.
  /// (Un simple retour, pendant un replay, ramène au direct.)
  void _leave() {
    if (!mounted || _leaving) return;
    final nav = Navigator.of(context);
    final mine = ModalRoute.of(context);
    if (mine == null || !mine.isActive) return;
    _leaving = true;
    // Tout de suite : appli réduite, l'écran ne se ferme qu'au retour.
    _releaseHold();
    _stopEngine();
    // Écran éteint, ses cases joueraient jusqu'au retour.
    if (_inMultiview) MaTvMultiviewScreen.goAway();
    nav.popUntil((r) => r == mine || r.isFirst);
    if (mine.isCurrent && nav.canPop()) {
      // Écran éteint, [dispose] attend aussi : la notification et ce qui garde
      // le téléphone éveillé s'arrêtent dès maintenant.
      unawaited(VjodBackgroundPlayback.stop(this));
      nav.pop();
    } else {
      // Rien derrière : l'écran reste, « Lecture » ou OK le relance.
      _leaving = false;
      _tellPlaying();
      setState(() {
        _failed = true;
        _status = _t('Lecture arrêtée · OK pour reprendre', 'Playback stopped · OK to resume', 'Остановлено · OK — продолжить', '播放已停止 · 按 OK 继续');
      });
      _showBanner(time: const Duration(minutes: 5));
    }
  }

  /// Veille, bouton Accueil, appli réduite sans son en arrière-plan : on rend
  /// le lecteur et la connexion, quel que soit le moteur.
  void _onAway() {
    if (_leaving) return;
    _awayAt = DateTime.now();
    _stopEngine();
    _tellPlaying();
  }

  /// Rend le lecteur et la connexion ; rien de ce qui attendait ne rouvrira.
  void _stopEngine() {
    if (_replaying != null && _picture) _replayPos = _engine.position;
    _picture = false;
    _engineStopped = true;
    ++_intent;
    ++_tuneSeq;
    for (final t in [_watchdog, _zapTimer, _summaryTimer, _seekTimer, _freezeTimer, _smoothTimer, _replayTimer, _replayWait]) {
      t?.cancel();
    }
    _seekPending = false;
    _reconnectAfter = null;
    unawaited(_engine.stop().catchError((_) {}));
  }

  void _onBack() {
    final since = _awayAt;
    _awayAt = null;
    // Par-dessus (guide, multivue) ou non, la chaîne reprend dessous.
    if (since == null || !mounted || _leaving || _list.isEmpty || _inMultiview) return;
    if (_pausedAt != null || _replayDone) return;
    // Le rattrapage n'a pas avancé pendant l'absence.
    _catchAt = DateTime.now();
    if (_replaying == null && _failed) {
      _reopenHere();
      return;
    }
    if (_catchUp && _replaying != null) {
      _openCatchUpReplay(since.subtract(_delay));
    } else if (_replaying == null && _delay > Duration.zero) {
      // Là où l'image s'était arrêtée.
      unawaited(_applyDelay(DateTime.now().difference(since.subtract(_delay)), resume: true));
    } else {
      _reopenHere();
    }
  }

  /// Ma TV est revenue après une panne : la chaîne à l'écran aussi.
  void _onHealth() {
    if (MaTvHealth.instance.down.value || !mounted || _picture || _pausedAt != null || _replayDone) return;
    if (_away.isAway || _leaving || _inMultiview || _openedCh == null) return;
    _reopenHere();
  }

  /// Rouvre ce qui est à l'écran, au même endroit : direct, différé ou replay.
  void _reopenHere() {
    if (!mounted || _list.isEmpty) return;
    _failed = false;
    _reconnectMissed = false;
    _tried.clear();
    if (_pausedAt != null) {
      // « Lecture » rouvrira, avec le nouveau réglage.
      _engineStopped = true;
    } else if (_replaying != null) {
      if (_catchUp) {
        _openCatchUpReplay(DateTime.now().subtract(_delay));
      } else {
        _openReplayAt(_replayAt);
      }
    } else if (_delay > Duration.zero) {
      unawaited(_applyDelay(_delay, resume: true));
    } else {
      unawaited(_open(_channel, _client.liveUri(_channel)));
    }
  }

  // ---------------------------------------------------------------- tuning
  void _showBanner({Duration? time}) {
    _bannerTimer?.cancel();
    setState(() => _banner = true);
    _bannerTimer = Timer(time ?? _bannerTime, () {
      if (mounted && _overlay == _Overlay.none && _number.isEmpty) setState(() => _banner = false);
    });
  }

  void _tune({bool immediate = false}) {
    if (_list.isNotEmpty) {
      final ch = _channel;
      unawaited(VjodBackgroundPlayback.update(
        this,
        title: '${ch.number}  ${ch.name}',
        text: ch.programAt(DateTime.now())?.title ?? 'TV en direct',
        playing: true,
      ));
    }
    if (_list.isEmpty) return;
    ++_intent;
    if (_heldCh?.id != _channel.id) _releaseHold();
    _stopCatchUp();
    _replaying = null;
    _replayTimer?.cancel();
    _delay = Duration.zero;
    _pausedAt = null;
    _match = null;
    _guidePrograms = const [];
    _seekPending = false;
    _seekTimer?.cancel();
    _zapTimer?.cancel();
    _tried.clear();
    _stalls.clear();
    _switchRest?.cancel();
    _frozenOn.clear();
    _frozenSaid = false;
    setState(() {
      _status = _t('Ouverture…', 'Opening…', 'Открытие…', '正在打开…');
      _sourceLine = null;
      _now = DateTime.now();
      _failed = false;
    });
    _showBanner();
    final ch = _channel;
    // Zapping several channels in a row only opens the one stopped on.
    _zapTimer = Timer(immediate ? Duration.zero : _zapDelay, () => _open(ch, _client.liveUri(ch)));
    // The score of the match on the channel stopped on, without waiting a minute.
    if (_sportsTimer != null) {
      _sportSoon?.cancel();
      _sportSoon = Timer(const Duration(seconds: 4), () => unawaited(_readSports()));
    }
  }

  Future<void> _open(MaTvChannel ch, Uri? uri, {bool retry = false}) async {
    if (uri == null) {
      setState(() => _status = _t('Ma TV n’est pas configurée', 'Ma TV is not set up', 'Ma TV не настроена', 'Ma TV 尚未配置'));
      return;
    }
    if (_leaving || _away.isAway) {
      // Appli derrière : [_onBack] ou « Lecture » rouvrira.
      _engineStopped = true;
      _awayAt ??= DateTime.now();
      return;
    }
    final seq = ++_tuneSeq;
    final kind = _sourceKind;
    _engineStopped = false;
    _replayDone = false;
    _waiting = false;
    _pausedFor = 0;
    _screensaver(true);
    _tellPlaying();
    _reconnectAfter = null;
    _replayWait?.cancel();
    _trouble.open(
      '${ch.id}|$kind|${_replaying?.start}',
      channel: '${ch.number} ${ch.name}',
      title: _replaying?.title ?? '',
      source: kind,
    );
    // La chaîne d'avant est la dernière vraiment ouverte, pas une chaîne
    // seulement survolée en zappant.
    if (!retry && _replaying == null && _list.isNotEmpty && _channel.id == ch.id) {
      if (_tunedId != null && _tunedId != ch.id) _prev = _goingBack ? null : _tunedSnap;
      _goingBack = false;
      _tunedId = ch.id;
      _tunedSnap = (list: _list, index: _index, catId: _catId, catLabel: _catLabel);
    }
    _freezeTimer?.cancel();
    _freezeTimer = null;
    _picture = false;
    if (!retry && _openedCh?.id != ch.id) {
      _zapCover = true;
      _zapCoverTimer?.cancel();
      _zapCoverTimer = Timer(const Duration(seconds: 4), () {
        if (mounted && _zapCover) setState(() => _zapCover = false);
      });
    }
    _openedCh = ch;
    _openedUri = uri;
    _retried = retry;
    _openedAt = DateTime.now();
    _catchPos = null;
    _exoSoundSince = null;
    _playingId = ch.id;
    final engine = _engineFor(ch);
    if (!identical(engine, _engine)) {
      final old = _engine;
      setState(() => _engine = engine);
      unawaited(old.stop().catchError((_) {}));
      // Let the new engine's surface come up before the source is set.
      await WidgetsBinding.instance.endOfFrame;
      if (seq != _tuneSeq || !mounted) return;
    }
    try {
      await _engine.open(uri.toString(), live: _replaying == null && _delay == Duration.zero);
      if (_touch && _volume != 100) unawaited(_engine.setVolume(_volume));
    } catch (_) {
      if (seq == _tuneSeq && mounted && _engine is ExoTvEngine && _fallBackToMpv()) return;
    }
    // Quitté, ou une autre chaîne demandée, pendant l'ouverture.
    if (!mounted || seq != _tuneSeq) return;
    if (_replaying == null) unawaited(MaTvMemory.watched(ch.id, _catId));
    _watchdog?.cancel();
    _watchdog = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted || seq != _tuneSeq) {
        t.cancel();
        return;
      }
      _checkPicture(seq, ch, uri);
    });
    _summaryTimer?.cancel();
    if (_replaying == null) {
      _summaryTimer = Timer(const Duration(milliseconds: 2500), () => _fetchSummary(seq, ch));
    }
  }

  void _checkPicture(int seq, MaTvChannel ch, Uri uri) {
    if (seq != _tuneSeq || !mounted) {
      return;
    }
    if (_picture) {
      _watchdog?.cancel();
      return;
    }
    // En pause avant l'image : rien à rouvrir, et ce temps ne compte pas.
    if (_pausedAt != null) {
      _pausedFor++;
      return;
    }
    final waited = DateTime.now().difference(_openedAt ?? DateTime.now()) - Duration(seconds: _pausedFor);
    // A slow source is not ExoPlayer's fault: it keeps the channel (retry, then
    // the next source, as mpv would). It hands over only when it plays the
    // sound without a picture.
    final engine = _engine;
    if (engine is ExoTvEngine) {
      final now = DateTime.now();
      _exoSoundSince = engine.isPlaying ? (_exoSoundSince ?? now) : null;
      final since = _exoSoundSince;
      final step = IptvExoPolicy.onNoPicture(
        onExo: true,
        waited: waited,
        soundFor: since == null ? Duration.zero : now.difference(since),
      );
      if (step == IptvStep.toMpv && _fallBackToMpv()) return;
    }
    if (!_retried && waited > _noPictureRetry) {
      setState(() => _status = _t('Pas d’image, nouvel essai…', 'No picture, trying again…', 'Нет картинки, новая попытка…', '无画面，正在重试…'));
      unawaited(_open(ch, uri, retry: true));
    } else if (_retried && waited > _noPictureGiveUp - _noPictureRetry) {
      // Source failover only exists for the live channel; a replay or a
      // timeshift that gives no picture must not silently turn into live TV.
      if (_replaying != null || _delay > Duration.zero) {
        _watchdog?.cancel();
        setState(() {
          _status = _t('Pas d’image pour cette lecture · Retour pour revenir au direct', 'No picture for this playback · Back to return to live', 'Нет картинки · Назад — вернуться в эфир', '此次播放无画面 · 按返回回到直播');
          _failed = true;
        });
        _reportFailure();
        _showBanner(time: const Duration(seconds: 12));
      } else {
        unawaited(_nextSource());
      }
    }
  }

  /// The stream was playing and died: open the same address again once the
  /// player settles, unless the relay already picks up on the other side.
  void _reconnect() {
    // Live reopens the live address; a timeshift comes back where the picture
    // stopped (recomputed at fire time, the anchor grows with elapsed
    // playback) instead of restarting from the original seek point.
    final ch = _openedCh;
    final live = _delay == Duration.zero;
    if (ch == null || _replaying != null || _pausedAt != null) return;
    if (_overlay == _Overlay.sources) {
      // La source choisie dans le panneau rouvrira ; sinon, à sa fermeture.
      _reconnectMissed = true;
      return;
    }
    final when = DateTime.now().add(const Duration(milliseconds: 1200));
    final at = _reconnectAfter;
    if (at != null && at.isAfter(when)) return;
    _reconnectAfter = when;
    Timer(const Duration(milliseconds: 1200), () {
      if (!mounted || _reconnectAfter != when) return;
      _reconnectAfter = null;
      if (_picture || _replaying != null || _pausedAt != null || _openedCh?.id != ch.id) return;
      if (live) {
        final uri = _client.liveUri(ch);
        if (uri != null) unawaited(_open(ch, uri));
      } else {
        unawaited(() async {
          final seq = _tuneSeq;
          await _applyDelay(_delay);
          // _applyDelay only opens when the relay still has the buffer; when it
          // can't, surface the failure like a dead source instead of a stuck
          // screen — OK falls back to live via _tryNextSource.
          if (!mounted || _picture || _tuneSeq != seq) return;
          _watchdog?.cancel();
          setState(() {
            _status = _t('Pas d’image pour cette lecture · Retour pour revenir au direct', 'No picture for this playback · Back to return to live', 'Нет картинки · Назад — вернуться в эфир', '此次播放无画面 · 按返回回到直播');
            _failed = true;
          });
          _reportFailure();
          _showBanner(time: const Duration(seconds: 12));
        }());
      }
    });
  }

  /// Every source the automatic order put first was tried: ask the relay for
  /// the next one. Nothing left -> give up with the choice still open.
  Future<void> _nextSource() async {
    if (_nextSourceInFlight || _replaying != null || _delay > Duration.zero) return;
    _nextSourceInFlight = true;
    try {
      final ch = _channel;
      final mine = _intent;
      final data = await _sources.channel(ch.number);
      // Zappé entre-temps : cette chaîne n'est plus à l'écran.
      if (!mounted || mine != _intent) return;
      if (data == null || data.sources.isEmpty) {
        _watchdog?.cancel();
        setState(() {
          _status = _t('La chaîne ne répond pas', 'The channel isn’t responding', 'Канал не отвечает', '频道无响应');
          _failed = true;
        });
        _reportFailure();
        _showBanner(time: const Duration(seconds: 12));
        return;
      }
      final cur = data.current;
      if (cur != null) _tried.add(cur.key);
      final rest = data.sources
          .where((x) => x.key != cur?.key && !_tried.contains(x.key) && x.ok != false && !x.duplicate)
          .toList();
      // A source whose account is full elsewhere comes last.
      rest.setAll(0, [...rest.where((x) => !x.takenElsewhere), ...rest.where((x) => x.takenElsewhere)]);
      if (rest.isEmpty) {
        _watchdog?.cancel();
        setState(() {
          _status = _t('Aucune source ne répond · MENU puis Sources pour en choisir une', 'No source responds · MENU then Sources to pick one', 'Ни один источник не отвечает · МЕНЮ, затем Источники', '所有片源均无响应 · 按菜单再选片源');
          _failed = true;
        });
        _reportFailure();
        _showBanner(time: const Duration(seconds: 12));
        return;
      }
      final pick = rest.first;
      setState(() => _status = '${_t('Source', 'Source', 'Источник', '片源')} ${pick.rank}/${data.sources.length} : ${pick.resolutionLabel.isEmpty ? pick.quality : pick.resolutionLabel}…');
      await _sources.prefer(data.id, pick.key);
      if (!mounted || mine != _intent) return;
      _retried = false;
      unawaited(_open(ch, _client.liveUri(ch)));
    } finally {
      _nextSourceInFlight = false;
    }
  }

  /// The "next source" action shown when everything failed.
  void _tryNextSource() {
    if (_replayDone) {
      _goLive();
      return;
    }
    if (_engineStopped) {
      _reopenHere();
      return;
    }
    if (_replaying != null || _delay > Duration.zero) {
      _goLive();
      return;
    }
    _tried.clear();
    unawaited(_nextSource());
  }

  Future<void> _fetchSummary(int seq, MaTvChannel ch) async {
    final data = await _sources.channel(ch.number);
    if (!mounted || seq != _tuneSeq || data == null) return;
    final cur = data.current;
    if (cur == null) return;
    final details = cur.details(french: true);
    setState(() {
      _sourceLine = '${_t('Source', 'Source', 'Источник', '片源')} ${cur.rank}/${data.sources.length}${details.isEmpty ? '' : ' · $details'}';
    });
  }

  void _zap(int delta) {
    if (_list.length < 2) return;
    setState(() => _index = (_index + delta) % _list.length);
    _tune();
  }

  static const _refreshAround = 100;

  Future<void> _refreshList() async {
    if (_list.isEmpty) return;
    // Seulement ce qui est à la portée du zapping : la grille entière
    // (12 000 chaînes) fige une box, et n'est pas la liste ouverte.
    final list = _list;
    final from = (_index - _refreshAround).clamp(0, list.length);
    final to = (_index + _refreshAround).clamp(0, list.length);
    final fresh = await _client.channelsByIds([for (final c in list.sublist(from, to)) c.id]);
    if (!mounted || fresh == null || fresh.isEmpty || !identical(list, _list)) return;
    final byId = {for (final c in fresh) c.id: c};
    setState(() {
      // Les mêmes chaînes, dans le même ordre : seul le programme change.
      _list = [for (final c in list) byId[c.id] ?? c];
      _now = DateTime.now();
    });
  }

  // ---------------------------------------------------------------- number entry
  void _digit(String d) {
    _numberTimer?.cancel();
    setState(() => _number = (_number + d).length > 5 ? d : _number + d);
    _showBanner();
    _numberTimer = Timer(const Duration(milliseconds: 1400), _goNumber);
  }

  Future<void> _goNumber() async {
    final n = int.tryParse(_number);
    setState(() => _number = '');
    if (n == null) return;
    final here = _list.indexWhere((c) => c.number == n);
    if (here >= 0) {
      setState(() => _index = here);
      _tune(immediate: true);
      return;
    }
    if (widget.kids) {
      setState(() => _status = '${_t('Pas de chaîne', 'No channel', 'Нет канала', '没有频道')} $n ${_t('ici', 'here', 'здесь', '在此')}');
      _showBanner();
      return;
    }
    // Ne périme rien : le numéro peut ne pas exister.
    final mine = _intent, ask = ++_numberAsk;
    setState(() => _status = '${_t('Recherche de la chaîne', 'Looking for channel', 'Поиск канала', '正在查找频道')} $n…');
    _showBanner(time: const Duration(seconds: 30));
    _looking = true;
    final all = await _client.allChannels();
    if (ask == _numberAsk) _looking = false;
    // Zappé entre-temps : ce numéro n'est plus attendu.
    if (!mounted || mine != _intent || ask != _numberAsk) return;
    if (all == null) {
      setState(() => _status = _t('Ma TV ne répond pas', 'Ma TV is not answering', 'Ma TV не отвечает', 'Ma TV 无响应'));
      _showBanner();
      return;
    }
    final i = all.indexWhere((c) => c.number == n);
    if (i < 0) {
      setState(() => _status = '${_t('Pas de chaîne', 'No channel', 'Нет канала', '没有频道')} $n');
      _showBanner();
      return;
    }
    setState(() {
      _list = all;
      _index = i;
      _catId = 'all';
      _catLabel = _t('Toutes les chaînes', 'All channels', 'Все каналы', '全部频道');
    });
    _tune(immediate: true);
  }

  // ---------------------------------------------------------------- back in time
  /// « −1 min 30 », « −45 s ».
  static String fmtDelay(Duration d) {
    final s = d.inSeconds;
    final m = s ~/ 60, r = s % 60;
    if (m == 0) return '−$r s';
    return r == 0 ? '−$m min' : '−$m min ${r.toString().padLeft(2, '0')}';
  }

  /// LEFT / RIGHT: 30 s back or forward. Presses in a row add up and the
  /// stream reopens once, a moment after the last one.
  void _seekBy(int seconds) {
    if (_catchUp && _replaying != null) {
      // Le replay du fournisseur se rouvre à la minute voulue.
      final back = seekBase(_delay, _pausedAt, DateTime.now()) - Duration(seconds: seconds);
      if (back <= catchUpLiveAt) {
        _goLive();
      } else {
        _openCatchUpReplay(DateTime.now().subtract(back));
      }
      return;
    }
    if (_replaying != null) {
      final start = _replayStart;
      final from = _replayFrom;
      if (_replayDone && start != null) {
        // Fini, moteur au repos : reculer le rouvre ; plus loin, il n'y a rien.
        final to = _replayAt.add(Duration(seconds: seconds));
        if (seconds < 0) _openReplayAt(to.isBefore(start) ? start : to);
        return;
      }
      if (_engineStopped && start != null) {
        // Le moteur est arrêté : on déplace l'endroit où « Lecture » rouvrira.
        final to = _replayAt.add(Duration(seconds: seconds));
        _replayFrom = to.isBefore(start) ? start : to;
        _replayPos = Duration.zero;
        if (_pausedAt == null) _reopenHere();
        setState(() => _status = seconds < 0 ? '−30 s' : '+30 s');
        _showBanner(time: const Duration(seconds: 2));
        return;
      }
      final pos = _engine.position + Duration(seconds: seconds);
      _trouble.seeked();
      if (pos < Duration.zero && start != null && from != null && from.isAfter(start)) {
        // Rouvert en cours de route : ce qui précède se redemande.
        final to = from.add(pos);
        _openReplayAt(to.isBefore(start) ? start : to);
      } else {
        final to = pos < Duration.zero ? Duration.zero : pos;
        if (_picture && (_replayWait?.isActive ?? false)) {
          // Un recul n'est pas une image qui s'arrête : on recompte une fois
          // l'image posée au nouvel endroit.
          final seq = _tuneSeq;
          _replayWait?.cancel();
          _replayWait = Timer(const Duration(seconds: 3), () {
            if (mounted && seq == _tuneSeq) _watchReserve(_engine.position);
          });
        }
        unawaited(_engine.seek(to));
      }
      setState(() => _status = seconds < 0 ? '−30 s' : '+30 s');
      _showBanner(time: const Duration(seconds: 2));
      return;
    }
    // En pause, le direct s'éloigne : le temps passé en pause compte.
    final base = _seekPending ? _pendingDelay : seekBase(_delay, _pausedAt, DateTime.now());
    final next = base - Duration(seconds: seconds);
    _pendingDelay = next < Duration.zero ? Duration.zero : next;
    _seekPending = true;
    setState(() => _status = _pendingDelay == Duration.zero ? _t('Direct', 'Live', 'Эфир', '直播') : '${_t('Différé', 'Delayed', 'Задержка', '延时')} ${fmtDelay(_pendingDelay)}');
    _showBanner();
    _seekTimer?.cancel();
    _seekTimer = Timer(const Duration(milliseconds: 600), () {
      _seekPending = false;
      unawaited(_applyDelay(_pendingDelay, resume: _pausedAt != null));
    });
  }

  /// Plays the channel [wanted] behind live, out of the seedbox's buffer
  /// (no further back than it goes). Zero goes back to live.
  Future<void> _applyDelay(Duration wanted, {bool resume = false}) async {
    final ch = _channel;
    if (wanted <= Duration.zero) {
      if (_delay > Duration.zero || resume) _goLive();
      return;
    }
    final mine = ++_intent;
    final info = await _client.shiftInfo(ch);
    if (!mounted || mine != _intent) return;
    if (info == null || !info.available) {
      setState(() => _status = _t('Retour en arrière indisponible', 'Rewind unavailable', 'Перемотка назад недоступна', '无法回退'));
      _showBanner();
      if (resume) _resumeHere();
      return;
    }
    final now = DateTime.now();
    final delay = info.clamp(wanted, now);
    if (delay <= Duration.zero) {
      setState(() => _status = _t('Pas encore assez d’images gardées pour reculer', 'Not enough kept yet to go back', 'Пока недостаточно записи для перемотки', '尚未缓存足够内容以回退'));
      _showBanner();
      if (resume) _resumeHere();
      return;
    }
    // Reculer plus loin que le tampon n'est pas une perte.
    final lost = resume && seekBase(_delay, _pausedAt, now) - delay > const Duration(minutes: 1);
    setState(() {
      _delay = delay;
      _pausedAt = null;
      final label = '${_t('Différé', 'Delayed', 'Задержка', '延时')} ${fmtDelay(delay)}';
      _status = lost
          ? '${_t('Une partie n’a pas été gardée', 'Part of it was not kept', 'Часть не сохранилась', '部分内容未保留')} · $label'
          : label;
    });
    _showBanner(time: const Duration(seconds: 4));
    unawaited(_open(ch, _client.shiftUri(ch, now.subtract(delay))));
  }

  /// Sans tampon : l'image reprend dans la réserve du lecteur, ou au direct
  /// s'il a été arrêté ou coupé.
  void _resumeHere() {
    if (_engineStopped || !_picture) {
      _goLive();
      return;
    }
    _pausedAt = null;
    _tellPlaying();
    unawaited(_engine.play());
  }

  void _goLive() {
    _tune(immediate: true);
    setState(() => _status = _t('Retour au direct', 'Back to live', 'Возврат в эфир', '回到直播'));
  }

  /// Touches « Lecture » et « Pause » séparées, écouteurs débranchés.
  void _setPlaying(bool on) {
    if (on == (_pausedAt != null)) _playPause();
  }

  /// PLAY/PAUSE: the picture stops; it starts again where it stopped, out of
  /// the buffer, so nothing is missed.
  void _playPause() {
    if (_inMultiview) {
      MaTvMultiviewScreen.comeBack();
      return;
    }
    if (_away.isAway) {
      // Depuis la notification, écran éteint. Sans le droit au son, la lecture
      // reprendra au retour ; des écouteurs branchés depuis le donnent.
      final paused = _pausedAt != null;
      if (!_away.comeBack() || (!paused && !_replayDone)) return;
    }
    if (_failed && _pausedAt == null) {
      // Rien ne joue : « Lecture » fait ce que dit le message.
      _tryNextSource();
      return;
    }
    if (_replaying != null) {
      if (_catchUp) {
        final at = _pausedAt;
        // La pause se rattrape aussi.
        if (at != null) _delay += DateTime.now().difference(at);
        _pausedAt = at == null ? DateTime.now() : null;
      } else {
        _pausedAt = _pausedAt == null ? DateTime.now() : null;
      }
      setState(() {});
      _tellPlaying();
      if (_pausedAt == null && _engineStopped) {
        // Arrêté pendant la pause (veille, coupure, réglage).
        _reopenHere();
        return;
      }
      if (_pausedAt != null && _picture) _replayPos = _engine.position;
      unawaited(_pausedAt == null ? _engine.play() : _engine.pause());
      return;
    }
    final paused = _pausedAt;
    if (paused == null) {
      _pausedAt = DateTime.now();
      _holdShift();
      _tellPlaying();
      _trouble.pause();
      unawaited(_engine.pause());
      _bannerTimer?.cancel();
      setState(() {
        _banner = true;
        _status = _t('Pause · ▶ pour reprendre', 'Paused · ▶ to resume', 'Пауза · ▶ чтобы продолжить', '已暂停 · 按 ▶ 继续');
      });
      return;
    }
    _pausedAt = null;
    final shownAt = paused.subtract(_delay);
    unawaited(_applyDelay(DateTime.now().difference(shownAt), resume: true));
  }

  /// La notification montre « Lecture » ou « Pause ». Pendant une pause du
  /// direct, le téléphone reste éveillé : il demande à Ma TV de garder la suite.
  void _tellPlaying() => unawaited(VjodBackgroundPlayback.update(
        this,
        playing: _pausedAt == null && !_engineStopped && !_replayDone && !_away.isAway,
        awake: _holdTimer?.isActive ?? false,
      ));

  MaTvChannel? _heldCh;

  void _releaseHold() {
    _holdTimer?.cancel();
    final ch = _heldCh;
    _heldCh = null;
    if (ch != null) unawaited(_client.releaseShift(ch));
  }

  void _holdShift() {
    _holdTimer?.cancel();
    _heldCh = _channel;
    final ch = _channel;
    unawaited(_client.holdShift(ch, start: true));
    final since = _pausedAt;
    _holdTimer = Timer.periodic(_holdEvery, (t) {
      if (!mounted || _pausedAt == null || _pausedAt != since || _channel.id != ch.id ||
          DateTime.now().difference(since!) > const Duration(minutes: 90)) {
        t.cancel();
        if (mounted) _tellPlaying();
        return;
      }
      unawaited(_client.holdShift(ch));
    });
  }

  // ---------------------------------------------------------------- reprendre un replay
  Duration _replayPos = Duration.zero;

  /// L'heure à laquelle le replay a commencé, au plus tôt.
  DateTime? get _replayStart => _replaying?.start.subtract(const Duration(minutes: 2));

  /// L'heure à l'image.
  DateTime get _replayAt => (_replayFrom ?? _replayStart ?? DateTime.now()).add(_replayPos);

  /// Ouvre le replay en cours à partir de [at].
  void _openReplayAt(DateTime at) {
    final p = _replaying;
    if (p == null) return;
    ++_intent;
    final now = DateTime.now();
    _replayFrom = at;
    _replayPos = Duration.zero;
    _pausedAt = null;
    _failed = false;
    setState(() => _status = _t('Ouverture du replay…', 'Opening the replay…', 'Открытие повтора…', '正在打开回放…'));
    // [MaTvClient.replayUri] part deux minutes plus tôt.
    final asked = MaTvProgram(
      title: p.title,
      start: at.add(const Duration(minutes: 2)),
      end: p.end.isAfter(at.add(const Duration(minutes: 5))) ? p.end : now.add(const Duration(minutes: 5)),
    );
    _watchReplay();
    unawaited(_open(_channel, _client.replayUri(_channel, asked)));
  }

  /// Note où en est le replay : après une coupure, le moteur ne le sait plus.
  void _watchReplay() {
    _replayTimer?.cancel();
    _replayTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (_picture && _engine.position > Duration.zero) _replayPos = _engine.position;
    });
  }

  /// Le replay s'est coupé : rouvert au même endroit, trois fois en dix
  /// minutes, puis le dire.
  void _replayCut(Duration position) {
    if (_catchUp && _replaying != null) {
      _delay = seekBase(_delay, _pausedAt, DateTime.now());
    } else if (position > Duration.zero) {
      _replayPos = position;
    }
    final now = DateTime.now();
    _replayCuts
      ..removeWhere((t) => now.difference(t) > IptvExoPolicy.cutsWithin)
      ..add(now);
    if (_replayCuts.length > IptvExoPolicy.maxCuts) {
      _watchdog?.cancel();
      setState(() {
        _status = _t('Pas d’image pour cette lecture · Retour pour revenir au direct', 'No picture for this playback · Back to return to live', 'Нет картинки · Назад — вернуться в эфир', '此次播放无画面 · 按返回回到直播');
        _failed = true;
      });
      _reportFailure();
      _showBanner(time: const Duration(seconds: 12));
      return;
    }
    final mine = _intent;
    _replayWait?.cancel();
    _replayWait = Timer(const Duration(milliseconds: 1200), () {
      if (!mounted || mine != _intent || _picture || _replaying == null || _away.isAway) return;
      if (_engine.position > position + const Duration(milliseconds: 300)) {
        // mpv annonce aussi des erreurs sans suite : l'image avance toujours.
        _picture = true;
        _replayCuts.remove(now);
        setState(() => _status = null);
        // Ou bien elle finit sa réserve : si elle s'arrête, c'était une coupure.
        _watchReserve(_engine.position);
        return;
      }
      _reopenHere();
    });
  }

  /// L'image doit dépasser [seen] dans les huit secondes.
  void _watchReserve(Duration seen) {
    _replayWait?.cancel();
    final seq = _tuneSeq;
    _replayWait = Timer(const Duration(seconds: 8), () {
      if (!mounted || seq != _tuneSeq || !_picture || _pausedAt != null || _engine.position > seen) return;
      _picture = false;
      _replayCut(seen);
    });
  }

  /// Le replay est arrivé au bout : l'émission est encore à l'antenne (ou à
  /// peine finie), il y a une suite ; sinon, c'est la fin.
  void _replayEnded(Duration position) {
    final p = _replaying;
    if (p == null) return;
    if (position > Duration.zero) _replayPos = position;
    final now = DateTime.now();
    final at = _replayAt;
    final last = _replayEndedAt;
    final more = p.end.isAfter(now.subtract(const Duration(minutes: 5))) && at.isBefore(p.end);
    _picture = false;
    if (more && (last == null || now.difference(last) > const Duration(minutes: 1))) {
      _replayEndedAt = now;
      _openReplayAt(at);
      return;
    }
    if (p.end.isAfter(now)) {
      // Plus rien de neuf chez le fournisseur : le direct est là.
      _goLive();
      return;
    }
    // Arrêté bien avant la fin annoncée : une coupure, sauf si le replay
    // rouvert s'arrête encore au même endroit.
    final before = _replayStoppedAt;
    _replayStoppedAt = at;
    if (at.isBefore(p.end.subtract(const Duration(minutes: 2))) &&
        (before == null || at.difference(before).abs() > const Duration(minutes: 1))) {
      _trouble.interrupted();
      _replayCut(_replayPos);
      return;
    }
    _replayTimer?.cancel();
    _watchdog?.cancel();
    setState(() {
      _status = _t('Replay terminé · OK pour revenir au direct', 'Replay finished · OK to go back to live', 'Повтор окончен · OK — в эфир', '回放结束 · 按 OK 回到直播');
      _failed = true;
    });
    _replayDone = true;
    _tellPlaying();
    _showBanner(time: const Duration(minutes: 5));
    _screensaver(false);
  }

  // ---------------------------------------------------------------- rattraper un match
  // VJOD 5.78 : [_delay] fond pendant la lecture accélérée ; à zéro, c'est le
  // direct. L'image vient du tampon de la seedbox, sinon du replay du
  // fournisseur ([_replaying]).
  bool _catchUp = false;
  double _catchRate = catchUpRates.first;
  Timer? _catchTimer;
  DateTime? _catchAt;
  Duration? _catchPos;
  DateTime? _catchReopenedAt;
  String _catchShown = '';
  final Set<DateTime> _catchSkipped = {};

  /// Le match en cours sur la chaîne, et celui qu'on rattrape.
  SportEvent? _match;
  SportEvent? _catchMatch;

  Future<void> _startCatchUp(SportEvent match) async {
    final ch = _channel;
    final now = DateTime.now();
    final wasBehind = _pausedAt != null || _delay > Duration.zero;
    // Déjà en différé ou en pause : on repart de là, sinon du coup d'envoi.
    final from = wasBehind ? (_pausedAt ?? now).subtract(_delay) : match.start;
    final mine = ++_intent;
    final info = await _client.shiftInfo(ch);
    if (!mounted || mine != _intent) return;
    final kept = info != null && info.available ? info.from : null;
    _catchMatch = match;
    _catchReopenedAt = null;
    if (kept != null && !from.isBefore(kept)) {
      _beginCatchUp();
      await _catchFromBuffer(DateTime.now().difference(from));
    } else if (ch.replayDays > 0) {
      _beginCatchUp();
      _openCatchUpReplay(from);
    } else if (kept != null && now.difference(kept) > const Duration(minutes: 2)) {
      // Le début n'est plus là : du plus loin qu'on a gardé.
      _beginCatchUp();
      await _catchFromBuffer(DateTime.now().difference(kept));
    } else {
      _catchMatch = null;
      final msg = _t('Rien de gardé pour ce match : enregistre-le la prochaine fois pour pouvoir le rattraper',
          'Nothing kept for this match: record it next time to catch up', 'Этот матч не сохранён: в следующий раз запиши его', '此比赛没有缓存：下次请录制以便追看');
      if (_openedCh == null) _tune(immediate: true);
      setState(() => _status = msg);
      _showBanner(time: const Duration(seconds: 8));
    }
  }

  void _beginCatchUp() {
    _catchUp = true;
    _catchSkipped.clear();
    _catchAt = DateTime.now();
    _catchPos = null;
    _catchTimer?.cancel();
    _catchTimer = Timer.periodic(const Duration(seconds: 1), (_) => _catchTick());
  }

  /// Ouvre le tampon [delay] derrière le direct. D'ici là, [_picture] est
  /// faux : l'horloge du rattrapage attend la nouvelle image.
  Future<void> _catchFromBuffer(Duration delay) async {
    final opened = _openedAt, before = _delay, picture = _picture;
    _delay = delay;
    _picture = false;
    final mine = _intent + 1;
    await _applyDelay(delay);
    if (!mounted || !identical(_openedAt, opened) || mine != _intent) return;
    // Le tampon n'a pas répondu : l'image d'avant continue.
    _picture = picture;
    if (before > Duration.zero) {
      _delay = before;
      return;
    }
    _delay = Duration.zero;
    setState(_stopCatchUp);
    if (_openedCh == null) _tune(immediate: true);
  }

  void _openCatchUpReplay(DateTime at) {
    final now = DateTime.now();
    final match = _catchMatch;
    final title = match == null ? _channel.name : '${match.home} \u2013 ${match.away}';
    _seekTimer?.cancel();
    _seekPending = false;
    ++_intent;
    _pausedAt = null;
    setState(() {
      _overlay = _Overlay.none;
      _delay = now.difference(at);
      _replaying = MaTvProgram(title: title, start: at, end: now);
      _status = _t('Ouverture du replay…', 'Opening the replay…', 'Открытие повтора…', '正在打开回放…');
      _sourceLine = null;
    });
    _showBanner(time: const Duration(seconds: 6));
    // [MaTvClient.replayUri] part deux minutes plus tôt, pour les guides peu
    // précis : ici l'heure est la bonne.
    final asked = MaTvProgram(title: title, start: at.add(const Duration(minutes: 2)), end: now.add(const Duration(minutes: 5)));
    unawaited(_open(_channel, _client.replayUri(_channel, asked)));
  }

  /// Le replay s'arrête à ce que le fournisseur avait quand on l'a ouvert : on
  /// le rouvre où on en est ; s'il n'a rien de plus, c'est le direct.
  void _catchReplayEnded() {
    final now = DateTime.now();
    final last = _catchReopenedAt;
    if (_delay <= catchUpLiveAt || (last != null && now.difference(last) < const Duration(minutes: 1))) {
      _goLive();
      return;
    }
    _catchReopenedAt = now;
    _openCatchUpReplay(now.subtract(_delay));
  }

  void _catchTick() {
    if (!mounted || !_catchUp) return;
    final now = DateTime.now();
    final elapsed = now.difference(_catchAt ?? now);
    _catchAt = now;
    if (_pausedAt != null || _away.isAway) {
      _catchPos = null;
      return;
    }
    if (!_picture) {
      // Pas encore d'image : on attend au même instant du match.
      _catchPos = null;
      _delay += elapsed;
      return;
    }
    final pos = _engine.position;
    final before = _catchPos;
    _catchPos = pos;
    if (before == null) {
      // Chaque ouverture repart à la vitesse normale.
      unawaited(_engine.setSpeed(_catchRate).catchError((_) {}));
    } else {
      _delay = catchUpDelay(_delay, elapsed: elapsed, played: pos - before);
    }
    if (_seekPending) return;
    if (_delay <= catchUpLiveAt) {
      _goLive();
      setState(() => _status = _t('Tu as rattrapé le direct', 'You’re back to live', 'Ты догнал эфир', '已追上直播'));
      return;
    }
    final breaks = [
      for (final b in _catchMatch?.breaks ?? const <MatchBreak>[]) if (!_catchSkipped.contains(b.start)) b,
    ];
    final to = catchUpJump(now.subtract(_delay), breaks, exact: _replaying == null);
    if (to != null) {
      // Une seule fois : un retour en arrière la laisse passer.
      _catchSkipped.addAll([for (final b in breaks) if (b.start.isBefore(to)) b.start]);
      final left = now.difference(to);
      if (left <= catchUpLiveAt) {
        _goLive();
      } else if (_replaying != null) {
        _openCatchUpReplay(to);
      } else {
        unawaited(_catchFromBuffer(left));
      }
      _sayFlash(_t('Mi-temps sautée', 'Half-time skipped', 'Перерыв пропущен', '已跳过中场休息'));
      return;
    }
    final label = catchUpBehind(_delay);
    if (label != _catchShown) setState(() => _catchShown = label);
  }

  /// ×1,5, puis ×2, puis vitesse normale (en différé).
  void _nextCatchUpRate() {
    final i = catchUpRates.indexOf(_catchRate);
    if (i + 1 < catchUpRates.length) {
      setState(() => _catchRate = catchUpRates[i + 1]);
      unawaited(_engine.setSpeed(_catchRate).catchError((_) {}));
    } else {
      setState(_stopCatchUp);
    }
    _showBanner(time: const Duration(seconds: 6));
  }

  void _stopCatchUp() {
    _catchTimer?.cancel();
    _catchTimer = null;
    if (!_catchUp) return;
    _catchUp = false;
    _catchMatch = null;
    _catchRate = catchUpRates.first;
    unawaited(_engine.setSpeed(1).catchError((_) {}));
  }

  String get _delayLabel => _catchUp
      ? '${_t('Rattrapage', 'Catching up', 'Догоняем', '追看')} ${catchUpRateLabel(_catchRate)} · ${catchUpBehind(_delay)}'
      : '${_t('Différé', 'Delayed', 'Задержка', '延时')} ${fmtDelay(_delay)}';

  /// "Watch from the start": out of the buffer when it goes back that far,
  /// else from the provider's replay.
  Future<void> _fromStart(MaTvProgram cur) async {
    final mine = ++_intent;
    final info = await _client.shiftInfo(_channel);
    if (!mounted || mine != _intent) return;
    if (info != null && info.available && info.holds(cur.start)) {
      _close();
      await _applyDelay(DateTime.now().difference(cur.start));
      return;
    }
    if (_channel.replayDays > 0) {
      _playReplay(cur);
      return;
    }
    setState(() => _status = _t('Le début n’est plus gardé', 'The start is no longer kept', 'Начало больше не хранится', '开头已不再保留'));
    _close();
  }

  // ---------------------------------------------------------------- overlays
  void _close() {
    final sources = _overlay == _Overlay.sources;
    setState(() => _overlay = _Overlay.none);
    _showBanner(time: const Duration(seconds: 2));
    _focus.requestFocus();
    // Le flux avait lâché derrière le panneau : personne ne l'a rouvert.
    if (sources && _reconnectMissed && !_picture) _reopenHere();
  }

  String _t(String fr, String en, String ru, String zh) =>
      vjodText(context, fr: fr, en: en, ru: ru, zh: zh);

  void _doGuide(_GuideAction a) {
    final i = _guideActions.indexWhere((x) => x.action == a);
    if (i >= 0) unawaited(_guideDo(i));
  }

  /// VJOD 5.44 : les boutons du bandeau, dans l'ordre de la maquette.
  List<VjodPlayerAction> get _bandActions {
    final ch = _channel;
    final cur = ch.programAt(_now);
    final fav = _favorites.contains(ch.id);
    final recorded = !widget.kids && cur != null && MaTvRecorder.last?.of(ch.id, cur.start) != null;
    final away = _replaying != null || _delay > Duration.zero || _pausedAt != null;
    return [
      if (away) VjodPlayerAction(Icons.live_tv_rounded, _t('Revenir au direct', 'Back to live', 'Вернуться в эфир', '回到直播'), _goLive, accent: true, id: 'live'),
      VjodPlayerAction(Icons.list_rounded, _t('Chaînes', 'Channels', 'Каналы', '频道'), _openList, id: 'list'),
      VjodPlayerAction(Icons.grid_view_rounded, _t('Guide', 'Guide', 'Гид', '指南'), () => unawaited(_openGrid()), id: 'grid'),
      if (_catchUp)
        VjodPlayerAction(Icons.speed_rounded, '${_t('Vitesse', 'Speed', 'Скорость', '速度')} ${catchUpRateLabel(_catchRate)}', _nextCatchUpRate, id: 'match')
      else if (_match case final m?
          when !WebTvEngine.wanted && _replaying == null && canCatchUp(live: m.live, start: m.start, now: _now))
        VjodPlayerAction(Icons.fast_forward_rounded, _t('Rattraper le match', 'Catch up on the match', 'Догнать матч', '追看比赛'),
            () => unawaited(_startCatchUp(m)), id: 'match'),
      if (cur != null && _replaying == null)
        VjodPlayerAction(Icons.restart_alt_rounded, _t('Depuis le début', 'From the start', 'С начала', '从头'), () => _doGuide(_GuideAction.fromStart), id: 'start'),
      VjodPlayerAction(Icons.replay_30_rounded, '−30 s', () {
        _seekBy(-30);
        _showBanner();
      }, id: 'back'),
      VjodPlayerAction(Icons.forward_30_rounded, '+30 s', () {
        _seekBy(30);
        _showBanner();
      }, id: 'forward'),
      if (!widget.kids && cur != null)
        VjodPlayerAction(
          recorded ? Icons.stop_circle_outlined : Icons.fiber_manual_record_rounded,
          recorded ? _t('Enregistrement prévu', 'Recording planned', 'Запись запланирована', '已安排录制') : _t('Enregistrer', 'Record', 'Записать', '录制'),
          () => _doGuide(_GuideAction.record),
          accent: !recorded,
          id: 'record',
        ),
      VjodPlayerAction(
        fav ? Icons.star_rounded : Icons.star_border_rounded,
        fav ? _t('Favori', 'Favourite', 'Избранное', '已收藏') : _t('Ajouter aux favoris', 'Add to favourites', 'В избранное', '加入收藏'),
        () => _doGuide(_GuideAction.favorite),
        id: 'favorite',
      ),
      VjodPlayerAction(Icons.more_horiz_rounded, _t('Plus', 'More', 'Ещё', '更多'), () => unawaited(_openGuide()), id: 'more'),
    ];
  }

  void _bandMove(int delta) {
    final acts = _bandActions;
    if (acts.isEmpty) return;
    final to = (vjodBandIndex(acts, _bandFocus) + delta).clamp(0, acts.length - 1);
    setState(() => _bandFocus = acts[to].id);
    _showBanner(time: const Duration(seconds: 8));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = to < _bandKeys.length ? _bandKeys[to].currentContext : null;
      if (c != null) Scrollable.ensureVisible(c, alignment: 0.5, duration: const Duration(milliseconds: 150));
    });
  }

  List<GlobalKey> _bandKeysFor(int n) {
    while (_bandKeys.length < n) {
      _bandKeys.add(GlobalKey());
    }
    return _bandKeys;
  }

  /// Retour : la chaîne d'avant, une seule fois (le Retour suivant quitte).
  bool _backToPrevious() {
    final p = _prev;
    if (p == null || p.list.isEmpty) return false;
    setState(() {
      _list = p.list;
      _index = p.index.clamp(0, p.list.length - 1);
      _catId = p.catId;
      _catLabel = p.catLabel;
    });
    _goingBack = true;
    _prev = null;
    _tune(immediate: true);
    _showBanner();
    return true;
  }

  // What each entry does is its [_GuideAction]; its words are only shown,
  // so they can be translated without touching what the entry does.
  List<({IconData icon, String label, _GuideAction action})> get _guideActions {
    final ch = _channel;
    final fav = _favorites.contains(ch.id);
    final recorded = !widget.kids &&
        ch.programAt(_now) != null &&
        MaTvRecorder.last?.of(ch.id, ch.programAt(_now)!.start) != null;
    return [
      if (_replaying != null || _delay > Duration.zero)
        (icon: Icons.live_tv_rounded, label: _t('Revenir au direct', 'Back to live', 'Вернуться в эфир', '回到直播'), action: _GuideAction.live),
      if (ch.programAt(_now) != null && _replaying == null)
        (icon: Icons.restart_alt_rounded, label: _t('Revoir depuis le début', 'Watch from the start', 'Смотреть с начала', '从头观看'), action: _GuideAction.fromStart),
      if (!widget.kids && ch.programAt(_now) != null)
        (
          icon: recorded ? Icons.stop_circle_outlined : Icons.fiber_manual_record_rounded,
          label: recorded
              ? _t('Enregistrement prévu', 'Recording planned', 'Запись запланирована', '已安排录制')
              : _t('Enregistrer', 'Record', 'Записать', '录制'),
          action: _GuideAction.record,
        ),
      if (ch.replayDays > 0)
        (icon: Icons.history_rounded, label: _t('Replay de la chaîne', 'Channel replay', 'Повтор канала', '频道回放'), action: _GuideAction.replay),
      (
        icon: fav ? Icons.star_rounded : Icons.star_border_rounded,
        label: fav
            ? _t('Retirer des favoris', 'Remove from favourites', 'Убрать из избранного', '取消收藏')
            : _t('Ajouter aux favoris', 'Add to favourites', 'В избранное', '加入收藏'),
        action: _GuideAction.favorite,
      ),
      (icon: Icons.grid_view_rounded, label: _t('Grille des programmes', 'TV guide', 'Телепрограмма', '节目表'), action: _GuideAction.grid),
      // Only on devices strong enough (never Fire TV, light mode, Mac or iPad).
      if (!widget.kids && MaTvMultiview.tiles > 0 && _replaying == null)
        (icon: Icons.splitscreen_rounded, label: _t('Multiview (plusieurs chaînes)', 'Multiview (several channels)', 'Мультиэкран', '多画面'), action: _GuideAction.multiview),
      (
        icon: Icons.high_quality_rounded,
        label: '${_t('Qualité', 'Quality', 'Качество', '画质')} : ${MaTvDevice.qualityLabel}',
        action: _GuideAction.quality,
      ),
      if (TvEngineChoice.exoAvailable)
        (
          icon: Icons.play_circle_outline_rounded,
          label: '${_t('Lecteur', 'Player', 'Плеер', '播放器')} : ${TvEngineChoice.label}',
          action: _GuideAction.engine,
        ),
      if (!widget.kids) (icon: Icons.tune_rounded, label: _t('Sources', 'Sources', 'Источники', '片源'), action: _GuideAction.sources),
      (icon: Icons.list_rounded, label: _t('Liste des chaînes', 'Channel list', 'Список каналов', '频道列表'), action: _GuideAction.list),
      (icon: Icons.bedtime_rounded, label: sleepLabel(_sleepAt, _now), action: _GuideAction.sleep),
      if (SecondScreen.offered)
        (icon: Icons.phonelink_rounded, label: _t('Téléphone en 2e écran', 'Phone as second screen', 'Телефон как второй экран', '手机作第二屏幕'), action: _GuideAction.secondScreen),
      // To the admin by WhatsApp, with the channel and what went wrong.
      if (!widget.kids && vjodSupportNumber.value != null)
        (icon: Icons.chat_rounded, label: _t('Signaler un problème', 'Report a problem', 'Сообщить о проблеме', '报告问题'), action: _GuideAction.report),
    ];
  }

  /// VJOD 5.55 : l'heure d'ouverture du menu Plus. Les touches qui arrivent
  /// juste après (fin d'appui, télécommande qui répète OK ou Retour) ne
  /// referment plus le menu aussitôt ouvert.
  DateTime? _guideOpenedAt;

  Future<void> _openGuide() async {
    _guideOpenedAt = DateTime.now();
    setState(() {
      _overlay = _Overlay.guide;
      _guideAction = 0;
      _guidePrograms = const [];
    });
    final ch = _channel;
    _guideChannel = ch.id;
    final now = DateTime.now();
    final progs = await _client.programs([ch.id], now.subtract(const Duration(hours: 1)), now.add(const Duration(hours: 10)));
    if (!mounted || _channel.id != ch.id) return;
    setState(() => _guidePrograms = progs?[ch.id] ?? const []);
  }

  /// Le programme en cours sur la chaîne à l'écran (les programmes lus pour le
  /// menu peuvent être ceux d'une autre chaîne).
  MaTvProgram? get _onNow {
    final now = DateTime.now();
    final read = _guideChannel == _channel.id ? _guidePrograms.where((p) => p.isOnAt(now)).firstOrNull : null;
    return read ?? _channel.programAt(now);
  }

  Future<void> _guideDo(int i) async {
    final actions = _guideActions;
    if (i < 0 || i >= actions.length) return;
    switch (actions[i].action) {
      case _GuideAction.live:
        _close();
        _tune(immediate: true);
      case _GuideAction.fromStart:
        final cur = _onNow;
        if (cur != null) await _fromStart(cur);
      case _GuideAction.replay:
        await _openReplay();
      case _GuideAction.record:
        final cur = _onNow;
        if (cur == null) return;
        final ch = _channel;
        setState(() => _overlay = _Overlay.none);
        final msg = await maTvRecordProgram(context, ch, cur);
        if (!mounted) return;
        if (msg != null) setState(() => _status = msg);
        _close();
      case _GuideAction.sources:
        setState(() => _overlay = _Overlay.sources);
      case _GuideAction.list:
        _openList();
      case _GuideAction.report:
        final ch = _channel;
        unawaited(openReportProblem(context, what: '${_t('Chaîne', 'Channel', 'Канал', '频道')} ${ch.number} ${ch.name}${_failed && _status != null ? ' · ${_status!}' : ''}'));
      case _GuideAction.grid:
        await _openGrid();
      case _GuideAction.multiview:
        await _openMultiview();
      case _GuideAction.engine:
        {
          await TvEngineChoice.next();
          _mpvChannels.clear();
          if (!mounted) return;
          setState(() {});
          _zapTimer?.cancel();
          _zapTimer = Timer(const Duration(milliseconds: 1500), () {
            if (mounted) _reopenSame();
          });
        }
      case _GuideAction.quality:
        {
          await MaTvDevice.nextQuality();
          if (!mounted) return;
          setState(() {});
          // Reopen with the new ceiling: the relay picks the source again.
          _zapTimer?.cancel();
          _zapTimer = Timer(const Duration(milliseconds: 1500), () {
            if (mounted) _reopenSame();
          });
        }
      case _GuideAction.favorite:
        await _toggleFavorite();
        if (mounted) setState(() {});
      case _GuideAction.secondScreen:
        _close();
        await showSecondScreenDialog(context);
        if (mounted) _focus.requestFocus();
      case _GuideAction.sleep:
        _sleepStep = nextSleepStep(_sleepStep);
        _sleepTimer?.cancel();
        _sleepAt = _sleepStep == 0 ? null : DateTime.now().add(Duration(minutes: _sleepStep));
        if (_sleepAt != null) {
          _sleepTimer = Timer(Duration(minutes: _sleepStep), () {
            if (!mounted) return;
            // L'heure est passée : on coupe et on referme le lecteur.
            _leave();
          });
        }
        if (mounted) setState(() {});
    }
  }

  /// Un réglage change (qualité, lecteur) : rouvrir au même endroit.
  void _reopenSame() {
    if (_replayDone) return;
    if (_replaying != null && _picture) _replayPos = _engine.position;
    _reopenHere();
  }

  bool _inMultiview = false;

  /// Multiview: this player lets go of its picture (one decoder less), the
  /// tiles start with this channel; « Plein écran » on a tile comes back here
  /// on that channel.
  Future<void> _openMultiview() async {
    setState(() => _overlay = _Overlay.none);
    final here = _channel;
    _watchdog?.cancel();
    _zapTimer?.cancel();
    _releaseHold();
    _trouble.close();
    ++_intent;
    ++_tuneSeq;
    _picture = false;
    _inMultiview = true;
    await _engine.stop().catchError((_) {});
    if (!mounted || _leaving) return;
    final pick = await Navigator.of(context).push<MaTvChannel>(
      maTvRoute((_) => MaTvMultiviewScreen(channels: _list, first: here, tiles: MaTvMultiview.tiles)),
    );
    _inMultiview = false;
    // La minuterie ou « Arrêter » ferme tout : ne pas rouvrir la chaîne.
    if (!mounted || _leaving) return;
    _focus.requestFocus();
    if (pick != null) {
      final i = _list.indexWhere((c) => c.id == pick.id);
      if (i >= 0) {
        setState(() => _index = i);
      } else {
        setState(() {
          _list = [pick, ..._list];
          _index = 0;
        });
      }
    }
    _tune(immediate: true);
  }

  Future<void> _openGrid() async {
    setState(() => _overlay = _Overlay.none);
    final pick = await Navigator.of(context).push<MaTvGuidePick>(
      maTvRoute((_) => MaTvGuideScreen(channels: _list, startIndex: _index, categoryLabel: _catLabel, overPicture: true), overPicture: true),
    );
    if (!mounted || _leaving) return;
    _focus.requestFocus();
    if (pick == null) return;
    setState(() => _index = pick.index.clamp(0, _list.length - 1));
    final replay = pick.replay;
    if (replay != null) {
      _playReplay(replay);
    } else {
      _tune(immediate: true);
    }
  }

  Future<void> _toggleFavorite() async {
    final ch = _channel;
    final on = await MaTvMemory.toggleFavorite(ch.id);
    if (!mounted) return;
    final favMsg = on
        ? _t('Ajoutée aux favoris', 'Added to favourites', 'Добавлено в избранное', '已加入收藏')
        : _t('Retirée des favoris', 'Removed from favourites', 'Убрано из избранного', '已取消收藏');
    setState(() {
      _favorites = MaTvMemory.favorites.toSet();
      _status = favMsg;
    });
    _showBanner(time: const Duration(seconds: 3));
    Timer(const Duration(seconds: 3), () {
      if (mounted && _status == favMsg) {
        setState(() => _status = null);
      }
    });
  }

  List<MaTvCategory> get _listCats {
    if (widget.kids) {
      return [MaTvCategory(id: _catId, label: _catLabel, kind: 'theme', count: _list.length)];
    }
    final fav = MaTvMemory.favorites;
    final server = widget.categories.where((c) => c.kind != 'fav' && c.kind != 'recent');
    return [
      if (fav.isNotEmpty) MaTvCategory(id: 'fav', label: _t('Favoris', 'Favourites', 'Избранное', '收藏'), kind: 'fav', count: fav.length),
      MaTvCategory(id: 'recent', label: _t('Récentes', 'Recent', 'Недавние', '最近'), kind: 'recent', count: MaTvMemory.recent.length),
      ...server,
    ];
  }

  void _openList() {
    final cats = _listCats;
    final at = cats.indexWhere((c) => c.id == _catId);
    setState(() {
      _overlay = _Overlay.list;
      _listColumn = 1;
      _listCat = at >= 0 ? at : 0;
      _listCatId = _catId;
      _listChans = _list;
      _listChan = _index;
    });
    _scrollIn(_listChanScroll, _listChan, MaTvChannelRow.compactHeight + 6);
    _scrollIn(_listCatScroll, _listCat, MaTvCategoryList.rowHeight);
  }

  Future<void> _listOpenCategory(int i) async {
    final cats = _listCats;
    if (i < 0 || i >= cats.length) return;
    final c = cats[i];
    setState(() => _listCat = i);
    List<MaTvChannel>? chans;
    if (c.kind == 'fav' || c.kind == 'recent') {
      chans = await _client.channelsByIds(c.kind == 'fav' ? MaTvMemory.favorites : MaTvMemory.recent);
    } else {
      chans = await _client.channels(c.id);
    }
    if (!mounted || _listCat != i) return;
    setState(() {
      _listCatId = c.id;
      _listChans = chans ?? const [];
      final here = _listChans.indexWhere((x) => x.id == _channel.id);
      _listChan = here >= 0 ? here : 0;
    });
    _scrollIn(_listChanScroll, _listChan, MaTvChannelRow.compactHeight + 6);
  }

  void _listPlay(int i) {
    if (i < 0 || i >= _listChans.length) return;
    final cats = _listCats;
    setState(() {
      _list = _listChans;
      _index = i;
      _catId = _listCatId;
      _catLabel = cats.isEmpty ? '' : cats[_listCat.clamp(0, cats.length - 1)].label;
      _overlay = _Overlay.none;
    });
    _tune(immediate: true);
  }

  Future<void> _openReplay() async {
    final ch = _channel;
    setState(() {
      _overlay = _Overlay.replay;
      _replayPrograms = const [];
      _replayIndex = 0;
    });
    final now = DateTime.now();
    final days = ch.replayDays.clamp(1, 7);
    final progs = await _client.programs([ch.id], now.subtract(Duration(days: days)), now);
    if (!mounted || _channel.id != ch.id) return;
    final past = (progs?[ch.id] ?? const <MaTvProgram>[]).where((p) => p.start.isBefore(now)).toList()
      ..sort((a, b) => b.start.compareTo(a.start));
    setState(() => _replayPrograms = past);
  }

  void _playReplay(MaTvProgram p) {
    final ch = _channel;
    final uri = _client.replayUri(ch, p);
    _stopCatchUp();
    ++_intent;
    _releaseHold();
    // Un replay n'est ni en pause ni en différé.
    _seekTimer?.cancel();
    _zapTimer?.cancel();
    _seekPending = false;
    _pausedAt = null;
    _delay = Duration.zero;
    _failed = false;
    _replayCuts.clear();
    _replayEndedAt = null;
    _replayStoppedAt = null;
    _replayPos = Duration.zero;
    _replayFrom = p.start.subtract(const Duration(minutes: 2));
    _watchReplay();
    setState(() {
      _overlay = _Overlay.none;
      _replaying = p;
      _status = _t('Ouverture du replay…', 'Opening the replay…', 'Открытие повтора…', '正在打开回放…');
      _sourceLine = null;
    });
    _showBanner(time: const Duration(seconds: 6));
    unawaited(_open(ch, uri));
  }

  void _scrollIn(ScrollController c, int index, double extent) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!c.hasClients) return;
      final view = c.position.viewportDimension;
      final top = index * extent;
      var target = c.offset;
      if (top < c.offset + extent) target = top - extent;
      if (top + extent > c.offset + view - extent) target = top + 2 * extent - view;
      c.jumpTo(target.clamp(0.0, c.position.maxScrollExtent));
    });
  }

  // ---------------------------------------------------------------- keys
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (_overlay == _Overlay.sources) return KeyEventResult.ignored; // the panel has the keys
    final key = event.logicalKey;
    // OK on the picture: a short press opens the list (or goes to the number
    // typed), a long one the options. Told apart when the key comes up.
    if (_overlay == _Overlay.none && key.isSelectKey) return _selectKey(event);
    if (!event.isActionable) return KeyEventResult.handled;
    final digit = _digitOf(key);
    if (digit != null && _overlay == _Overlay.none) {
      _digit(digit);
      return KeyEventResult.handled;
    }
    switch (_overlay) {
      case _Overlay.guide:
        return _guideKey(key, event);
      case _Overlay.list:
        return _listKey(key, event);
      case _Overlay.replay:
        return _replayKey(key, event);
      case _Overlay.sources:
      case _Overlay.none:
        break;
    }
    if (key.isBackKey) {
      if (_banner && !_touch) {
        _bannerTimer?.cancel();
        setState(() => _banner = false);
        return KeyEventResult.handled;
      }
      if (_replaying != null || _delay > Duration.zero || _pausedAt != null) {
        _goLive();
        return KeyEventResult.handled;
      }
      if (_backToPrevious()) return KeyEventResult.handled;
      Navigator.of(context).maybePop();
      return KeyEventResult.handled;
    }
    if (key.isDownKey || key == LogicalKeyboardKey.channelUp) {
      _zap(1);
      return KeyEventResult.handled;
    }
    if (key.isUpKey || key == LogicalKeyboardKey.channelDown) {
      _zap(-1);
      return KeyEventResult.handled;
    }
    // VJOD 5.44 : bandeau ouvert, ◀ ▶ promènent le cadre sur ses boutons.
    if (_banner && !_touch && (key.isLeftKey || key.isRightKey)) {
      _bandMove(key.isLeftKey ? -1 : 1);
      return KeyEventResult.handled;
    }
    if (key.isLeftKey || key == LogicalKeyboardKey.mediaRewind) {
      _seekBy(-30);
      return KeyEventResult.handled;
    }
    if (key.isRightKey || key == LogicalKeyboardKey.mediaFastForward) {
      _seekBy(30);
      return KeyEventResult.handled;
    }
    if (key.isContextMenuKey) {
      unawaited(_openGuide());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.info) {
      _showBanner();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaPlayPause || key == LogicalKeyboardKey.mediaPause || key == LogicalKeyboardKey.mediaPlay) {
      if (key == LogicalKeyboardKey.mediaPlayPause) {
        _playPause();
      } else {
        _setPlaying(key == LogicalKeyboardKey.mediaPlay);
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  static const _longPress = Duration(milliseconds: 550);

  KeyEventResult _selectKey(KeyEvent event) {
    if (event is KeyDownEvent) {
      _selectDownAt = DateTime.now();
      _selectLongFired = false;
      return KeyEventResult.handled;
    }
    final down = _selectDownAt;
    if (event is KeyRepeatEvent) {
      // Remotes repeat a held key: past the delay, it is a long press.
      if (!_selectLongFired && down != null && DateTime.now().difference(down) > _longPress) {
        _selectLongFired = true;
        unawaited(_openGuide());
      }
      return KeyEventResult.handled;
    }
    _selectDownAt = null;
    if (down == null || _selectLongFired) return KeyEventResult.handled;
    if (DateTime.now().difference(down) > _longPress) {
      // A remote that doesn't repeat: the length of the press tells.
      unawaited(_openGuide());
    } else if (_number.isNotEmpty) {
      _numberTimer?.cancel();
      unawaited(_goNumber());
    } else if (_failed) {
      _tryNextSource();
    } else if (_banner && !_touch) {
      // VJOD 5.44 : OK presse la pastille sous le cadre.
      final acts = _bandActions;
      if (acts.isNotEmpty) acts[vjodBandIndex(acts, _bandFocus)].onTap();
    } else {
      // Le bandeau s'ouvre sur « Chaînes » : OK puis OK ouvre la liste.
      setState(() => _bandFocus = 'list');
      _showBanner(time: const Duration(seconds: 8));
    }
    return KeyEventResult.handled;
  }

  String? _digitOf(LogicalKeyboardKey key) {
    const digits = [
      LogicalKeyboardKey.digit0, LogicalKeyboardKey.digit1, LogicalKeyboardKey.digit2, LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit4, LogicalKeyboardKey.digit5, LogicalKeyboardKey.digit6, LogicalKeyboardKey.digit7,
      LogicalKeyboardKey.digit8, LogicalKeyboardKey.digit9,
    ];
    const pad = [
      LogicalKeyboardKey.numpad0, LogicalKeyboardKey.numpad1, LogicalKeyboardKey.numpad2, LogicalKeyboardKey.numpad3,
      LogicalKeyboardKey.numpad4, LogicalKeyboardKey.numpad5, LogicalKeyboardKey.numpad6, LogicalKeyboardKey.numpad7,
      LogicalKeyboardKey.numpad8, LogicalKeyboardKey.numpad9,
    ];
    final i = digits.indexOf(key);
    if (i >= 0) return '$i';
    final j = pad.indexOf(key);
    return j >= 0 ? '$j' : null;
  }

  final List<GlobalKey> _guideKeys = [];

  List<GlobalKey> _guideKeysFor(int n) {
    while (_guideKeys.length < n) {
      _guideKeys.add(GlobalKey());
    }
    return _guideKeys;
  }

  /// The button on the row below ([down]) or above the selected one, the
  /// closest across; null on the last (or first) row.
  int? _guideRowStep(bool down) {
    Rect? rectOf(int i) {
      final box = i < _guideKeys.length ? _guideKeys[i].currentContext?.findRenderObject() : null;
      if (box is! RenderBox || !box.hasSize) return null;
      return box.localToGlobal(Offset.zero) & box.size;
    }

    final from = rectOf(_guideAction);
    if (from == null) return null;
    int? best;
    double bestDy = double.infinity, bestDx = double.infinity;
    for (var i = 0; i < _guideActions.length; i++) {
      final r = rectOf(i);
      if (r == null) continue;
      final dy = down ? r.center.dy - from.center.dy : from.center.dy - r.center.dy;
      if (dy < from.height / 2) continue;
      final dx = (r.center.dx - from.center.dx).abs();
      if (dy < bestDy - 1 || ((dy - bestDy).abs() <= 1 && dx < bestDx)) {
        best = i;
        bestDy = dy;
        bestDx = dx;
      }
    }
    return best;
  }

  KeyEventResult _guideKey(LogicalKeyboardKey key, KeyEvent event) {
    final n = _guideActions.length;
    final opened = _guideOpenedAt;
    if ((key.isSelectKey || key.isBackKey) &&
        opened != null &&
        DateTime.now().difference(opened) < const Duration(milliseconds: 500)) {
      return KeyEventResult.handled;
    }
    if (key.isBackKey) {
      _close();
      return KeyEventResult.handled;
    }
    // Up and down move between the rows of buttons; past the first or the
    // last row they do nothing (Back closes), instead of closing the menu.
    if (key.isDownKey || key.isUpKey) {
      final next = _guideRowStep(key.isDownKey);
      if (next != null) setState(() => _guideAction = next);
      return KeyEventResult.handled;
    }
    if (key.isLeftKey) {
      setState(() => _guideAction = (_guideAction - 1).clamp(0, n - 1));
    } else if (key.isRightKey) {
      setState(() => _guideAction = (_guideAction + 1).clamp(0, n - 1));
    } else if (key.isSelectKey && event is KeyDownEvent) {
      unawaited(_guideDo(_guideAction));
    } else if (key.isContextMenuKey) {
      unawaited(_toggleFavorite());
    }
    return KeyEventResult.handled;
  }

  KeyEventResult _listKey(LogicalKeyboardKey key, KeyEvent event) {
    final cats = _listCats;
    if (key.isBackKey) {
      _close();
      return KeyEventResult.handled;
    }
    if (remoteListDelta(key) != 0) {
      // La liste fait le tour sur un appui, s'arrête au bout quand la touche
      // reste enfoncée ; CH+ / CH− avancent d'une page.
      if (_listColumn == 0) {
        final next = remoteListMove(event, _listCat, cats.length) ?? _listCat;
        unawaited(_listOpenCategory(next));
        _scrollIn(_listCatScroll, next, MaTvCategoryList.rowHeight);
      } else if (_listChans.isNotEmpty) {
        setState(() => _listChan = remoteListMove(event, _listChan, _listChans.length) ?? _listChan);
        _scrollIn(_listChanScroll, _listChan, MaTvChannelRow.compactHeight + 6);
      }
      return KeyEventResult.handled;
    }
    if (key.isLeftKey) {
      if (_listColumn == 1) {
        setState(() => _listColumn = 0);
      } else {
        _close();
      }
      return KeyEventResult.handled;
    }
    if (key.isRightKey) {
      if (_listColumn == 0) {
        setState(() => _listColumn = 1);
      } else {
        _close();
      }
      return KeyEventResult.handled;
    }
    if (key.isSelectKey && event is KeyDownEvent) {
      if (_listColumn == 0) {
        setState(() => _listColumn = 1);
      } else {
        _listPlay(_listChan);
      }
      return KeyEventResult.handled;
    }
    if (key.isContextMenuKey && _listColumn == 1 && _listChan < _listChans.length) {
      final id = _listChans[_listChan].id;
      unawaited(MaTvMemory.toggleFavorite(id).then((_) {
        if (mounted) setState(() => _favorites = MaTvMemory.favorites.toSet());
      }));
      return KeyEventResult.handled;
    }
    return KeyEventResult.handled;
  }

  KeyEventResult _replayKey(LogicalKeyboardKey key, KeyEvent event) {
    if (key.isBackKey || key.isLeftKey) {
      _close();
      return KeyEventResult.handled;
    }
    if ((key.isUpKey || key.isDownKey) && _replayPrograms.isNotEmpty) {
      setState(() => _replayIndex = (_replayIndex + (key.isDownKey ? 1 : -1)).clamp(0, _replayPrograms.length - 1));
      _scrollIn(_replayScroll, _replayIndex, MaTvReplayList.rowHeight + 6);
      return KeyEventResult.handled;
    }
    if (key.isSelectKey && event is KeyDownEvent && _replayIndex < _replayPrograms.length) {
      _playReplay(_replayPrograms[_replayIndex]);
    }
    return KeyEventResult.handled;
  }

  // ---------------------------------------------------------------- layout
  Future<void> _readSports() async {
    // Sans cette liste, les scores restent cachés : redemandée si elle a raté.
    if (MaTvRecorder.last == null) unawaited(MaTvRecorder().list());
    final c = _sportsChoices;
    final data = await _client.sports(kinds: c.kinds, teams: sportServerTeams(c.teams, c.reminders), limit: 60);
    if (!mounted || data == null || _list.isEmpty) return;
    final here = _channel.id;
    SportEvent? match;
    for (final e in data.events) {
      if (e.live && e.channels.any((ch) => ch.id == here)) {
        match = e;
        break;
      }
    }
    final started = kickOffs(Map.of(_sportStates), data.events, reminders: c.reminders, teams: c.teams);
    for (final e in data.events) {
      _sportStates[e.id] = e.state;
    }
    String? flash;
    // VJOD 5.77 : ni score ni but d'un match enregistré pas encore vu, ni en
    // différé (le score de Ma TV est celui du direct).
    _match = match;
    final missed = _catchMatch;
    if (missed != null) _catchMatch = data.events.where((e) => e.id == missed.id).firstOrNull ?? missed;
    if (match != null) match = ScoreGuard.read().safe(match);
    final moment = _behindLive ? null : match?.last;
    if (c.banner && moment != null && DateTime.now().difference(moment.at) < const Duration(minutes: 3) &&
        (_momentSeen == null || moment.at.isAfter(_momentSeen!))) {
      _momentSeen = moment.at;
      flash = moment.label;
    }
    if (started.isNotEmpty) {
      final e = started.first;
      final where = e.channels.isEmpty ? '' : ' · ${e.channels.first.name}';
      flash = 'Coup d\u2019envoi : ${e.home} \u2013 ${e.away}$where';
    }
    setState(() => _sport = c.banner ? match : null);
    if (flash != null) _sayFlash(flash);
  }

  /// Un mot en haut de l'image, 8 secondes.
  void _sayFlash(String text) {
    setState(() => _sportFlash = text);
    _flashTimer?.cancel();
    _flashTimer = Timer(const Duration(seconds: 8), () {
      if (mounted) setState(() => _sportFlash = null);
    });
  }

  /// VJOD 5.80 : ce que le téléphone en 2e écran montre de la chaîne : le
  /// programme à l'image (en différé, celui d'alors) et le match.
  SecondScreenNow? _secondScreenNow() {
    if (!mounted || _list.isEmpty) return null;
    final ch = _channel;
    final replay = _replaying;
    final shown = (_pausedAt ?? DateTime.now()).subtract(_delay);
    final p = replay ?? ch.programAt(shown);
    final live = replay == null && !_behindLive;
    var match = _match;
    if (match != null && ((replay != null && !_catchUp) || !match.channels.any((c) => c.id == ch.id))) match = null;
    if (match != null) match = _behindLive ? match.withoutScore() : ScoreGuard.read().safe(match);
    return SecondScreenNow(
      key: '${ch.id}|${p?.start.millisecondsSinceEpoch ?? 0}',
      title: p?.title ?? ch.name,
      subtitle: [
        if (p != null) ch.name,
        if (p != null && p.subtitle.isNotEmpty) p.subtitle,
      ].join(' · '),
      text: p?.description ?? '',
      image: p?.image ?? '',
      start: live ? p?.start : null,
      end: live ? p?.end : null,
      match: match,
    );
  }

  /// On ne regarde pas le direct : son score en dirait trop.
  bool get _behindLive => _delay > Duration.zero || _pausedAt != null || _replaying != null;

  Widget _sportChip(SportEvent e) {
    final odds = _sportsChoices.odds && e.odds.isNotEmpty
        ? [for (final k in const ['1', 'N', '2']) if (e.odds[k] != null) '$k ${e.odds[k]!.toStringAsFixed(2).replaceAll('.', ',')}'].join('  ')
        : '';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(color: MaTvColors.panel, borderRadius: BorderRadius.circular(10)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(color: MaTvColors.live, borderRadius: BorderRadius.circular(5)),
                child: Text(e.clockText, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700)),
              ),
              const SizedBox(width: 8),
              Text('${e.home}  ${e.scoreText.isEmpty ? '\u2013' : e.scoreText}  ${e.away}',
                  style: const TextStyle(color: MaTvColors.ink, fontSize: 16, fontWeight: FontWeight.w700)),
            ],
          ),
          if (odds.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(odds, style: const TextStyle(color: MaTvColors.mute, fontSize: 12.5)),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_inPip) {
      // The small window: the picture alone.
      return ColoredBox(
        color: Colors.black,
        child: KeyedSubtree(key: GlobalObjectKey(_engine), child: _engine.view()),
      );
    }
    final ch = _list.isEmpty ? null : _channel;
    final sport = _sport;
    return PopScope(
      canPop: _overlay == _Overlay.none && _replaying == null,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_overlay != _Overlay.none) {
          _close();
        } else if (_replaying != null) {
          _tune(immediate: true);
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Focus(
          focusNode: _focus,
          autofocus: true,
          onKeyEvent: _onKey,
          child: MouseRegion(
            onHover: (_) => _wake(),
            cursor: _bigScreen && !_banner && _overlay == _Overlay.none ? SystemMouseCursors.none : MouseCursor.defer,
            child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onDoubleTap: _bigScreen ? () => unawaited(_toggleFullscreen()) : null,
            onTap: () {
              if (_overlay != _Overlay.none) {
                _close();
              } else if (_banner) {
                setState(() => _banner = false);
              } else {
                _showBanner();
              }
            },
            onVerticalDragEnd: (d) {
              final v = d.primaryVelocity ?? 0;
              if (v.abs() > 300 && _overlay == _Overlay.none) _zap(v < 0 ? 1 : -1);
            },
            child: Stack(
              children: [
                if (_portrait && ch != null) ...[
                  Positioned(
                    top: MediaQuery.paddingOf(context).top,
                    left: 0,
                    right: 0,
                    height: MediaQuery.sizeOf(context).width * 9 / 16,
                    child: KeyedSubtree(key: GlobalObjectKey(_engine), child: _engine.view()),
                  ),
                  Positioned(
                    top: MediaQuery.paddingOf(context).top + MediaQuery.sizeOf(context).width * 9 / 16,
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: GestureDetector(
                      // Les appuis sur le panneau ne doivent pas masquer le bandeau.
                      onTap: () {},
                      onVerticalDragEnd: (_) {},
                      child: VjodPlayerPortraitPanel(
                        channel: ch,
                        now: _now,
                        favorite: _favorites.contains(ch.id),
                        status: _status,
                        replayLabel: _replaying != null
                            ? '${_replaying!.title} · ${maTvDay(_replaying!.start, _now)} ${maTvRange(_replaying!)}'
                            : null,
                        actions: _bandActions,
                        nextChannels: _nextChannels,
                        nextTitle: _t('ENSUITE SUR LA LISTE', 'NEXT IN THE LIST', 'ДАЛЕЕ', '接下来'),
                        onChannel: (c) {
                          final i = _list.indexWhere((x) => x.id == c.id);
                          if (i < 0) return;
                          setState(() => _index = i);
                          _tune(immediate: true);
                        },
                      ),
                    ),
                  ),
                ] else
                  Positioned.fill(
                    child: KeyedSubtree(key: GlobalObjectKey(_engine), child: _engine.view()),
                  ),
                // VJOD 5.54 : en zappant, l'image du programme de la nouvelle
                // chaîne (et son logo) au lieu d'un écran noir, le temps que
                // l'image arrive.
                if (_zapCover && !_picture && ch != null && !_portrait && _replaying == null)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: _ZapCover(channel: ch, now: _now),
                    ),
                  ),
                if (!_picture && !_failed && _pausedAt == null && _status != null && _overlay == _Overlay.none)
                  const Center(child: CircularProgressIndicator(strokeWidth: 2)),
                if (ch != null && !_portrait && (_banner || _number.isNotEmpty) && _overlay == _Overlay.none)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: Builder(builder: (context) {
                      final acts = _bandActions;
                      return VjodPlayerBand(
                        channel: ch,
                        now: _now,
                        favorite: _favorites.contains(ch.id),
                        status: _status ??
                            (_delay > Duration.zero
                                ? _delayLabel
                                : (_pausedAt != null ? _t('En pause', 'Paused', 'Пауза', '已暂停') : null)),
                        sourceLine: _sourceLine,
                        replayLabel: _replaying != null
                            ? '${_replaying!.title} · ${maTvDay(_replaying!.start, _now)} ${maTvRange(_replaying!)}'
                            : null,
                        typedNumber: _number,
                        actions: acts,
                        actionKeys: _bandKeysFor(acts.length),
                        focused: _touch ? -1 : vjodBandIndex(acts, _bandFocus),
                        showRemoteHint: !_touch,
                      );
                    }),
                  ),
                // VJOD 5.43 : le score suit le bandeau de la chaîne, il ne reste plus
                // affiché pendant toute la lecture.
                if (sport != null && !sport.hidden && !_behindLive && ch != null && _banner && sport.channels.any((c) => c.id == ch.id) && _overlay == _Overlay.none)
                  Positioned(top: 24, left: 28, child: _sportChip(sport)),
                if (_sportFlash != null && _overlay == _Overlay.none)
                  Positioned(
                    top: sport != null && !sport.hidden && !_behindLive && _banner ? 92 : 24,
                    left: 28,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      decoration: BoxDecoration(color: MaTvColors.panel, borderRadius: BorderRadius.circular(10)),
                      child: Text(_sportFlash!,
                          style: const TextStyle(color: MaTvColors.accent, fontSize: 16, fontWeight: FontWeight.w700)),
                    ),
                  ),
                if (_number.isNotEmpty)
                  Positioned(
                    top: 32,
                    right: 40,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                      decoration: BoxDecoration(color: MaTvColors.panel, borderRadius: BorderRadius.circular(12)),
                      child: Text(_number, style: const TextStyle(color: MaTvColors.ink, fontSize: 40, fontWeight: FontWeight.w800)),
                    ),
                  ),
                if (_delay > Duration.zero && !_banner && _overlay == _Overlay.none)
                  Positioned(
                    top: 24,
                    right: 32,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(color: MaTvColors.panel, borderRadius: BorderRadius.circular(10)),
                      child: Text(
                        _delayLabel,
                        style: const TextStyle(color: MaTvColors.ink, fontSize: 16, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                if (_touch && _banner && _overlay == _Overlay.none) _touchBar(),
                if (ch != null && _overlay == _Overlay.guide)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: MaTvMiniGuide(
                      channel: ch,
                      programs: _guidePrograms,
                      now: DateTime.now(),
                      actions: [for (final a in _guideActions) (icon: a.icon, label: a.label)],
                      selectedAction: _guideAction,
                      actionKeys: _guideKeysFor(_guideActions.length),
                      onAction: (i) => unawaited(_guideDo(i)),
                    ),
                  ),
                if (_overlay == _Overlay.list) _listPanel(),
                if (ch != null && _overlay == _Overlay.replay) _replayPanel(ch),
                if (ch != null && _overlay == _Overlay.sources)
                  TvSourcesPanel(
                    channelNumber: ch.number,
                    channelName: ch.name,
                    client: _sources,
                    onClose: _close,
                    onPicked: (text) {
                      if (!mounted) return;
                      setState(() => _sourceLine = text);
                      _showBanner();
                      // Rien ne jouait : la source choisie ne s'ouvre pas seule.
                      if (!_picture && _overlay == _Overlay.sources) _reopenHere();
                    },
                  ),
              ],
            ),
          ),
          ),
        ),
      ),
    );
  }

  /// VJOD 5.44 : en haut à droite, des ronds au style VJOD : la liste des
  /// chaînes, les options et Fermer (plus le volume et le plein écran sur
  /// ordinateur). Le reste est dans le bandeau.
  Widget _touchBar() {
    Widget b(IconData icon, String tip, VoidCallback onTap) => Padding(
      padding: const EdgeInsets.only(left: 10),
      child: VjodPlayerRoundButton(icon: icon, label: tip, onTap: onTap, size: 46),
    );
    final pad = MediaQuery.paddingOf(context);
    return Positioned(
      top: 14 + pad.top,
      right: 18 + pad.right,
      child: Container(
        padding: EdgeInsets.zero,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            b(Icons.list_rounded, _t('Chaînes', 'Channels', 'Каналы', '频道'), _openList),
            b(Icons.more_horiz_rounded, _t('Plus', 'More', 'Ещё', '更多'), () => unawaited(_openGuide())),
            if (_bigScreen) b(
              _volume <= 0 ? Icons.volume_off_rounded : _volume < 50 ? Icons.volume_down_rounded : Icons.volume_up_rounded,
              _t('Volume', 'Volume', 'Громкость', '音量'),
              () {
                setState(() => _volumeOpen = !_volumeOpen);
                _showBanner();
              },
            ),
            if (_bigScreen && _volumeOpen)
              SizedBox(
                width: 140,
                child: Slider(
                  value: _volume,
                  max: 100,
                  activeColor: MaTvColors.accent,
                  onChanged: (v) => unawaited(_setVolume(v)),
                ),
              ),
            if (_bigScreen)
              b(
                _fullscreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded,
                _fullscreen ? _t('Quitter le plein écran', 'Exit full screen', 'Выйти из полноэкранного режима', '退出全屏') : _t('Plein écran', 'Full screen', 'Полный экран', '全屏'),
                () => unawaited(_toggleFullscreen()),
              ),
            b(Icons.close_rounded, _t('Fermer', 'Close', 'Закрыть', '关闭'), _leave),
          ],
        ),
      ),
    );
  }

  Widget _listPanel() {
    final cats = _listCats;
    final width = MediaQuery.sizeOf(context).width;
    final narrow = width < 760;
    return Positioned(
      top: 0,
      bottom: 0,
      left: 0,
      width: narrow ? width : 720,
      child: Container(
        color: MaTvColors.panel,
        padding: EdgeInsets.fromLTRB(18, MediaQuery.paddingOf(context).top + 18, 18, 18),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!narrow) ...[
              SizedBox(
                width: 210,
                child: MaTvCategoryList(
                  categories: cats,
                  selected: _listCat,
                  focused: _listColumn == 0,
                  controller: _listCatScroll,
                  onTap: (i) {
                    setState(() => _listColumn = 0);
                    unawaited(_listOpenCategory(i));
                  },
                ),
              ),
              const SizedBox(width: 14),
            ],
            Expanded(
              child: MaTvChannelList(
                channels: _listChans,
                selected: _listChan,
                focused: _listColumn == 1,
                now: DateTime.now(),
                favorites: _favorites,
                playingId: _playingId,
                compact: true,
                controller: _listChanScroll,
                onTap: _listPlay,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _replayPanel(MaTvChannel ch) {
    final width = MediaQuery.sizeOf(context).width;
    return Positioned(
      top: 0,
      bottom: 0,
      left: 0,
      width: width < 760 ? width : 640,
      child: Container(
        color: MaTvColors.panel,
        padding: EdgeInsets.fromLTRB(20, MediaQuery.paddingOf(context).top + 20, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_t('Replay', 'Replay', 'Повтор', '回放').toUpperCase(), style: const TextStyle(color: MaTvColors.mute, fontSize: 13, letterSpacing: 1.2, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text('${ch.number}  ${ch.name}', style: const TextStyle(color: MaTvColors.ink, fontSize: 22, fontWeight: FontWeight.w700)),
            Text(_t('Jusqu’à %d jours en arrière', 'Up to %d days back', 'До %d дней назад', '最多回看 %d 天').replaceFirst('%d', '${ch.replayDays}'), style: const TextStyle(color: MaTvColors.faint, fontSize: 13)),
            const SizedBox(height: 14),
            Expanded(
              child: MaTvReplayList(
                channel: ch,
                programs: _replayPrograms,
                now: DateTime.now(),
                selected: _replayIndex,
                controller: _replayScroll,
                onTap: (i) => _playReplay(_replayPrograms[i]),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// What an entry of the player's menu does.
enum _GuideAction { live, fromStart, record, replay, favorite, grid, multiview, quality, engine, sources, list, report, sleep, secondScreen }

/// L'écran du zapping : l'image du programme en cours, assombrie, et le logo
/// de la chaîne au centre. Rien si le guide n'a pas d'image : le noir reste.
class _ZapCover extends StatelessWidget {
  final MaTvChannel channel;
  final DateTime now;

  const _ZapCover({required this.channel, required this.now});

  @override
  Widget build(BuildContext context) {
    final image = channel.programAt(now)?.image ?? '';
    return Stack(
      fit: StackFit.expand,
      children: [
        if (image.isNotEmpty)
          Image.network(
            image,
            fit: BoxFit.cover,
            cacheWidth: 960,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
        const ColoredBox(color: Color(0x99000000)),
        Center(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 120),
            child: MaTvLogo(url: channel.logo, name: channel.name, size: 96),
          ),
        ),
      ],
    );
  }
}
