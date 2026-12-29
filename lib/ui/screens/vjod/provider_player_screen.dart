// The player of the films and episodes read from the IPTV provider (through
// Ma TV, which picks the best source and switches to the next if one fails).
// Unlike the trailer player it used to borrow, it waits long enough for the
// seedbox to find a source that answers, and it has what a film needs: the
// audio language, subtitles with their size, place and delay, seeking, and
// the remote's keys (OK shows the controls, LEFT / RIGHT seek, PLAY/PAUSE,
// BACK hides the controls then leaves). The picture comes from ExoPlayer, the
// engine of TiviMate, with mpv as the fallback (see vod_engine.dart).
import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:playback_core/playback_core.dart' show PlaybackManager;

import '../../../data/models/series_track_preference.dart';
import '../../../data/services/vjod/series_choices.dart';
import '../../../util/language_matching.dart';
import '../../../util/subtitle_track_logic.dart';
import '../../../data/services/seerr/taste_profile.dart';
import '../../../data/services/sport/score_guard.dart';
import '../../../data/services/vjod/iptv_learning.dart';
import '../../../data/services/vjod/iptv_next.dart';
import '../../../data/services/vjod/iptv_progress.dart';
import '../../../data/services/vjod/iptv_subtitles.dart';
import '../../../data/services/vjod/ma_tv.dart' show MaTvDevice;
import '../../../data/services/vjod/ma_tv_ad_breaks.dart';
import '../../../data/services/vjod/ma_tv_ceiling.dart';
import '../../../data/services/vjod/ma_tv_recordings.dart';
import '../../../data/services/vjod/ma_tv_reports.dart';
import '../../../data/services/vjod/playback_trouble.dart';
import '../../../data/services/vjod/provider_catalog_access.dart';
import '../../../data/services/vjod/vjod_votes.dart';
import '../../../data/services/vjod/web_iptv.dart' show webSilentFileNote;
import '../../../data/services/web_download_helper.dart';
import '../../../preference/seerr_preferences.dart';
import '../../../data/services/vjod/iptv_versions.dart';
import '../../../data/services/vjod/xtream_catalog.dart';
import '../../../util/focus/dpad_keys.dart';
import '../../../util/fullscreen_helper.dart';
import '../../../util/matv_download_name.dart';
import '../../../util/system_ui.dart';
import '../../navigation/destinations.dart';
import '../../screensaver/screensaver_controller.dart';
import '../../widgets/vjod/iptv_cast_sheet.dart';
import '../../widgets/vjod/report_problem.dart';
import '../vjod_tv/tv_engine.dart' show TvEngineChoice;
import 'vod_engine.dart';
import '../../../util/vjod_player_extras.dart';
import '../../../l10n/app_localizations.dart';
import '../../widgets/vjod/vjod_osd_button.dart';
import '../../../playback/delay_limits.dart';
import '../../widgets/playback/subtitle_delay_bar.dart';
import '../../widgets/playback/subtitle_line_picker.dart';
import '../../widgets/vjod/vjod_subtitle_layer.dart';
import '../../../util/vjod_sleep_timer.dart';
import '../../../data/repositories/seerr_repository.dart';
import '../../../playback/second_screen/second_screen.dart';
import '../../../playback/second_screen/second_screen_state.dart';
import '../../../data/services/vjod/soundtrack.dart';
import '../../widgets/vjod/second_screen_dialog.dart';
import '../../../util/vjod_log.dart';
import '../../../util/vjod_text.dart';
import '../../../preference/user_preferences.dart';
import '../../../preference/preference_constants.dart';
import '../../../util/platform_detection.dart';
import '../../../platform/pip_service.dart';
import '../../../data/services/vjod/background_playback.dart';
import '../../../playback/media3_fallback.dart';
import '../../../playback/app_away.dart';
import '../../../playback/iptv_exo_policy.dart';
import '../../../util/provider_resume.dart';
import '../../../playback/remote_play_yield.dart';

/// Where each film was left, for this run of the app, so leaving by mistake
/// and coming back picks up there.
final Map<String, KeptPlace> _kept = {};

/// La minuterie de sommeil passe à l'épisode suivant, qui s'ouvre dans un
/// autre écran.
({int step, DateTime? end})? _sleepCarry;

@visibleForTesting
void resetProviderPlayerMemory() {
  _kept.clear();
  _versionCarry = null;
  _sleepCarry = null;
  _seriesSettings.clear();
  SeriesChoices.instance.clear();
}

/// Ce que [SeriesChoices] ne garde pas, par série de l'IPTV, tant que l'appli
/// reste ouverte : l'image, l'allure et le décalage des sous-titres, et une
/// piste choisie qui n'a ni langue ni nom, reconnue à son numéro.
typedef _SeriesSettings = ({
  VodZoom zoom,
  double subScale,
  bool subRaised,
  double subDelay,
  VodTrack? audio,
  VodTrack? sub,
  int at,
});
final Map<String, _SeriesSettings> _seriesSettings = {};

/// La qualité et le fichier choisis dans le lecteur d'une série, passés à
/// l'épisode qui s'enchaîne (et à lui seul).
({String id, String quality, int? source})? _versionCarry;

/// Ouvre [url] à [position] la prochaine fois (le relais Ma TV d'un film du
/// serveur bloqué reprend à la même minute). Ignoré sous une minute, comme
/// toute reprise.
void seedProviderResume(String url, Duration position) {
  if (position > const Duration(minutes: 1)) _kept[url] = KeptPlace(position, DateTime.now(), seeded: true);
}

/// The language of an audio or subtitle track, in French, from its code
/// (`fre`, `fra`, `fr`, `eng`…) or its title. Empty when nothing says.
String trackLanguageName(String? language, String? title) {
  const names = {
    'fr': 'Français', 'fre': 'Français', 'fra': 'Français',
    'en': 'Anglais', 'eng': 'Anglais',
    'ru': 'Russe', 'rus': 'Russe',
    'zh': 'Chinois', 'chi': 'Chinois', 'zho': 'Chinois',
    'de': 'Allemand', 'ger': 'Allemand', 'deu': 'Allemand',
    'es': 'Espagnol', 'spa': 'Espagnol',
    'it': 'Italien', 'ita': 'Italien',
    'pt': 'Portugais', 'por': 'Portugais',
    'ar': 'Arabe', 'ara': 'Arabe',
    'tr': 'Turc', 'tur': 'Turc',
    'ja': 'Japonais', 'jpn': 'Japonais',
    'ko': 'Coréen', 'kor': 'Coréen',
    'nl': 'Néerlandais', 'dut': 'Néerlandais', 'nld': 'Néerlandais',
    'pl': 'Polonais', 'pol': 'Polonais',
    'uk': 'Ukrainien', 'ukr': 'Ukrainien',
  };
  final code = (language ?? '').trim().toLowerCase();
  final name = names[code] ?? (code.isEmpty ? '' : code.toUpperCase());
  final t = (title ?? '').trim();
  if (name.isEmpty) return t;
  if (t.isEmpty || t.toLowerCase() == code) return name;
  return '$name · $t';
}

/// La piste de [tracks] qui est [chosen] : la même, sinon le même nom, sinon la
/// même langue (un autre moteur ou une autre source les numérote autrement).
VodTrack? sameTrack(List<VodTrack> tracks, VodTrack? chosen) {
  if (chosen == null) return null;
  bool lang(VodTrack t) => t.language.toLowerCase() == chosen.language.toLowerCase();
  return tracks.where((t) => t.id == chosen.id && lang(t) && t.title == chosen.title).firstOrNull ??
      tracks.where((t) => lang(t) && t.title == chosen.title).firstOrNull ??
      (chosen.language.isEmpty ? null : tracks.where(lang).firstOrNull);
}

/// The codes a provider tag (`FR`, `EN`, `RU`, `CN`…) stands for in tracks.
List<String> trackCodesOfTag(String tag) => switch (tag.toUpperCase()) {
  'FR' || 'VF' || 'VFF' || 'VFQ' => const ['fr', 'fre', 'fra'],
  'EN' || 'UK' || 'US' => const ['en', 'eng'],
  'RU' => const ['ru', 'rus'],
  'CN' || 'ZH' => const ['zh', 'chi', 'zho'],
  'DE' => const ['de', 'ger', 'deu'],
  'ES' => const ['es', 'spa'],
  'IT' => const ['it', 'ita'],
  'AR' => const ['ar', 'ara'],
  _ => const [],
};

class ProviderPlayerScreen extends StatefulWidget {
  final String url;
  final String title;

  /// What is playing, to save its place on Ma TV (resume, on any device) and
  /// to learn from it. Null for a playback that keeps nothing.
  final IptvWatch? watch;

  /// A channel's broadcast recorded by the IPTV provider: it may open on the
  /// end of the programme before or on ads, « Passer la pub » jumps 3 min.
  final bool adSkip;

  /// Le moteur des essais, à la place de celui de l'appareil.
  @visibleForTesting
  static VodEngine Function()? engineForTest;
  @visibleForTesting
  static XtreamCatalog? catalogForTest;
  @visibleForTesting
  static Future<MaTvRecordings?> Function()? recordingsForTest;

  /// Ma TV et ses sous-titres, joués par un essai.
  @visibleForTesting
  static IptvSubtitles? subtitlesForTest;

  const ProviderPlayerScreen({super.key, required this.url, this.title = '', this.watch, this.adSkip = false});

  @override
  State<ProviderPlayerScreen> createState() => _ProviderPlayerScreenState();
}

class _ProviderPlayerScreenState extends State<ProviderPlayerScreen>
    with ImmersiveSystemUi {
  // Ma TV may try several sources before one answers: ExoPlayer and mpv get
  // the same time for the first picture (see iptv_exo_policy.dart).
  static const _openTimeout = IptvExoPolicy.firstPictureWait;
  static const _subSizes = [('Petit', 0.75), ('Moyen', 1.0), ('Grand', 1.3), ('Très grand', 1.6)];

  late VodEngine _engine;
  final _focus = FocusNode(debugLabel: 'provider_player');
  final _playFocus = FocusNode(debugLabel: 'provider_player_play');
  final _barFocus = FocusNode(debugLabel: 'provider_player_bar');

  // Moving along the progress bar with the remote: the arrows move a target
  // (10 s a press, faster when held), the jump happens once they stop.
  Duration? _scrubTo;
  Timer? _scrubTimer;
  int _scrubHeld = 0;
  final _subs = <StreamSubscription<Object?>>[];
  final _session =
      '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-${Random().nextInt(1 << 30).toRadixString(36)}';

  bool _loading = true;
  String? _error;
  bool _controls = false;

  // VJOD 4.49: on a computer (and in its browser) a mouse moves over the
  // picture, the window goes full screen and the sound has a slider.
  bool get _bigScreen => !PlatformDetection.isTV && PlatformDetection.useDesktopUi;
  static double _volume = 100;
  bool _volumeOpen = false;
  bool _fullscreen = false;

  Future<void> _toggleFullscreen() async {
    final next = !(await FullscreenHelper.isFullscreen());
    await FullscreenHelper.setFullscreen(next);
    if (mounted) setState(() => _fullscreen = next);
  }

  Future<void> _setVolume(double v) async {
    setState(() => _volume = v.clamp(0, 100).toDouble());
    await _engine.setVolume(_volume);
  }
  Timer? _hideTimer;
  Timer? _noPicture;
  Duration _pos = Duration.zero;
  Duration _dur = Duration.zero;

  // VJOD 4.32: a broadcast recorded by the IPTV provider comes as one long
  // stream with no length (Ma TV's /tv/replay/). Its timeline is the
  // programme's (start and length from the guide): a jump opens the stream
  // again from that minute.
  late final Uri? _cu = () {
    final u = Uri.tryParse(widget.url);
    if (u == null || !u.path.contains('/tv/replay/')) return null;
    final start = int.tryParse(u.queryParameters['start'] ?? '');
    final dur = int.tryParse(u.queryParameters['dur'] ?? '');
    return start == null || dur == null || dur <= 0 ? null : u;
  }();
  Duration _cuOffset = Duration.zero;

  Duration get _cuTotal => Duration(minutes: int.parse(_cu!.queryParameters['dur']!));

  String get _playUrl {
    final override = _urlOverride;
    if (override != null) return override;
    final u = _cu;
    if (u == null || _cuOffset == Duration.zero) return widget.url;
    final start = int.parse(u.queryParameters['start']!) + _cuOffset.inSeconds;
    final left = (_cuTotal - _cuOffset).inMinutes.clamp(5, 600);
    return u.replace(queryParameters: {...u.queryParameters, 'start': '$start', 'dur': '$left'}).toString();
  }

  /// VJOD 5.91 : coupures et démarrages trop longs, envoyés tout seuls à Ma TV.
  late final PlaybackTrouble _trouble = PlaybackTrouble(
    where: 'iptv',
    now: () => (player: _playerName, position: _pos),
  );

  String get _playerName => _engine.runtimeType.toString().replaceAll('VodEngine', '');

  /// Every jump: in the file, or, for a recorded broadcast, from that minute.
  void _seekTo(Duration target) {
    _trouble.seeked();
    if (_cu == null) {
      _reopenAt = target;
      if (_picture) _pos = target;
      if (_engine.reopensFor(target)) {
        setState(() => _loading = true);
        unawaited(_open());
        return;
      }
      unawaited(_engine.seek(target));
      return;
    }
    final to = replayMinute(_pos, target, _cuTotal);
    if (to == null) return;
    setState(() {
      _pos = to;
      _reopenAt = to;
      _loading = true;
    });
    unawaited(_open());
  }

  /// Où rouvrir pendant cette lecture (coupure, autre version, autre moteur).
  /// Null tant que la première place n'est pas connue.
  Duration? _reopenAt;

  /// Garde l'endroit de l'image avant de rouvrir. Sans image, la position du
  /// moteur ne veut rien dire : l'endroit demandé reste le bon.
  void _holdPlace() {
    if (_picture) _reopenAt = _pos;
  }
  bool _playing = false;
  bool _buffering = false;
  bool _picture = false;
  bool _picked = false;
  bool _exoRetried = false;

  // A source that connects then buffers without end (a film too heavy for the
  // box, e.g. AV1 on a cheap box): after this long buffering straight, VJOD
  // steps down to a lighter quality, then, out of lighter ones, gives up with
  // a clear message instead of the never-ending « Chargement ».
  static const _stallTimeout = Duration(seconds: 35);
  Timer? _stall;
  String? _urlOverride; // a lighter source chosen after a stall
  String? _quality; // the movie quality in play, to step down from

  // Changer de version (langue, qualité, fichier) : celle qui joue, celles
  // déjà essayées, et combien d'essais VJOD a faits tout seul.
  String? _copyId;
  int? _sourceNow;
  final Set<String> _triedCopies = {};
  int _autoVersions = 0;
  String? _versionNote;
  int _versionSeq = 0;
  bool _versionBusy = false;

  /// VJOD cherche tout seul une autre version ; l'image revenue l'annule.
  bool _autoSearch = false;
  double _subScale = 1.0;
  bool _subRaised = false;
  double _subDelay = 0;

  // VJOD 5.76 : un sous-titre téléchargé par Ma TV, affiché par VJOD à la
  // place de ceux du fichier. La langue choisie vaut pour les épisodes
  // suivants de la série, tant que l'appli reste ouverte.
  static final Map<String, String> _seriesSubLang = {};
  IptvSubtitle? _webSub;
  String? _webSubLoading;
  int _webSubSeq = 0;
  DateTime _posAt = DateTime.now();
  int _openSeq = 0;

  // Resume and learning.
  final DateTime _startedAt = DateTime.now();
  Duration _watched = Duration.zero;
  Duration _lastPos = Duration.zero;
  Timer? _saveTimer;

  /// Ma TV a dit où en est ce titre. Tant qu'elle ne l'a pas fait, rien n'est
  /// enregistré : la place d'ici pourrait effacer une avance prise ailleurs.
  bool _answered = false;
  Future<({bool answered, IptvProgress? progress})>? _asking;

  /// La place répondue trop tard pour s'ouvrir dessus, proposée dans les
  /// commandes ; [_offerUntil] : le temps regardé après lequel elle s'en va.
  Duration? _offer;
  Duration _offerUntil = Duration.zero;

  /// La dernière place enregistrée (ou celle de l'ouverture).
  Duration _savedPos = Duration.zero;
  bool _watchDone = false;

  /// Where the film picked up, for « Depuis le début ».
  Duration? _resumedFrom;

  // Coupures en pleine lecture, et la pause voulue par la personne.
  final List<DateTime> _cuts = [];
  Timer? _cutTimer;
  bool _paused = false;
  bool _pauseOnPicture = false;

  /// Une coupure est en train d'être rattrapée : un nouvel échec compte comme
  /// la même coupure, pas comme une source à changer.
  bool _recovering = false;

  /// Où le replay du fournisseur s'est arrêté la dernière fois.
  Duration? _stoppedAt;

  /// Où en est la barre affichée : inutile de la redessiner plus de deux fois
  /// par seconde.
  Duration _shownPos = Duration.zero;
  Timer? _restTimer;

  /// Le doigt est posé sur la barre.
  bool _dragging = false;

  /// Une ouverture est en cours et n'a pas encore échoué. mpv annonce souvent
  /// le même échec plusieurs fois.
  bool _awaiting = false;

  /// La pause demandée est faite : si la lecture repart ensuite sans nous
  /// (écran verrouillé, casque), c'est que la personne l'a relancée.
  bool _rested = false;

  // L'enregistrement lu est encore en cours : son fichier grandit.
  bool _recGoing = false;
  bool _catchingUp = false;
  DateTime? _caughtUpAt;

  late final AppAway _away = AppAway(onAway: _onAway, onBack: _onBack);
  DateTime? _awayAt;

  // « J'ai aimé / Bof », asked once during a film's credits.
  bool _voteVisible = false;
  bool _voteAsked = false;
  Timer? _voteTimer;

  // VJOD 5.75 : les pubs d'un enregistrement de Ma TV, sautées toutes seules ;
  // « Revoir » revient à [_adFrom] pendant quelques secondes.
  MaTvAdSkipper? _ads;
  MaTvAdBreak? _adNow;
  MaTvAdBreak? _adSkipped;
  Duration _adFrom = Duration.zero;
  Timer? _adTimer;
  Timer? _adRetry;

  // The episode after this one (series only), offered in the last seconds.
  XtreamEpisode? _nextEp;
  bool _nextVisible = false;
  bool _nextDismissed = false;
  bool _leaving = false;
  int _nextCount = 10;
  bool _nextAuto = true;

  /// Comme le lecteur du serveur : vitesse, cadrage, minuterie de sommeil.
  double _speed = 1;
  VodZoom _zoom = VodZoom.fit;
  int _sleepStep = 0;
  DateTime? _sleepEnd;
  Timer? _sleepTimer;
  Timer? _nextTimer;
  final _nextFocus = FocusNode(debugLabel: 'provider_player_next');
  final _nextCard = FocusNode(debugLabel: 'provider_player_next_card', canRequestFocus: false, skipTraversal: true);

  // « Passer le générique »: how far it jumps for this series, and the last
  // jump, so a correction just after it is learned.
  Duration _introLen = IptvIntroSkip.defaultLength;
  Duration? _skipFrom;
  DateTime? _skipAt;

  XtreamCatalog? get _catalog => ProviderPlayerScreen.catalogForTest ?? currentProviderCatalog();
  Future<MaTvRecordings?> _recordings() =>
      ProviderPlayerScreen.recordingsForTest?.call() ?? MaTvRecorder().list();

  bool get _exoWanted => TvEngineChoice.exoWanted;

  @override
  void initState() {
    super.initState();
    unawaited(loadSupportNumber());
    _startPip();
    // Screen off or app reduced: the film plays on, with its notification.
    unawaited(VjodBackgroundPlayback.start(
      this,
      title: widget.title.isEmpty ? 'VJOD' : widget.title,
      text: 'IPTV',
      onCommand: (cmd) {
        if (!mounted) return;
        if (cmd == 'playPause') {
          _playPause();
        } else if (cmd == 'pause') {
          // VJOD 5.55 : écouteurs débranchés, ou son pas autorisé en fond
          // (là, [_away] s'en charge).
          if (!_away.isAway) _setPlaying(false);
        } else if (cmd == 'stop') {
          // Tout de suite : appli réduite, l'écran ne se ferme qu'au retour.
          unawaited(_engine.stop().catchError((Object e) => vjodLogError('Lecteur IPTV : arrêt', e)));
          _closePlayer(stopped: true);
        }
      },
    ));
    setImmersive(true);
    GetIt.instance<ScreensaverController>().holdPlayback(this);
    _away.attach();
    // In a browser, its own player; the apps keep ExoPlayer / mpv as before.
    final forTest = ProviderPlayerScreen.engineForTest;
    _engine = forTest != null
        ? forTest()
        : kIsWeb
        ? WebVodEngine()
        // Mac and iPhone: Moonfin's Apple player, mpv isn't there.
        : (PlatformDetection.isMacOS || PlatformDetection.isIOS)
        ? AetherVodEngine()
        : (_exoWanted ? ExoVodEngine() : MpvVodEngine());
    // A crash from here on is ExoPlayer's in IPTV (VJOD 5.14).
    if (_engine is ExoVodEngine) unawaited(Media3Fallback.instance.playing(Media3Fallback.iptvMark));
    _listen();
    if (widget.watch?.isSeries ?? false) {
      _speed = SeriesChoices.instance.speed(_seriesKeys) ?? 1;
      final settings = _seriesSettings[widget.watch!.id];
      if (settings != null) {
        _zoom = settings.zoom;
        _subScale = settings.subScale;
        _subRaised = settings.subRaised;
        _subDelay = settings.subDelay;
        // Sauf si un choix a été fait depuis, sur le serveur par exemple.
        if (SeriesChoices.instance.audio(_seriesKeys).at < settings.at) _handAudio = settings.audio;
        if (settings.sub != null && SeriesChoices.instance.subtitles(_seriesKeys).at < settings.at) {
          _handSub = settings.sub;
          _handSubs = true;
        }
      }
    }
    final carried = _sleepCarry;
    _sleepCarry = null;
    if (carried != null) {
      _sleepStep = carried.step;
      _sleepEnd = carried.end;
      _runSleep();
    }
    unawaited(_open());
    unawaited(_loadAds());
    SecondScreen.instance.attach(this, SecondScreenSource(read: _secondScreenNow, details: _secondScreenDetails, music: _secondScreenMusic));
    RemotePlayYield.attach(this);
    // Demande tout de suite à Ma TV les autres versions du titre (bouton
    // « Version », et la bascule si celle-ci ne répond pas).
    if (_versionKind != null) _versionCopies;
    if (widget.watch != null) {
      _saveTimer = Timer.periodic(const Duration(seconds: 30), (_) => _savePlace());
    }
    if (widget.watch?.isSeries ?? false) {
      final version = _versionCarry;
      _versionCarry = null;
      if (version != null && version.id == widget.watch!.id) {
        _quality = version.quality.isEmpty ? null : version.quality;
        _sourceNow = version.source;
      }
      unawaited(_findNext());
      unawaited(IptvIntroSkip.lengthFor(widget.watch!.id).then((d) => _introLen = d));
    }
  }

  /// Les pubs de cet enregistrement ; redemandées tant que Ma TV les cherche.
  Future<void> _loadAds() async {
    final id = recordingIdOfUrl(widget.url);
    if (id == null) return;
    final auto = await MaTvAdSkipSetting.get();
    final all = await _recordings();
    if (!mounted) return;
    if (all == null) {
      _adRetry = Timer(const Duration(minutes: 1), () => unawaited(_loadAds()));
      return;
    }
    _recKnown = true;
    final rec = all.items.where((r) => r.id == id).firstOrNull;
    if (rec == null) return;
    _rec = rec;
    _recGoing = rec.recording;
    if (rec.ads.isNotEmpty) {
      _ads = MaTvAdSkipper(rec.ads, auto: auto);
    } else if (rec.adsPending) {
      _adRetry = Timer(const Duration(minutes: 1), () => unawaited(_loadAds()));
    }
  }

  /// L'enregistrement lu, pour savoir quand il a été vu (« Zéro spoiler »).
  MaTvRecording? _rec;

  /// Ma TV a dit où en est l'enregistrement (fini ou en cours).
  bool _recKnown = false;

  void _checkSeen() {
    final rec = _rec;
    if (rec == null || _watched < const Duration(minutes: 2) || !recordingSeenAt(rec, _pos)) return;
    _rec = null;
    unawaited(ScoreGuard.markSeen(rec.id));
  }

  /// À chaque avancée de la lecture : saute la pub qui commence, ou propose
  /// de passer celle dont Ma TV n'est pas sûre.
  void _checkAds() {
    final ads = _ads;
    if (ads == null || !_picture || _scrubTo != null || !mounted) return;
    final skip = ads.take(_pos);
    if (skip != null) {
      _adFrom = _pos;
      _seekTo(skip.end);
      _adTimer?.cancel();
      _adTimer = Timer(const Duration(seconds: 8), () {
        if (mounted) setState(() => _adSkipped = null);
      });
      setState(() {
        _adSkipped = skip;
        _adNow = null;
      });
      return;
    }
    final now = ads.at(_pos);
    if (now != _adNow) setState(() => _adNow = now);
  }

  bool get _adPillVisible => _error == null && (_adSkipped != null || _adNow != null);

  /// Le bouton de la pub : « Revoir » après un saut, sinon « Passer la pub ».
  void _adAction() {
    final now = _adNow;
    if (_adSkipped != null) {
      _adTimer?.cancel();
      setState(() => _adSkipped = null);
      _seekTo(_adFrom);
    } else if (now != null) {
      setState(() => _adNow = null);
      _seekTo(now.end);
    }
  }

  Widget _adPill() {
    final skipped = _adSkipped;
    final arrow = PlatformDetection.isTV ? '▲  ' : '';
    return Positioned(
      right: 24,
      bottom: 120,
      child: Material(
        color: const Color(0xE60B0B0D),
        borderRadius: BorderRadius.circular(22),
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          canRequestFocus: false,
          onTap: _adAction,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(skipped != null ? Icons.replay_rounded : Icons.fast_forward_rounded, size: 18, color: Colors.white),
                const SizedBox(width: 8),
                Text(
                  skipped != null
                      ? 'Pub sautée (${adBreakLength(skipped.length)})  ·  ${arrow}Revoir'
                      : '${arrow}Passer la pub',
                  style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  int _nextSeq = 0;

  /// Looks up, in the background, the episode that follows this one, in the
  /// copy that plays (language, quality, file).
  Future<void> _findNext() async {
    final w = widget.watch;
    final catalog = _catalog;
    if (w == null || catalog == null) return;
    final copy = _playingCopyId;
    final quality = _quality ?? '', source = _sourceNow;
    final seq = ++_nextSeq;
    try {
      final info = await catalog
          .seriesInfo(copy, quality: quality, source: source)
          .timeout(const Duration(seconds: 30));
      // Le numéro de l'épisode ne vaut que dans la copie d'origine.
      final next = episodeAfter(info, season: w.season, number: w.episode, id: copy == w.id ? w.ep : '');
      if (mounted && seq == _nextSeq) _nextEp = next;
    } catch (e) {
      vjodLogError('IPTV : épisode suivant', e);
    }
  }

  /// In the last 40 seconds of an episode: « Épisode suivant » with a
  /// 10-second countdown (OK plays it now, BACK or « Annuler » stays).
  /// VJOD 4.28: the same settings as the library's player (Réglages →
  /// Lecture): « Épisode suivant » off shows nothing, autoplay off shows the
  /// card without a countdown, and the countdown lasts as long as there.
  ({bool show, bool auto, int seconds}) get _nextSettings {
    final getIt = GetIt.instance;
    if (!getIt.isRegistered<UserPreferences>()) return (show: true, auto: true, seconds: 10);
    final p = getIt<UserPreferences>();
    return (
      show: p.get(UserPreferences.nextUpBehavior) != NextUpBehavior.disabled,
      auto: p.get(UserPreferences.autoplayNextEpisode),
      seconds: (p.get(UserPreferences.nextUpTimeout) / 1000).round().clamp(3, 30),
    );
  }

  bool get _nextShown => _nextVisible && _nextEp != null && _error == null;

  void _checkNext() {
    // Revenu en arrière : la carte n'a plus lieu d'être.
    if (_nextVisible && _dur - _pos > const Duration(seconds: 50)) {
      final focused = _nextCard.hasFocus;
      _nextTimer?.cancel();
      setState(() => _nextVisible = false);
      if (focused) _focus.requestFocus();
    }
    if (_paused) return;
    if (_nextEp == null || _nextDismissed || _nextVisible || _leaving) return;
    // « Arrêt à la fin de l'épisode » : rien ne s'enchaîne.
    if (_sleepStep == -1) return;
    if (!_engine.durationKnown || _dur < const Duration(minutes: 5)) return;
    final remaining = _dur - _pos;
    if (remaining > const Duration(seconds: 40) || remaining <= Duration.zero) return;
    final s = _nextSettings;
    if (!s.show) {
      _nextDismissed = true;
      return;
    }
    setState(() {
      _nextVisible = true;
      _nextAuto = s.auto;
      _nextCount = s.seconds;
    });
    _nextTimer?.cancel();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _nextShown && _inFront) _nextFocus.requestFocus();
    });
    if (!s.auto) return;
    _nextTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
      } else if (!_playing || !_inFront) {
        // En pause, ou un menu ouvert : le décompte attend.
      } else if (_nextCount <= 1) {
        t.cancel();
        _goNext();
      } else {
        setState(() => _nextCount--);
      }
    });
  }

  void _dismissNext() {
    _nextTimer?.cancel();
    setState(() {
      _nextVisible = false;
      _nextDismissed = true;
    });
    _focus.requestFocus();
  }

  void _goNext() {
    final w = widget.watch;
    final ep = _nextEp;
    final catalog = _catalog;
    if (w == null || ep == null || catalog == null || _leaving) return;
    _leaving = true;
    _nextTimer?.cancel();
    // Un menu resté ouvert : c'est cet écran-ci que l'épisode remplace.
    _closeMenus();
    final copy = _playingCopyId;
    if (copy != w.id) {
      // Ce qui a été réglé pour la série suit dans l'autre copie.
      final subs = _seriesSubLang[w.id];
      if (subs != null) _seriesSubLang[copy] = subs;
      if (_introLen != IptvIntroSkip.defaultLength) unawaited(IptvIntroSkip.remember(copy, _introLen));
    }
    if (_quality != null || _sourceNow != null) {
      _versionCarry = (id: copy, quality: _quality ?? '', source: _sourceNow);
    }
    // La minuterie continue dans l'écran de l'épisode suivant.
    if (_sleepStep > 0) _sleepCarry = (step: _sleepStep, end: _sleepEnd);
    // Le lecteur est commun : cet écran a fini de l'écouter et de l'arrêter
    // avant que le suivant s'en serve.
    _finishWatch();
    unawaited(_engine.stop().catchError((Object e) => vjodLogError('Lecteur IPTV : arrêt', e)));
    context.pushReplacement(
      Destinations.providerPlayer(
        url: catalog.episodeUrl(ep),
        title: '${w.name} · S${ep.season} É${ep.number}',
        watch: IptvWatch(
          kind: 'series',
          id: copy,
          name: w.name,
          tmdb: w.tmdb,
          poster: w.poster,
          ep: ep.id,
          ext: ep.extension,
          season: ep.season,
          episode: ep.number,
          epName: ep.title,
        ),
      ),
    );
  }

  /// « Passer le générique »: shown in an episode's first 6 minutes.
  bool get _canSkipIntro =>
      (widget.watch?.isSeries ?? false) && _skipFrom == null &&
      _pos > const Duration(seconds: 2) && _pos < const Duration(minutes: 6);

  /// « Passer la pub »: in a recorded broadcast's first 20 minutes.
  bool get _canSkipAds => widget.adSkip && _pos < const Duration(minutes: 20);

  void _skipIntro() {
    final from = _pos;
    setState(() {
      _skipFrom = from;
      _skipAt = DateTime.now();
    });
    _seekTo(from + _introLen);
  }

  /// A seek by hand just after « Passer le générique »: the jump was too short
  /// or too long, the length it should have had is kept for this series.
  void _learnIntro(Duration landed) {
    final from = _skipFrom, at = _skipAt, w = widget.watch;
    if (from == null || at == null || w == null) return;
    if (DateTime.now().difference(at) > const Duration(seconds: 25)) return;
    final len = IptvIntroSkip.corrected(from, landed);
    if (len == null) return;
    _introLen = len;
    unawaited(IptvIntroSkip.remember(w.id, len));
  }

  /// Saves where this playback stands, on Ma TV, for this profile.
  void _savePlace() {
    final w = widget.watch;
    if (w == null || _dur <= Duration.zero || _pos < const Duration(seconds: 30)) return;
    // Ma TV n'a pas encore dit où en était ce titre : on lui redemande.
    if (!_answered) {
      if (!_watchDone) unawaited(_askPlace(w).then((p) => _lateAnswer(p)));
      return;
    }
    // Sa place, plus loin, est proposée : ne pas l'effacer.
    if (_offer != null) return;
    // En pause, la même place renvoyée effacerait l'avance prise ailleurs.
    if ((_pos - _savedPos).abs() < const Duration(seconds: 5)) return;
    final at = _pos;
    // Ma TV compte un replay vu à 85 % : trop tôt pour un enregistrement, et
    // tant qu'il se fait encore (ou qu'on ne le sait pas) il n'a pas de fin.
    // Sans la durée, elle garde la place telle quelle.
    final notOver = w.isRecording &&
        (_recGoing || !_recKnown || (watchedToTheEnd('replay', at, _dur) && !watchedToTheEnd('rec', at, _dur)));
    unawaited(IptvProgressStore.save(w, at, _engine.durationKnown && !notOver ? _dur : Duration.zero).then((ok) {
      // Un envoi raté se refait au passage suivant.
      if (ok) _savedPos = at;
    }));
  }

  /// Demande à Ma TV où en est ce titre ; vrai [answered] quand elle l'a dit.
  Future<({bool answered, IptvProgress? progress})> _askPlace(IptvWatch w) => _asking ??= _readPlace(w);

  Future<({bool answered, IptvProgress? progress})> _readPlace(IptvWatch w) async {
    try {
      final r = await IptvProgressStore.read(w.kind, w.id, tmdb: w.tmdb);
      final p = r.progress;
      // Une série n'a qu'une place : celle d'un autre épisode ne dit rien ici.
      final other = p != null && w.isSeries && !p.isEpisode(w.ep, w.season, w.episode);
      return (answered: r.answered, progress: other ? null : p);
    } finally {
      _asking = null;
    }
  }

  /// Où ouvrir la première fois : la place gardée ici ou celle de Ma TV, la
  /// plus récente. Null pour le début.
  Future<Duration?> _firstPlace() async {
    final w = widget.watch;
    final local = _kept[widget.url];
    if (w == null || (local?.seeded ?? false)) {
      _answered = true;
      return bestResume(local: local);
    }
    final asked = _askPlace(w);
    var late = false;
    final r = await asked.timeout(const Duration(seconds: 3), onTimeout: () {
      late = true;
      return (answered: false, progress: null);
    });
    if (late) unawaited(asked.then(_lateAnswer));
    if (!mounted) return null;
    if (r.answered) _answered = true;
    return bestResume(local: local, remote: r.progress);
  }

  bool _toldSilent = false;

  /// Ma TV a répondu une fois le film parti : sa place est proposée si elle
  /// est plus loin que celle d'ici.
  void _lateAnswer(({bool answered, IptvProgress? progress}) r) {
    if (!r.answered && !_toldSilent) {
      _toldSilent = true;
      vjodLogError('Lecteur IPTV : place gardée', 'Ma TV ne répond pas, rien n\'est enregistré pour l\'instant');
    }
    if (!r.answered || _answered || !mounted || _watchDone) return;
    _answered = true;
    final p = r.progress;
    if (p == null || !p.resumable || p.position - _pos < const Duration(minutes: 1)) return;
    setState(() {
      _offer = p.position;
      _offerUntil = _watched + const Duration(minutes: 2);
    });
    _showControls();
  }

  void _takeOffer() {
    final to = _offer;
    if (to == null) return;
    setState(() => _offer = null);
    _seekTo(to);
    _showControls();
  }

  /// Garde sur cet appareil où en est la lecture, quand elle a avancé.
  void _keepPlace() {
    if (_dur <= Duration.zero) return;
    final kept = _kept[widget.url];
    if (kept != null && !kept.seeded && (_pos - kept.position).abs() < const Duration(seconds: 1)) return;
    _kept[widget.url] = KeptPlace(
      _pos,
      DateTime.now(),
      finished: _engine.durationKnown &&
          !_recGoing &&
          watchedToTheEnd(
            (widget.watch?.isRecording ?? false) ? 'rec' : widget.watch?.kind ?? (_cu == null ? null : 'replay'),
            _pos,
            _dur,
          ),
      sure: _answered,
    );
  }

  /// Dernier enregistrement de cette lecture, et fin de l'écoute du moteur.
  /// La langue du sous-titre à retélécharger pour cet épisode, sauf si un
  /// autre choix a été fait depuis, sur le serveur par exemple.
  String? _webSubLang() {
    final lang = _seriesSubLang[widget.watch?.id];
    if (lang == null) return null;
    final chosen = SeriesChoices.instance.subtitles(_seriesKeys);
    if (chosen.isEmpty) return lang;
    final code = normalizeLanguage(lang);
    return languageMatchesPreferred(chosen.language, code, toIso3Language(code)) ? lang : null;
  }

  /// Le décalage vaut-il encore pour un autre fichier vidéo ?
  bool get _delayHolds => _webSub == null && _subDelay.abs() <= PlaybackManager.heldSubtitleDelayMaxSeconds;

  /// Pour l'épisode suivant, même dans une autre copie de la série.
  void _keepSettings(IptvWatch w) {
    VodTrack? unnamed(VodTrack? t) => t != null && t.language.isEmpty && t.title.isEmpty ? t : null;
    final settings = (
      zoom: _zoom,
      subScale: _subScale,
      subRaised: _subRaised,
      // Un grand écart, ou celui d'un sous-titre téléchargé, ne vaut que pour
      // ce fichier-là.
      subDelay: _delayHolds ? _subDelay : 0.0,
      audio: unnamed(_handAudio),
      sub: unnamed(_handSub),
      at: SeriesChoices.instance.now(),
    );
    _seriesSettings[w.id] = settings;
    _seriesSettings[_playingCopyId] = settings;
  }

  void _finishWatch() {
    if (_watchDone) return;
    final w = widget.watch;
    if (w != null) {
      _savePlace();
      if (w.isSeries) _keepSettings(w);
      // A channel's replay teaches nothing about films and series.
      if (!w.isReplay) {
        unawaited(IptvLearning.record(
          watch: w,
          startedAt: _startedAt,
          position: _pos,
          duration: _engine.durationKnown ? _dur : Duration.zero,
          watched: _watched,
        ));
      }
    }
    _watchDone = true;
    _saveTimer?.cancel();
    _cutTimer?.cancel();
    _noPicture?.cancel();
    _stall?.cancel();
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    _subs.clear();
  }

  void _listen() {
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    _subs.clear();
    final e = _engine;
    _subs.addAll([
      e.position.listen((p) {
        // Time really played: small steps forward, not seeks.
        final step = p - _lastPos;
        if (_playing && step > Duration.zero && step < const Duration(seconds: 5)) _watched += step;
        _lastPos = p;
        _trouble.position(p);
        // Avant l'image, le moteur peut encore annoncer le début du fichier.
        if (!_picture) return;
        _pos = _cu == null ? p : _cuOffset + p;
        _posAt = DateTime.now();
        if (p > Duration.zero) _keepPlace();
        // La source a fini par repartir : le message n'a plus lieu d'être.
        if (_error != null && _playing && step > Duration.zero && step < const Duration(seconds: 5) && mounted) {
          setState(() => _error = null);
          _holdAgain();
        }
        if (_offer != null && _watched >= _offerUntil && mounted) setState(() => _offer = null);
        _checkSleep();
        _checkVote();
        _checkAds();
        _checkSeen();
        if (mounted) _checkNext();
        if (_controls && mounted && (_pos - _shownPos).abs() >= const Duration(milliseconds: 500)) {
          _shownPos = _pos;
          setState(() {});
        }
      }),
      e.duration.listen((d) {
        final total = _cu == null ? d : _cuTotal;
        if (mounted && total != _dur) setState(() => _dur = total);
      }),
      e.playing.listen((p) {
        if (!p) {
          if (_paused && _picture) _rested = true;
        } else if (_rested) {
          _rested = false;
          if (_picture && !_away.isAway) _paused = false;
        }
        // Arrêté par la minuterie : une nouvelle en retard du moteur ne doit
        // pas garder la télé allumée toute la nuit.
        if (p && !_paused) GetIt.instance<ScreensaverController>().holdPlayback(this);
        if (mounted && p != _playing) setState(() => _playing = p);
        _tellPlaying();
      }),
      e.completed.listen((done) {
        if (done && mounted) _onCompleted();
      }),
      e.buffering.listen((b) {
        if (!mounted) return;
        if (b != _buffering) setState(() => _buffering = b);
        _tellPlaying();
        _trouble.buffering(b);
        // Buffering with no end means a stuck source: arm the step-down.
        if (b) {
          _stall ??= Timer(_stallTimeout, _onStall);
        } else {
          _stall?.cancel();
          _stall = null;
        }
      }),
      e.firstFrame.listen((_) {
        _picture = true;
        _catchingUp = false;
        _recovering = false;
        _cutTimer?.cancel();
        if (_autoSearch) {
          // La source a fini par répondre pendant la recherche d'une autre.
          _autoSearch = false;
          _versionSeq++;
        }
        // Le moteur n'annonce que les changements : s'il attend déjà des
        // données, le blocage se compte à partir d'ici.
        if (_buffering) _stall ??= Timer(_stallTimeout, _onStall);
        _trouble.picture();
        _noPicture?.cancel();
        if (mounted) {
          setState(() {
            _error = null;
            _loading = false;
            _versionNote = null;
          });
        }
        // Un autre moteur ou une autre source garde la vitesse, le cadrage et
        // le décalage des sous-titres. ExoPlayer est commun à tous les
        // écrans : il a peut-être encore ceux du film d'avant.
        unawaited(e.setSpeed(_speed));
        unawaited(e.setSubtitleDelay(_webSub == null ? _subDelay : 0));
        if (_pauseOnPicture) {
          _pauseOnPicture = false;
          unawaited(e.pause());
        }
        _holdAgain();
        if (_zoom != VodZoom.fit) unawaited(e.setZoom(_zoom));
        final subLang = _webSubLang();
        if (_canFetchSubs && subLang != null && _webSub == null && _webSubLoading == null) {
          unawaited(_fetchSubs(subLang, quiet: true));
        }
        // Picked up where it was left: the controls show « Depuis le début ».
        if (mounted && _resumedFrom != null) _showControls();
      }),
      if (e is SilentFileEngine) (e as SilentFileEngine).silent.listen((_) => _onSilentFile()),
      e.tracksChanged.listen((_) {
        if (!mounted) return;
        setState(() {});
        _pickLanguages();
        // Jamais deux sous-titres l'un sur l'autre.
        if (_webSub != null && _engine.subtitleId != null) unawaited(_engine.setSubtitle(null));
      }),
      e.errors.listen((msg) {
        if (!mounted) return;
        vjodLogError('Lecteur IPTV : erreur du moteur', '${_engine.name} : $msg');
        // Déjà en attente de réouverture, message affiché, ou autre version
        // en route : un écho du même échec.
        if (_error != null || (_cutTimer?.isActive ?? false)) return;
        if (!_picture) {
          if (!_awaiting) return;
          _awaiting = false;
        }
        if (!_picture && _recovering) {
          _onCut();
          return;
        }
        if (_picture) {
          // Le flux a lâché en plein film : signalé si l'image ne repart pas.
          // En pause, mpv peut se plaindre sans que rien ne soit perdu.
          // Lui annonce une vraie coupure par la fin du flux ([_onCompleted]).
          if (_playing || _engine is ExoVodEngine) _trouble.interrupted();
          if (_engine is! MpvVodEngine) _onCut();
          return;
        }
        final exo = _engine;
        if (exo is ExoVodEngine) {
          final step = IptvExoPolicy.onExoError(exo.lastTrouble, retried: _exoRetried);
          vjodLogError('Lecteur IPTV : erreur ExoPlayer', '${exo.lastTrouble.name} → ${step.name}');
          if (_apply(step)) return;
          _giveUp(_noSourceMessage, detail: msg);
          return;
        }
        // The web engine's messages are already a full French sentence.
        if (_engine is WebVodEngine) {
          _giveUp(msg);
        } else {
          _giveUp(_badSourceMessage, detail: msg);
        }
      }),
    ]);
  }

  Future<void> _open() async {
    _cutTimer?.cancel();
    // Appli derrière ou télé en veille : [_onBack] rouvrira.
    if (_away.isAway || _watchDone) return;
    final seq = ++_openSeq;
    _awaiting = false;
    _rested = false;
    // En pause avant la réouverture, en pause après.
    _pauseOnPicture = _paused;
    _trouble.open(widget.url, title: widget.title, source: _cu == null ? 'film ou série IPTV' : 'replay');
    // Ma TV's file measure (film page badges) leaves the accounts to us.
    markProviderPlayStarted();
    _picture = false;
    _noPicture?.cancel();
    _stall?.cancel();
    _stall = null;
    // Both engines get the full minute Ma TV may need to find a source: a
    // slow start is the server's, not ExoPlayer's. ExoPlayer only hands over
    // to mpv early when it plays the sound without a picture.
    final openedAt = DateTime.now();
    DateTime? soundSince;
    _noPicture = Timer.periodic(const Duration(seconds: 2), (t) {
      if (!mounted || seq != _openSeq || _picture || _error != null) {
        t.cancel();
        return;
      }
      final now = DateTime.now();
      if (_playing && !_buffering) {
        soundSince ??= now;
      } else {
        soundSince = null;
      }
      final since = soundSince;
      final step = IptvExoPolicy.onNoPicture(
        onExo: _engine is ExoVodEngine,
        waited: now.difference(openedAt),
        soundFor: since == null ? Duration.zero : now.difference(since),
        limit: _openTimeout,
      );
      if (step == IptvStep.wait) return;
      t.cancel();
      vjodLogError('Lecteur IPTV : pas d\'image', '${_engine.name} → ${step.name}');
      if (_apply(step)) return;
      _giveUp(_noSourceMessage);
    });
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || seq != _openSeq) return;
    if (_cu != null && _dur == Duration.zero) _dur = _cuTotal;
    var from = _reopenAt;
    if (from == null) {
      final first = await _firstPlace();
      if (!mounted || seq != _openSeq) return;
      from = _reopenAt = first ?? Duration.zero;
      _resumedFrom = first;
      _pos = from;
    }
    // Quelques secondes avant, pour se remettre dans la scène.
    final start = from > const Duration(seconds: 10) ? from - const Duration(seconds: 5) : Duration.zero;
    if (!_opened) _savedPos = start;
    _opened = true;
    _picked = false;
    try {
      // Each playback carries its own number, so Ma TV tells two devices
      // behind the same box apart: one seeking never cuts the other's film.
      // A recorded broadcast picks up by opening the stream at that minute.
      if (_cu != null) _cuOffset = Duration(minutes: from.inMinutes);
      _awaiting = true;
      await _engine
          .open(_playUrl, {'X-VJOD-Session': _session}, start: _cu == null ? start : Duration.zero)
          .timeout(_openTimeout);
      unawaited(_engine.styleSubtitles(scale: _subScale, raised: _subRaised));
      if (_bigScreen && _volume != 100) unawaited(_engine.setVolume(_volume));
      if (mounted && (_engine is MpvVodEngine || _engine is WebVodEngine)) setState(() => _loading = false);
    } catch (e) {
      // Le même échec, déjà annoncé par le moteur.
      if (!mounted || seq != _openSeq || !_awaiting) return;
      _awaiting = false;
      if (_recovering && e is! TimeoutException) {
        _onCut();
        return;
      }
      if (_engine is ExoVodEngine) {
        // A timeout is the source's (Ma TV still looking); anything else, as before.
        final trouble = e is TimeoutException ? ExoTrouble.source : ExoTrouble.unknown;
        if (_apply(IptvExoPolicy.onExoError(trouble, retried: _exoRetried))) return;
      }
      vjodLogError('Lecteur IPTV : ouverture', e);
      _giveUp(e is TimeoutException ? _noSourceMessage : _badSourceMessage, detail: '$e');
    }
  }

  /// Shows [message] in place of the picture and tells Ma TV which title
  /// would not play, with which player.
  /// « Réessayer » and « Signaler un problème » on the error screen: OK on the
  /// remote reaches the first at once.
  final _retryFocus = FocusNode(debugLabel: 'ProviderPlayerRetry');
  final _reportFocus = FocusNode(debugLabel: 'ProviderPlayerReport');

  /// [detail] : le message technique, pour le signalement seulement.
  void _failWith(String message, {String detail = ''}) {
    _awaiting = false;
    _nextTimer?.cancel();
    setState(() {
      _error = message;
      _nextVisible = false;
      _scrubTo = null;
      _dragging = false;
    });
    _trouble.failed();
    _tellPlaying();
    // La télé peut se mettre en veille ; repris quand la lecture repart.
    GetIt.instance<ScreensaverController>().releasePlayback(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _error != null && _inFront) _retryFocus.requestFocus();
    });
    MaTvReports.instance.play(
      detail.isEmpty ? message : '$message ($detail)',
      where: 'iptv',
      title: widget.title,
      player: _playerName,
      source: widget.url,
      position: _pos,
    );
  }

  static const _badSourceMessage = 'Cette source ne s\'ouvre pas. Réessaie, ou choisis une autre version.';
  static const _noSourceMessage = 'Aucune source n\'a répondu à temps. Réessaie dans un moment.';

  /// Does what [IptvExoPolicy] decided for ExoPlayer: open it once more (Ma TV
  /// may still be looking for a source), or hand over to mpv when ExoPlayer
  /// itself is at fault. False when there is nothing left to try (give up, or
  /// already on mpv): the caller shows its message.
  bool _apply(IptvStep step) {
    if (_engine is! ExoVodEngine) return false;
    switch (step) {
      case IptvStep.wait:
        return true;
      case IptvStep.retryExo:
        _exoRetried = true;
        _holdPlace();
        unawaited(_open());
        return true;
      case IptvStep.toMpv:
        unawaited(_switchEngine(MpvVodEngine()));
        return true;
      case IptvStep.giveUp:
        return false;
    }
  }

  /// A source stuck buffering: step down to a lighter quality if there is one,
  /// else hand ExoPlayer to mpv, else give up with a clear message.
  void _onStall() {
    _stall = null;
    // Still stuck buffering (a frame may have shown then frozen): act. The
    // « no first frame » case is _noPicture's; this one is the endless buffer.
    if (!mounted || _error != null || !_buffering) return;
    // Pas encore d'image : Ma TV cherche peut-être toujours une source, et
    // [_noPicture] s'en occupe. ExoPlayer, lui, dit combien il a en réserve.
    if (!_picture && _engine is! ExoVodEngine) return;
    final exo = _engine;
    final step = exo is ExoVodEngine
        ? IptvExoPolicy.onExoStall(picture: _picture, bufferedAhead: exo.bufferedAhead, retried: _exoRetried)
        : IptvStep.giveUp;
    // No picture yet and little data: Ma TV is still looking for a source,
    // the first-picture wait deals with it.
    if (step == IptvStep.wait) return;
    // A real stall: counted for the learnt quality ceiling (4K that stutters).
    unawaited(MaTvCeiling.stalled(filmHeight(_engine.videoHeight, _urlOverride ?? widget.url)));
    if (_stepDownQuality()) return;
    if (_apply(step)) return;
    _giveUp(vjodText(
      context,
      fr: 'Cette source est trop lourde pour cet appareil. Essaie une autre source, ou lis-la sur un appareil plus puissant.',
      en: 'This source is too heavy for this device. Try another source, or play it on a more powerful device.',
      ru: 'Этот источник слишком тяжёлый для этого устройства. Попробуй другой источник или более мощное устройство.',
      zh: '此来源对本设备来说太吃力了。换一个来源，或用性能更强的设备播放。',
    ));
  }

  /// Reopens a stalled film one quality lower (lighter to decode). Films only:
  /// a recorded broadcast is a single stream, and a series steps down per
  /// episode elsewhere. False when there is no lighter quality to try.
  bool _stepDownQuality() {
    final w = widget.watch;
    if (w == null || _cu != null || w.isSeries || w.tmdb.isEmpty) return false;
    final catalog = _catalog;
    if (catalog == null) return false;
    final copies = catalog.copiesNow(XtreamKind.movie, w.tmdb);
    if (copies.isEmpty) return false;
    // The copy playing now (same language, same version), not the first one
    // of the list: 5.23 could switch a French film to another copy.
    final playing = movieIdOfUrl(_urlOverride ?? widget.url);
    final copy = copies.where((c) => c.id == playing).firstOrNull ??
        orderByLanguages(copies, currentProviderLanguages()).first;
    _quality ??= defaultQuality(copy.qualities, MaTvDevice.maxHeight);
    final lower = nextLowerQuality(copy.qualities, _quality ?? '');
    if (lower == null) return false;
    _quality = lower;
    _urlOverride = catalog.movieUrl(copy, quality: lower);
    _holdPlace();
    _forgetDelay();
    setState(() {
      _loading = true;
      _picked = false;
    });
    unawaited(_open());
    return true;
  }

  /// Le film ou la série qui joue a d'autres versions chez Ma TV (langues,
  /// qualités, fichiers) : pas un enregistrement du direct ni un replay.
  XtreamKind? get _versionKind {
    final w = widget.watch;
    if (w == null || _cu != null || w.tmdb.isEmpty) return null;
    if (w.isSeries) return XtreamKind.series;
    return w.kind == 'movie' ? XtreamKind.movie : null;
  }

  /// Le numéro de la copie qui joue chez le fournisseur.
  String get _playingCopyId {
    final w = widget.watch;
    final known = _copyId;
    if (known != null) return known;
    if (w == null) return '';
    if (w.isSeries) return w.id;
    return movieIdOfUrl(_playUrl) ?? w.id;
  }

  /// Les copies du titre, déjà connues de Ma TV (vide le temps qu'elle réponde).
  List<XtreamTitle> get _versionCopies {
    final kind = _versionKind;
    final catalog = _catalog;
    if (kind == null || catalog == null) return const [];
    return catalog.copiesNow(kind, widget.watch!.tmdb);
  }

  /// Rouvre le titre dans une autre version, à l'endroit où il en était.
  /// Pour une série, le même épisode (saison et numéro) dans l'autre copie.
  /// False quand cette version n'a pas pu être trouvée.
  Future<bool> _playVersion(XtreamTitle copy, {String quality = '', int? source, String? note}) async {
    final w = widget.watch;
    final catalog = _catalog;
    if (w == null || catalog == null) return false;
    final seq = ++_versionSeq;
    String url;
    if (w.isSeries) {
      try {
        final info = await catalog
            .seriesInfo(copy.id, quality: quality, source: source)
            .timeout(const Duration(seconds: 30));
        final ep = sameEpisode(info, season: w.season, number: w.episode);
        if (ep == null) return seq != _versionSeq;
        url = catalog.episodeUrl(ep);
      } catch (e) {
        vjodLogError('Lecteur IPTV : changement de version', e);
        // Une autre version a été demandée depuis : c'est elle qui compte.
        return seq != _versionSeq;
      }
    } else {
      url = catalog.movieUrl(copy, quality: quality, source: source);
    }
    if (!mounted) return false;
    if (seq != _versionSeq || _leaving || _watchDone) return true;
    _autoSearch = false;
    _holdPlace();
    _triedCopies.add(_playingCopyId);
    _copyId = copy.id;
    _sourceNow = source;
    _quality = quality.isEmpty ? null : quality;
    _urlOverride = url;
    _stall?.cancel();
    _stall = null;
    _forgetDelay();
    setState(() {
      _error = null;
      _loading = true;
      _picked = false;
      _versionNote = note;
      if (w.isSeries) {
        // Celui de l'autre copie, redemandé juste après.
        _nextVisible = false;
        _nextEp = null;
      }
    });
    if (w.isSeries) _nextTimer?.cancel();
    if (w.isSeries) unawaited(_findNext());
    unawaited(_open());
    return true;
  }

  /// Rien n'a marché avec cette version : VJOD en essaie une autre toute
  /// seule (même langue d'abord, puis les langues du profil), sinon affiche
  /// [message].
  void _giveUp(String message, {String detail = ''}) {
    _awaiting = false;
    // Une coupure n'est pas une mauvaise version : la même, ou le message.
    if (_recovering) {
      _failCut(detail: detail);
      return;
    }
    if (_tryOtherVersion(message, detail)) return;
    _failWith(message, detail: detail);
  }

  bool _tryOtherVersion(String message, String detail) {
    if (_autoVersions >= iptvMaxAutoVersions) return false;
    final copies = _versionCopies;
    if (copies.length < 2) return false;
    final current = _playingCopyId;
    final next = nextVersionToTry(
      copies,
      currentId: current,
      tried: _triedCopies,
      preferred: currentProviderLanguages(),
    );
    if (next == null) return false;
    _autoVersions++;
    _triedCopies
      ..add(current)
      ..add(next.id);
    final language = next.tag.isEmpty ? '' : ' (${languageName(next.tag)})';
    vjodLogError('Lecteur IPTV : autre version', '$current → ${next.id}');
    final note = 'Cette version ne répond pas : essai d\'une autre version$language…';
    // Chercher l'épisode peut prendre du temps : l'essai raté est clos, et
    // l'écran le dit tout de suite.
    _noPicture?.cancel();
    _autoSearch = true;
    setState(() {
      _loading = true;
      _versionNote = note;
    });
    unawaited(_playVersion(
      next,
      quality: defaultQuality(next.qualities, MaTvDevice.maxHeight),
      note: note,
    ).then((ok) {
      if (!ok && mounted) _giveUp(message, detail: detail);
    }));
    return true;
  }

  /// « Version » : toutes les langues, qualités et fichiers du titre, comme
  /// « Choisir le fichier » sur la fiche.
  Future<void> _versionMenu() async {
    final catalog = _catalog;
    final copies = _versionCopies;
    if (catalog == null || copies.isEmpty || _versionBusy) return;
    _versionBusy = true;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final search = messenger?.showSnackBar(
      const SnackBar(content: Text('Recherche des versions…'), duration: Duration(seconds: 9)),
    );
    final List<List<MaTvVodSource>> lists;
    try {
      lists = await Future.wait([
        for (final c in copies)
          catalog.sourcesOf(c).timeout(const Duration(seconds: 8)).catchError((Object e) {
            vjodLogError('Lecteur IPTV : fichiers d\'une version', e);
            return const <MaTvVodSource>[];
          }),
      ]);
    } finally {
      _versionBusy = false;
      search?.close();
    }
    // Parti, ou un autre menu ouvert entre-temps.
    if (!mounted || !_inFront || _leaving) return;
    final versions = iptvVersions(
      copies,
      {for (final (i, c) in copies.indexed) c.id: lists[i]},
      preferred: currentProviderLanguages(),
    );
    final copyId = _playingCopyId;
    final quality = _quality ?? Uri.tryParse(_playUrl)?.queryParameters['q'];
    final source = _sourceNow ?? int.tryParse(Uri.tryParse(_playUrl)?.queryParameters['src'] ?? '');
    final playing = versions.where((v) => v.isPlaying(copyId: copyId, quality: quality, source: source)).firstOrNull;
    final picked = await _sheet<IptvVersion>('Version', (ctx) => [
      const ListTile(
        dense: true,
        subtitle: Text('Langue, qualité et fichier. Si une version ne marche pas, VJOD passe tout seul à une autre.'),
      ),
      for (final (i, v) in versions.indexed)
        ListTile(
          autofocus: identical(v, playing) || (playing == null && i == 0),
          leading: Icon(identical(v, playing) ? Icons.check_rounded : Icons.play_arrow_rounded),
          title: Text(v.label),
          subtitle: v.details.isEmpty ? null : Text(v.details),
          onTap: () => Navigator.of(ctx).pop(v),
        ),
    ]);
    if (picked == null || identical(picked, playing) || !mounted) return;
    // Un choix à la main : VJOD peut de nouveau essayer d'autres versions.
    _autoVersions = 0;
    _triedCopies.clear();
    _autoSearch = false;
    _recovering = false;
    _cuts.clear();
    final ok = await _playVersion(
      picked.copy,
      quality: picked.quality,
      source: picked.source,
      note: 'Ouverture de la version choisie…',
    );
    if (!ok && mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Cette version n\'a pas cet épisode.')),
      );
      // Rien d'autre n'est en route : le dire, au lieu de tourner sans fin.
      if (!_picture && _error == null && !(_noPicture?.isActive ?? false) && !(_cutTimer?.isActive ?? false)) {
        _failWith(_badSourceMessage);
      }
    }
  }

  Future<void> _switchEngine(VodEngine next) async {
    final old = _engine;
    _holdPlace();
    setState(() {
      _engine = next;
      _error = null;
      _loading = true;
      _picked = false;
    });
    _listen();
    unawaited(old.dispose());
    await _open();
  }

  /// Once the tracks are known, the profile's language: its audio when the
  /// file has it, else its subtitles over the original sound.
  /// La série de ce qui joue, pour [SeriesChoices]. Vide pour un film.
  List<String> get _seriesKeys => (widget.watch?.isSeries ?? false)
      ? SeriesChoices.keys(name: widget.watch!.name, tmdb: widget.watch!.tmdb)
      : const [];

  static List<Map<String, dynamic>> _streamsOf(List<VodTrack> tracks) => [
    for (final (i, t) in tracks.indexed) {'Index': i, 'Language': t.language, 'Title': t.title},
  ];

  /// La piste qui répond au choix fait pour la série, ici ou sur le serveur.
  static VodTrack? _seriesTrack(List<VodTrack> tracks, SeriesTrackPreference chosen) {
    final i = matchSeriesTrackIndex(streams: _streamsOf(tracks), pref: chosen);
    return i == null || i < 0 ? null : tracks[i];
  }

  static SeriesTrackPreference _choiceOf(List<VodTrack> tracks, VodTrack? track) {
    if (track == null) return SeriesTrackPreference.none;
    final i = tracks.indexWhere((t) => t.id == track.id);
    if (i < 0) return SeriesTrackPreference.empty;
    return createSeriesTrackPreferenceFromStream(streams: _streamsOf(tracks), selectedIndex: i);
  }

  void _pickLanguages() {
    if (_picked) return;
    final audios = _engine.audio;
    if (audios.isEmpty) return;
    _picked = true;
    final wanted = [for (final t in currentProviderLanguages()) ...trackCodesOfTag(t)];
    bool speaks(String lang) => wanted.contains(lang.toLowerCase());
    final profileAudio = audios.where((a) => speaks(a.language)).firstOrNull;
    // Choisies à la main : les mêmes après une réouverture (saut dans un
    // replay, coupure, autre moteur) ou à l'épisode suivant, avant les langues
    // du profil. Le son et les sous-titres se règlent chacun de leur côté :
    // choisir l'un ne fait pas perdre la langue du profil à l'autre.
    final audio =
        sameTrack(audios, _handAudio) ??
        _seriesTrack(audios, SeriesChoices.instance.audio(_seriesKeys)) ??
        profileAudio;
    if (audio != null && audio.id != _engine.audioId) unawaited(_engine.setAudio(audio));
    final subtitles = _engine.subtitles;
    if (_handSubs) {
      final sub = sameTrack(subtitles, _handSub);
      if (_handSub == null ? _engine.subtitleId != null : sub != null && sub.id != _engine.subtitleId) {
        unawaited(_engine.setSubtitle(sub));
      }
      return;
    }
    final chosen = SeriesChoices.instance.subtitles(_seriesKeys);
    if (chosen.isNone) {
      if (_engine.subtitleId != null) unawaited(_engine.setSubtitle(null));
      return;
    }
    if (_webSub != null) return;
    final sub =
        _seriesTrack(subtitles, chosen) ??
        (profileAudio == null ? subtitles.where((s) => speaks(s.language)).firstOrNull : null);
    if (sub != null && sub.id != _engine.subtitleId) unawaited(_engine.setSubtitle(sub));
  }

  /// Phone or tablet: leaving the app keeps the film in a small window.
  PipService? _pip;
  bool _inPip = false;
  final List<StreamSubscription<Object?>> _pipSubs = [];

  void _startPip() {
    if (kIsWeb || !PlatformDetection.isAndroid || PlatformDetection.isTV) return;
    if (!GetIt.instance.isRegistered<PipService>()) return;
    final pip = _pip = GetIt.instance<PipService>();
    unawaited(pip.enableAutoPiP(true, owner: this));
    _pipSubs.add(pip.onPiPChanged.listen((on) {
      if (!mounted) return;
      setState(() {
        _inPip = on;
        if (on) {
          _controls = false;
          _scrubTo = null;
          _dragging = false;
        }
      });
    }));
    _pipSubs.add(pip.onPiPAction.listen((action) {
      if (action == 'playPause') _playPause();
    }));
  }

  @override
  void dispose() {
    _trouble.close();
    unawaited(VjodBackgroundPlayback.stop(this));
    for (final s in _pipSubs) {
      unawaited(s.cancel());
    }
    final pip = _pip;
    if (pip != null) unawaited(pip.enableAutoPiP(false, owner: this));
    _finishWatch();
    _away.detach();
    _hideTimer?.cancel();
    _restTimer?.cancel();
    _reportFocus.dispose();
    _retryFocus.dispose();
    _voteTimer?.cancel();
    _adTimer?.cancel();
    _adRetry?.cancel();
    _nextTimer?.cancel();
    _sleepTimer?.cancel();
    SecondScreen.instance.detach(this);
    RemotePlayYield.detach(this);
    _nextFocus.dispose();
    _nextCard.dispose();
    GetIt.instance<ScreensaverController>().releasePlayback(this);
    unawaited(_engine.dispose());
    _focus.dispose();
    _playFocus.dispose();
    _barFocus.dispose();
    _scrubTimer?.cancel();
    super.dispose();
  }

  /// Cet écran est devant : ni menu ni fenêtre par-dessus.
  bool get _inFront => !_sheetOpen && (ModalRoute.of(context)?.isCurrent ?? true);

  void _hideControls() {
    if (!mounted) return;
    // Un menu est ouvert : lui reprendre la télécommande le rendrait inutilisable.
    if (!_inFront || _dragging) {
      _hideTimer = Timer(const Duration(seconds: 6), _hideControls);
      return;
    }
    setState(() => _controls = false);
    (_error != null ? _retryFocus : (_nextShown ? _nextFocus : _focus)).requestFocus();
  }

  void _showControls() {
    final wasHidden = !_controls;
    setState(() => _controls = true);
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 6), _hideControls);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Only on showing them: a button or the bar already chosen keeps the focus.
      if (mounted && _controls && wasHidden && _error == null && _inFront && !_playFocus.hasFocus) _playFocus.requestFocus();
    });
  }

  void _seekBy(int seconds) {
    final to = _pos + Duration(seconds: seconds);
    final target = to < Duration.zero ? Duration.zero : (_dur > Duration.zero && to > _dur ? _dur : to);
    _seekTo(target);
    _learnIntro(target);
    _showControls();
  }

  /// Back to the start of a film that picked up where it was left.
  void _restart() {
    setState(() => _resumedFrom = _offer = null);
    _seekTo(Duration.zero);
    _showControls();
  }

  String? get _voteKey {
    final w = widget.watch;
    if (w == null || w.kind != 'movie') return null;
    return w.tmdb.isEmpty ? 'iptv:movie:${w.id}' : 'movie:${w.tmdb}';
  }

  /// In a film's last minutes, once: « J'ai aimé / Bof », like the library
  /// player, when personalization is on and the film has no vote yet.
  void _checkVote() {
    if (_voteAsked || _voteVisible || !_engine.durationKnown || _dur < const Duration(minutes: 40)) return;
    final key = _voteKey;
    if (key == null) return;
    final remaining = _dur - _pos;
    if (_pos < _dur * 0.95 || remaining > const Duration(minutes: 8)) return;
    _voteAsked = true;
    final getIt = GetIt.instance;
    if (!getIt.isRegistered<SeerrPreferences>()) return;
    final prefs = getIt<SeerrPreferences>();
    if (!prefs.vjodPersonalize) return;
    if (VjodVotes.decode(prefs.vjodVotesJson).voteFor(key) != null) return;
    if (!mounted) return;
    setState(() => _voteVisible = true);
    _voteTimer = Timer(const Duration(seconds: 20), () {
      if (mounted) setState(() => _voteVisible = false);
    });
  }

  Future<void> _vote(bool liked) async {
    _voteTimer?.cancel();
    if (mounted) setState(() => _voteVisible = false);
    final key = _voteKey;
    final w = widget.watch;
    if (key == null || w == null) return;
    final tmdb = int.tryParse(w.tmdb);
    final genres = tmdb == null ? <TasteGenre>{} : (await IptvLearning.facts('movie', tmdb)).genres;
    final prefs = GetIt.instance<SeerrPreferences>();
    final votes = VjodVotes.decode(prefs.vjodVotesJson).record(
      VjodVote(key: key, title: w.name, genres: genres, liked: liked, at: DateTime.now()),
    );
    await prefs.setVjodVotesJson(votes.encode());
  }

  Widget _votePrompt() {
    Widget pill(String label, IconData icon, bool liked) => Material(
      color: Colors.white.withValues(alpha: liked ? 0.95 : 0.16),
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        canRequestFocus: false,
        onTap: () => unawaited(_vote(liked)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: liked ? Colors.black : Colors.white),
              const SizedBox(width: 6),
              Text(label,
                  style: TextStyle(
                    color: liked ? Colors.black : Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  )),
            ],
          ),
        ),
      ),
    );
    return Positioned(
      top: MediaQuery.paddingOf(context).top + 24,
      right: 24,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        decoration: BoxDecoration(color: const Color(0xE60B0B0D), borderRadius: BorderRadius.circular(14)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Alors, ce film ?',
                style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            // On a remote the answers stack the way the arrows point.
            pill('▲  J\'ai aimé', Icons.thumb_up_alt_rounded, true),
            const SizedBox(height: 8),
            pill('▼  Bof', Icons.thumb_down_alt_rounded, false),
          ],
        ),
      ),
    );
  }

  Widget _nextPrompt() {
    final ep = _nextEp!;
    return Positioned(
      right: 24,
      bottom: 120,
      child: Focus(
        focusNode: _nextCard,
        child: Container(
          padding: const EdgeInsets.fromLTRB(18, 14, 14, 14),
          decoration: BoxDecoration(color: const Color(0xE60B0B0D), borderRadius: BorderRadius.circular(14)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Épisode suivant : S${ep.season} É${ep.number}',
                  style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
              if (ep.title.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(ep.title, style: const TextStyle(color: Colors.white70, fontSize: 14)),
                ),
              const SizedBox(height: 12),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FilledButton.icon(
                    focusNode: _nextFocus,
                    onPressed: _goNext,
                    icon: const Icon(Icons.skip_next_rounded),
                    label: Text(_nextAuto ? 'Lire ($_nextCount s)' : 'Lire'),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.tonal(onPressed: _dismissNext, child: const Text('Annuler')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  KeyEventResult _onBarKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) {
      _scrubHeld = 0;
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key.isSelectKey && _scrubTo != null) {
      _commitScrub();
      return KeyEventResult.handled;
    }
    if (!key.isLeftKey && !key.isRightKey) return KeyEventResult.ignored;
    if (_dur == Duration.zero) return KeyEventResult.handled;
    _scrubHeld = event is KeyRepeatEvent ? _scrubHeld + 1 : 0;
    final step = _scrubHeld > 20 ? 120 : (_scrubHeld > 8 ? 60 : (_scrubHeld > 2 ? 30 : 10));
    var to = (_scrubTo ?? _pos) + Duration(seconds: key.isLeftKey ? -step : step);
    if (to < Duration.zero) to = Duration.zero;
    if (to > _dur) to = _dur;
    setState(() => _scrubTo = to);
    _showControls();
    _scrubTimer?.cancel();
    _scrubTimer = Timer(const Duration(milliseconds: 800), _commitScrub);
    return KeyEventResult.handled;
  }

  void _commitScrub() {
    _scrubTimer?.cancel();
    _scrubTimer = null;
    final to = _scrubTo;
    if (to == null) return;
    _seekTo(to);
    if (mounted) setState(() => _scrubTo = null);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (!event.isActionable) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key.isBackKey) {
      if (_nextVisible) {
        _dismissNext();
      } else if (_controls) {
        setState(() => _controls = false);
        _focus.requestFocus();
      } else {
        Navigator.of(context).maybePop();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaPlayPause || key == LogicalKeyboardKey.mediaPlay ||
        key == LogicalKeyboardKey.mediaPause) {
      if (key == LogicalKeyboardKey.mediaPlayPause) {
        _playPause();
      } else {
        _setPlaying(key == LogicalKeyboardKey.mediaPlay);
      }
      _showControls();
      return KeyEventResult.handled;
    }
    // La carte « Épisode suivant » : les flèches y passent d'un bouton à
    // l'autre, OK appuie dessus.
    if (_nextShown && !_controls &&
        (key.isLeftKey || key.isRightKey || key.isUpKey || key.isDownKey || key.isSelectKey)) {
      if (_nextCard.hasFocus) return KeyEventResult.ignored;
      _nextFocus.requestFocus();
      return KeyEventResult.handled;
    }
    if (_adPillVisible && !_controls && key.isUpKey) {
      _adAction();
      return KeyEventResult.handled;
    }
    if (_voteVisible && !_controls && (key.isUpKey || key.isDownKey)) {
      unawaited(_vote(key.isUpKey));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaRewind) {
      _seekBy(-30);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaFastForward) {
      _seekBy(30);
      return KeyEventResult.handled;
    }
    // With the controls up, the arrows move between them; on an error, between
    // « Réessayer » and the other buttons.
    if (_controls || _error != null) return KeyEventResult.ignored;
    if (key.isLeftKey) {
      _seekBy(-10);
      return KeyEventResult.handled;
    }
    if (key.isRightKey) {
      _seekBy(30);
      return KeyEventResult.handled;
    }
    if (key.isSelectKey || key.isUpKey || key.isDownKey || key.isContextMenuKey) {
      _showControls();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  bool _sheetOpen = false;

  Future<T?> _sheet<T>(String title, List<Widget> Function(BuildContext) tiles) async {
    _sheetOpen = true;
    _hideTimer?.cancel();
    final r = await showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.8),
          child: ListView(
            shrinkWrap: true,
            children: [
              ListTile(title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700))),
              ...tiles(ctx),
            ],
          ),
        ),
      ),
    );
    _sheetOpen = false;
    if (mounted) {
      _showControls();
      if (_error != null) {
        _retryFocus.requestFocus();
      } else if (_nextShown) {
        _nextFocus.requestFocus();
      }
    }
    return r;
  }

  Future<void> _speedMenu() async {
    await _sheet<void>('Vitesse', (ctx) => [
      for (final v in vjodSpeeds)
        ListTile(
          autofocus: v == _speed,
          leading: Icon(v == _speed ? Icons.check_rounded : Icons.speed_rounded),
          title: Text(speedLabel(v)),
          onTap: () {
            Navigator.of(ctx).pop();
            setState(() => _speed = v);
            SeriesChoices.instance.rememberSpeed(_seriesKeys, v);
            unawaited(_engine.setSpeed(v));
          },
        ),
    ]);
  }

  void _nextZoom() {
    setState(() => _zoom = _zoom.next);
    unawaited(_engine.setZoom(_zoom));
  }

  /// VJOD 5.80 : ce que le téléphone en 2e écran montre du titre.
  SecondScreenNow? _secondScreenNow() {
    if (!mounted) return null;
    final w = widget.watch;
    final series = w != null && w.isSeries;
    return SecondScreenNow(
      key: widget.url,
      title: series && w.name.isNotEmpty ? w.name : widget.title,
      subtitle: !series
          ? ''
          : [
              if (w.season > 0) 'Saison ${w.season}',
              if (w.episode > 0) 'Épisode ${w.episode}',
              if (w.epName.isNotEmpty) w.epName,
            ].join(' · '),
      image: w?.poster ?? '',
      position: _pos,
      duration: _dur,
      playing: _playing && !_buffering,
      speed: _speed,
    );
  }

  /// La distribution vient de la fiche du titre (Seerr) ; un replay ou un
  /// enregistrement n'en a pas.
  Future<SecondScreenDetails> _secondScreenDetails() async {
    final w = widget.watch;
    final id = int.tryParse(w?.tmdb ?? '');
    if (w == null || w.isReplay || id == null || id <= 0) return const SecondScreenDetails();
    final repo = await GetIt.instance.getAsync<SeerrRepository>();
    final (credits, text, poster) = w.isSeries
        ? await repo.getTvDetails(id).then((d) => (d.credits, d.overview, d.posterPath))
        : await repo.getMovieDetails(id).then((d) => (d.credits, d.overview, d.posterPath));
    String picture(String? path) => path == null || path.isEmpty ? '' : 'https://image.tmdb.org/t/p/w342$path';
    return SecondScreenDetails(
      text: text ?? '',
      image: picture(poster),
      people: [
        for (final p in (credits?.cast ?? const []).take(30))
          SecondScreenPerson(name: p.name, role: p.character ?? '', image: picture(p.profilePath)),
      ],
    );
  }

  Future<Soundtrack?> _secondScreenMusic() async {
    final w = widget.watch;
    final id = int.tryParse(w?.tmdb ?? '');
    if (w == null || w.isReplay || id == null || id <= 0) return null;
    final repo = await GetIt.instance.getAsync<SeerrRepository>();
    final (titles, date) = w.isSeries
        ? await repo.getTvDetails(id).then((d) => ([d.name ?? '', d.originalName ?? ''], d.firstAirDate))
        : await repo.getMovieDetails(id).then((d) => ([d.title, d.originalTitle ?? ''], d.releaseDate));
    return Soundtracks().find(
      titles: titles,
      year: DateTime.tryParse(date ?? '')?.year,
      series: w.isSeries,
      season: w.season > 0 ? w.season : null,
    );
  }

  /// Un appui passe à l'étape suivante : 30 min, 1 h, 1 h 30, fin de
  /// l'épisode, puis plus de minuterie.
  void _nextSleep() {
    final step = nextVideoSleepStep(_sleepStep);
    setState(() {
      _sleepStep = step;
      _sleepEnd = step > 0 ? DateTime.now().add(Duration(minutes: step)) : null;
      // « Arrêt à la fin de l'épisode » choisi pendant le décompte.
      if (step == -1 && _nextVisible) {
        _nextTimer?.cancel();
        _nextVisible = false;
      }
    });
    _runSleep();
  }

  void _runSleep() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    final end = _sleepEnd;
    if (end == null) return;
    final left = end.difference(DateTime.now());
    _sleepTimer = Timer(left.isNegative ? Duration.zero : left, _sleepNow);
  }

  /// « Arrêt à la fin de l'épisode » suit la lecture elle-même : pauses,
  /// sauts, attentes et vitesse ne la décalent pas.
  void _checkSleep() {
    if (_sleepStep != -1 || !_engine.durationKnown || _dur <= Duration.zero) return;
    if (_dur - _pos <= const Duration(seconds: 1)) _sleepNow();
  }

  void _sleepNow() {
    if (!mounted || _leaving) return;
    // Pas d'épisode suivant lancé tout seul après la minuterie.
    _nextTimer?.cancel();
    if (_sleepStep == -1) _nextDismissed = true;
    _paused = true;
    // Rien à l'image encore (démarrage, réouverture) : la pause vient avec.
    if (_picture) {
      // Même si le moteur se dit arrêté : il remplit peut-être sa réserve.
      unawaited(_engine.pause());
    } else {
      _pauseOnPicture = true;
    }
    setState(() {
      _nextAuto = false;
      _sleepStep = 0;
      _sleepEnd = null;
    });
    _showControls();
    _tellPlaying();
    // La télé peut se mettre en veille.
    GetIt.instance<ScreensaverController>().releasePlayback(this);
  }

  /// Lecture / Pause, d'où qu'elle vienne.
  void _playPause() {
    if (_error != null) {
      _retry();
      return;
    }
    if (!_picture) {
      // L'image n'est pas encore là : elle arrivera en pause, ou pas.
      _paused = _pauseOnPicture = !_paused;
      _tellPlaying();
      return;
    }
    _paused = _playing;
    _rested = false;
    if (!_paused) GetIt.instance<ScreensaverController>().holdPlayback(this);
    unawaited(_engine.playOrPause());
    _tellPlaying();
  }

  /// Touches « Lecture » et « Pause » séparées, écouteurs débranchés, film
  /// parti sur la Chromecast : l'état demandé, jamais l'inverse.
  void _setPlaying(bool on) {
    if (_error != null) {
      if (on) _retry();
      return;
    }
    if (!_picture) {
      _paused = _pauseOnPicture = !on;
      _tellPlaying();
      return;
    }
    if (on && _playing && !_paused) return;
    _paused = !on;
    _rested = false;
    if (on) GetIt.instance<ScreensaverController>().holdPlayback(this);
    unawaited(on ? _engine.play() : _engine.pause());
    _tellPlaying();
  }

  /// L'image est revenue toute seule après un message : la télé reste allumée
  /// et le téléphone éveillé, comme avant.
  void _holdAgain() {
    if (!_paused) GetIt.instance<ScreensaverController>().holdPlayback(this);
    _tellPlaying();
  }

  /// Dit au téléphone si le film joue : en pause depuis quelques secondes, le
  /// processeur et le Wi-Fi peuvent dormir. Une attente du réseau n'est pas
  /// une pause.
  void _tellPlaying() {
    final on = _error == null && !_paused && !_away.isAway && (_playing || _buffering || _loading || !_picture);
    if (on) {
      _restTimer?.cancel();
      _restTimer = null;
      unawaited(VjodBackgroundPlayback.update(this, playing: true));
      return;
    }
    _restTimer ??= Timer(const Duration(seconds: 3), () {
      _restTimer = null;
      unawaited(VjodBackgroundPlayback.update(this, playing: false));
    });
  }

  /// « Réessayer » : on repart de là où l'image s'était arrêtée.
  void _retry() {
    _holdPlace();
    _exoRetried = false;
    _autoVersions = 0;
    _triedCopies.clear();
    _cuts.clear();
    _recovering = false;
    _stoppedAt = null;
    _paused = false;
    GetIt.instance<ScreensaverController>().holdPlayback(this);
    setState(() {
      _error = null;
      _loading = true;
      _versionNote = null;
    });
    _focus.requestFocus();
    unawaited(_open());
  }

  /// L'image jouait et le flux s'est arrêté : rouvrir au même endroit, trois
  /// fois en dix minutes, puis le dire.
  void _onCut() {
    if (!mounted || _leaving || _watchDone || _error != null || _away.isAway) return;
    if (_cutTimer?.isActive ?? false) return;
    _holdPlace();
    _picture = false;
    final now = DateTime.now();
    _cuts.removeWhere((t) => now.difference(t) > IptvExoPolicy.cutsWithin);
    final exo = _engine;
    final trouble = exo is ExoVodEngine ? exo.lastTrouble : ExoTrouble.source;
    final step = IptvExoPolicy.onCut(trouble, onExo: exo is ExoVodEngine, cuts: _cuts.length);
    vjodLogError('Lecteur IPTV : coupure', '${_engine.name}, ${trouble.name} → ${step.name}');
    if (step == IptvStep.giveUp) {
      _failCut();
      return;
    }
    _recovering = true;
    final wait = IptvExoPolicy.cutWait(_cuts.length);
    _cuts.add(now);
    setState(() => _loading = true);
    _cutTimer = Timer(wait, () {
      if (!mounted) return;
      if (step == IptvStep.toMpv) {
        unawaited(_switchEngine(MpvVodEngine()));
      } else {
        _exoRetried = false;
        unawaited(_open());
      }
    });
  }

  /// L'image joue sans son : le même fichier rouvre au même endroit, préparé
  /// par Ma TV.
  void _onSilentFile() {
    if (!mounted || _leaving || _watchDone || _error != null || _away.isAway) return;
    // Une autre ouverture arrive déjà ; elle passera par Ma TV.
    if (_cutTimer?.isActive ?? false) return;
    _holdPlace();
    vjodLogError('Lecteur IPTV : son', '${_engine.name} : fichier lu sans son → Ma TV');
    setState(() {
      _loading = true;
      _versionNote = webSilentFileNote;
    });
    unawaited(_open());
  }

  void _failCut({String detail = ''}) {
    _recovering = false;
    _failWith(
      'La lecture s\'est coupée et ne repart pas. Vérifie ta connexion, puis appuie sur « Réessayer ».',
      detail: detail,
    );
  }

  /// Le flux est arrivé au bout.
  void _onCompleted() {
    if (_leaving || _watchDone || _error != null || _away.isAway) return;
    if (_recGoing) {
      if (_picture || _catchingUp) unawaited(_followRecording());
      return;
    }
    if (!_picture) return;
    // Un replay plus court que le guide : rouvert, il s'arrête au même endroit.
    final before = _stoppedAt;
    _stoppedAt = _pos;
    final sameStop = _cu != null && before != null && (_pos - before).abs() < const Duration(minutes: 1);
    if (_engine.durationKnown && !sameStop && !stoppedAtTheEnd(_pos, _dur)) {
      _trouble.interrupted();
      _onCut();
      return;
    }
    if (_sleepStep == -1) {
      _sleepNow();
      return;
    }
    // La carte « Épisode suivant » sans décompte attend une réponse.
    if (_nextVisible && !_nextAuto) {
      GetIt.instance<ScreensaverController>().releasePlayback(this);
      return;
    }
    // Arrêté par la minuterie sur les dernières secondes : on ne ferme pas.
    if (_paused) return;
    if (_nextVisible || (_nextEp != null && !_nextDismissed && _nextSettings.show && _nextSettings.auto)) {
      _goNext();
      if (_leaving) return;
    }
    _closePlayer();
  }

  /// Le bout d'un enregistrement encore en cours : la suite arrive, on rouvre
  /// au même endroit, au plus toutes les trente secondes.
  Future<void> _followRecording() async {
    if (_catchingUp && (_cutTimer?.isActive ?? false)) return;
    _holdPlace();
    _picture = false;
    _catchingUp = true;
    final last = _caughtUpAt;
    final now = DateTime.now();
    var wait = last == null ? Duration.zero : const Duration(seconds: 30) - now.difference(last);
    if (wait.isNegative) wait = Duration.zero;
    setState(() {
      _loading = true;
      _versionNote = last == null ? null : 'Tu as rattrapé l\'enregistrement : la suite arrive…';
    });
    _noPicture?.cancel();
    _cutTimer?.cancel();
    _cutTimer = Timer(wait, () async {
      _caughtUpAt = DateTime.now();
      // Fini entre-temps : cette ouverture-ci montre la suite, puis la fin.
      final id = recordingIdOfUrl(widget.url);
      final all = await _recordings();
      final rec = all?.items.where((r) => r.id == id).firstOrNull;
      if (!mounted || _watchDone) return;
      if (all != null) _recGoing = rec?.recording ?? false;
      unawaited(_open());
    });
  }

  void _closeMenus() {
    final mine = ModalRoute.of(context);
    if (mine != null && !mine.isCurrent) Navigator.of(context).popUntil((r) => r == mine || r.isFirst);
  }

  /// Ferme le lecteur, même avec un menu ouvert par-dessus.
  void _closePlayer({bool stopped = false}) {
    if (!mounted || _leaving) return;
    _leaving = true;
    GetIt.instance<ScreensaverController>().releasePlayback(this);
    _closeMenus();
    final nav = Navigator.of(context);
    final mine = ModalRoute.of(context);
    unawaited(nav.maybePop().then((_) {
      // Rien derrière (ouvert directement) : l'écran reste, et répond encore.
      if (mounted && (mine?.isCurrent ?? false)) {
        _leaving = false;
        if (stopped) setState(() => _error = 'Lecture arrêtée.');
      }
    }));
  }

  /// Appli réduite, bouton Accueil, veille : Android reprend le lecteur.
  void _onAway() {
    if (_error != null || _leaving || _watchDone) return;
    _holdPlace();
    _picture = false;
    _savePlace();
    _awayAt = DateTime.now();
    ++_openSeq;
    _noPicture?.cancel();
    _stall?.cancel();
    _stall = null;
    _cutTimer?.cancel();
    _nextTimer?.cancel();
    unawaited(_engine.stop().catchError((Object e) => vjodLogError('Lecteur IPTV : arrêt', e)));
    _tellPlaying();
  }

  void _onBack() {
    final since = _awayAt;
    _awayAt = null;
    if (!mounted || _leaving || _watchDone) return;
    if (since == null) {
      // « Réessayer » demandé depuis la notification, appli réduite.
      if (_error == null && !_picture) unawaited(_open());
      return;
    }
    // Un film ne repart pas tout seul quand la télé se rallume longtemps
    // après, ni sur un téléphone où il s'était mis en pause en partant.
    final long = DateTime.now().difference(since) > const Duration(minutes: 10);
    _paused = _paused || long || !PlatformDetection.isTV;
    setState(() {
      _loading = true;
      _nextVisible = false;
    });
    unawaited(_open());
  }

  /// Les pistes choisies à la main.
  VodTrack? _handAudio;
  VodTrack? _handSub;
  bool _handSubs = false;
  bool _opened = false;

  void _chooseSubtitle(VodTrack? track) {
    _handSubs = true;
    _handSub = track;
    if (track != null && track.id != _engine.subtitleId && _subDelay != 0) _setDelay(0);
    SeriesChoices.instance.rememberSubtitles(_seriesKeys, _choiceOf(_engine.subtitles, track));
    unawaited(_engine.setSubtitle(track));
  }

  Future<void> _infoSheet(String audioName, String subName) async {
    final lines = playerInfoLines(
      title: widget.title,
      engine: _engine.name,
      height: _engine.videoHeight,
      audio: audioName,
      subtitles: _engine.subtitleId == null && _webSub == null ? '' : subName,
      position: _pos,
      duration: _dur,
      speed: _speed,
      now: DateTime.now(),
    );
    await _sheet<void>('Infos', (ctx) => [
      for (final (i, (k, v)) in lines.indexed)
        ListTile(autofocus: i == 0, dense: true, title: Text(k), trailing: Text(v)),
    ]);
  }

  String _trackName(VodTrack t, String fallback) {
    final n = trackLanguageName(t.language, t.title);
    return n.isEmpty ? fallback : n;
  }

  Future<void> _audioMenu() async {
    final audios = _engine.audio;
    final current = _engine.audioId;
    await _sheet<void>('Langue audio', (ctx) => [
      if (audios.isEmpty) const ListTile(title: Text('Une seule piste audio dans ce fichier')),
      for (final (i, a) in audios.indexed)
        ListTile(
          autofocus: a.id == current || (i == 0 && current == null),
          leading: Icon(a.id == current ? Icons.check_rounded : Icons.volume_up_rounded),
          title: Text(_trackName(a, 'Piste ${i + 1}')),
          onTap: () {
            _handAudio = a;
            SeriesChoices.instance.rememberAudio(_seriesKeys, _choiceOf(audios, a));
            unawaited(_engine.setAudio(a));
            Navigator.of(ctx).pop();
          },
        ),
    ]);
  }

  /// Un film ou un épisode, pas un replay ni un enregistrement du direct.
  bool get _canFetchSubs => widget.watch != null && !widget.watch!.isReplay && _cu == null;

  /// La position entre deux nouvelles du moteur, pour un texte à l'heure.
  Duration _subPosition() {
    if (!_playing || _buffering || _loading) return _pos;
    final ms = DateTime.now().difference(_posAt).inMilliseconds.clamp(0, 1000);
    return _pos + Duration(milliseconds: (ms * _speed).round());
  }

  /// Demande à Ma TV un sous-titre en [lang] pour ce titre, et l'affiche.
  /// [quiet] : l'épisode suivant d'une série, sans message s'il n'y en a pas.
  Future<void> _fetchSubs(String lang, {int pick = 0, bool quiet = false}) async {
    final w = widget.watch;
    if (w == null) return;
    final seq = ++_webSubSeq;
    final messenger = ScaffoldMessenger.maybeOf(context);
    void say(String text) {
      if (quiet) return;
      messenger?.hideCurrentSnackBar();
      messenger?.showSnackBar(SnackBar(content: Text(text)));
    }

    if (!quiet) _lastSubLang = lang;
    setState(() => _webSubLoading = lang);
    say('Recherche des sous-titres en ${iptvSubtitleLanguageName(lang).toLowerCase()}…');
    try {
      final sub = await (ProviderPlayerScreen.subtitlesForTest ?? IptvSubtitles()).fetch(w, lang, pick: pick, duration: _dur);
      if (!mounted || seq != _webSubSeq) return;
      // Le décalage trouvé pour un autre sous-titre ne vaut rien pour celui-ci.
      if (_subDelay != 0) _setDelay(0);
      setState(() {
        _webSub = sub;
        _webSubLoading = null;
      });
      if (w.isSeries) _seriesSubLang[w.id] = lang;
      // Sur le serveur, l'épisode suivant a peut-être cette langue.
      if (!quiet) {
        SeriesChoices.instance.rememberSubtitles(_seriesKeys, SeriesTrackPreference(language: lang, forced: false));
      }
      if (_engine.subtitleId != null) unawaited(_engine.setSubtitle(null));
      say('Sous-titres : ${iptvSubtitleLanguageName(lang)}. Mal calés ? Menu Sous-titres, « Caler les sous-titres ».');
    } on IptvSubtitleProblem catch (e) {
      if (!mounted || seq != _webSubSeq) return;
      setState(() => _webSubLoading = null);
      say(e.message);
      MaTvReports.instance.subtitles(
        'Sous-titres introuvables (${iptvSubtitleLanguageName(lang).toLowerCase()}) : ${e.message}',
        where: 'iptv',
        title: widget.title,
        player: _playerName,
      );
    }
  }

  /// Retour aux sous-titres du fichier, ou à aucun.
  void _dropWebSub() {
    _webSubSeq++;
    _seriesSubLang.remove(widget.watch?.id);
    if (_webSub != null) _subDelay = 0;
    setState(() {
      _webSub = null;
      _webSubLoading = null;
    });
  }

  Widget _webSubLayer({bool controls = false}) => VjodSubtitleLayer(
    cues: _webSub!.cues,
    position: _subPosition,
    delay: _subDelay,
    scale: _subScale,
    raised: _subRaised,
    clearance: controls ? 190 : 0,
  );

  List<Widget> _webSubTiles(BuildContext ctx) {
    final on = _webSub;
    return [
      const Divider(),
      const ListTile(dense: true, subtitle: Text('Télécharger pour ce titre')),
      for (final (code, name) in iptvSubtitleLanguages)
        ListTile(
          autofocus: on?.lang == code,
          leading: Icon(on?.lang == code ? Icons.check_rounded : Icons.download_rounded),
          title: Text(name),
          subtitle: _webSubLoading == code ? const Text('Recherche en cours…') : null,
          onTap: () {
            Navigator.of(ctx).pop();
            if (on?.lang != code && _webSubLoading != code) unawaited(_fetchSubs(code));
          },
        ),
      if (on != null && on.more)
        ListTile(
          leading: const Icon(Icons.refresh_rounded),
          title: const Text('Essayer un autre sous-titre'),
          subtitle: const Text('Si celui-ci n\'est pas calé sur l\'image'),
          onTap: () {
            Navigator.of(ctx).pop();
            unawaited(_fetchSubs(on.lang, pick: on.pick + 1));
          },
        ),
    ];
  }

  /// La barre qui cale les sous-titres, l'image restant visible. Ceux que Ma TV
  /// a téléchargés se calent aussi sur une réplique ; ceux du fichier, non :
  /// le lecteur ne donne pas leur texte.
  Future<void> _syncSubs() async {
    if (!mounted) return;
    _sheetOpen = true;
    _syncing = true;
    _hideTimer?.cancel();
    final web = _webSub;
    final limited = _engine is ExoVodEngine && web == null;
    await showSubtitleDelayBar(
      context,
      initialDelay: _subDelay,
      minDelay: limited ? -embeddedSubtitleDelayLimitSeconds : null,
      maxDelay: limited ? embeddedSubtitleDelayLimitSeconds : null,
      lines: web == null ? null : SubtitleLineSource(load: () async => web.cues, position: _subPosition),
      onDelayChanged: (d) {
        if (mounted) _setDelay(d);
      },
    );
    _syncing = false;
    _sheetOpen = false;
    if (!mounted) return;
    _showControls();
    if (_error != null) {
      _retryFocus.requestFocus();
    } else if (_nextShown) {
      _nextFocus.requestFocus();
    }
  }

  /// La langue demandée en dernier : c'est elle que Ma TV cherche d'avance.
  static String _lastSubLang = 'fr';

  Future<void> _subsMenu() async {
    if (_canFetchSubs && _webSub == null && _webSubLoading == null) {
      unawaited((ProviderPlayerScreen.subtitlesForTest ?? IptvSubtitles()).warm(widget.watch!, _lastSubLang));
    }
    final subs = _engine.subtitles;
    final current = _engine.subtitleId;
    final sync = await _sheet<bool>('Sous-titres', (ctx) => [
      ListTile(
        autofocus: current == null && _webSub == null,
        leading: Icon(current == null && _webSub == null ? Icons.check_rounded : Icons.subtitles_off_rounded),
        title: const Text('Désactivés'),
        onTap: () {
          _dropWebSub();
          _chooseSubtitle(null);
          Navigator.of(ctx).pop();
        },
      ),
      // En haut : mal calés, c'est la première chose qu'on cherche.
      if (current != null || _webSub != null)
        ListTile(
          leading: const Icon(Icons.timer_outlined),
          title: const Text('Caler les sous-titres'),
          subtitle: Text('Décalage : ${formatSubtitleDelay(_subDelay, AppLocalizations.of(context))}'),
          onTap: () {
            Navigator.of(ctx).pop(true);
          },
        ),
      if (subs.isEmpty) const ListTile(title: Text('Aucun sous-titre dans ce fichier')),
      for (final (i, s) in subs.indexed)
        ListTile(
          autofocus: s.id == current,
          leading: Icon(s.id == current ? Icons.check_rounded : Icons.subtitles_rounded),
          title: Text(_trackName(s, 'Sous-titres ${i + 1}')),
          onTap: () {
            _dropWebSub();
            _chooseSubtitle(s);
            Navigator.of(ctx).pop();
          },
        ),
      if (_canFetchSubs) ..._webSubTiles(ctx),
      const Divider(),
      ListTile(
        leading: const Icon(Icons.format_size_rounded),
        title: const Text('Taille'),
        subtitle: Text(_subSizes.firstWhere((x) => x.$2 == _subScale, orElse: () => _subSizes[1]).$1),
        onTap: () {
          final i = _subSizes.indexWhere((x) => x.$2 == _subScale);
          setState(() => _subScale = _subSizes[(i + 1) % _subSizes.length].$2);
          unawaited(_engine.styleSubtitles(scale: _subScale, raised: _subRaised));
          Navigator.of(ctx).pop();
          unawaited(_subsMenu());
        },
      ),
      ListTile(
        leading: const Icon(Icons.vertical_align_top_rounded),
        title: const Text('Position'),
        subtitle: Text(_subRaised ? 'Plus haut' : 'En bas'),
        onTap: () {
          setState(() => _subRaised = !_subRaised);
          unawaited(_engine.styleSubtitles(scale: _subScale, raised: _subRaised));
          Navigator.of(ctx).pop();
          unawaited(_subsMenu());
        },
      ),
      if (TvEngineChoice.exoAvailable) ...[
        const Divider(),
        ListTile(
          leading: const Icon(Icons.play_circle_outline_rounded),
          title: Text('Lecteur : ${_engine.name}'),
          subtitle: Text(_engine is ExoVodEngine
              ? 'Passer sur mpv (ancien lecteur) si l\'image ou les sous-titres posent problème'
              : 'Repasser sur ExoPlayer'),
          onTap: () {
            Navigator.of(ctx).pop();
            _exoRetried = true;
            unawaited(_switchEngine(_engine is ExoVodEngine ? MpvVodEngine() : ExoVodEngine()));
          },
        ),
      ],
    ]);
    // Après la fermeture du menu, qui rend la main aux boutons du lecteur.
    if (sync == true) await _syncSubs();
  }

  /// La barre qui cale les sous-titres est ouverte.
  bool _syncing = false;

  /// Un autre fichier vidéo va s'ouvrir : il peut commencer plus tôt ou plus
  /// tard, et le calage fait sur l'ancien ne vaut plus. Le sous-titre
  /// téléchargé, lui, reste. Le moteur apprend le décalage à la première image.
  void _forgetDelay() {
    if (_subDelay == 0 || _delayHolds) return;
    // La barre ouverte remettrait l'ancien décalage à l'appui suivant.
    if (_syncing) _closeMenus();
    setState(() => _subDelay = 0);
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(
        content: Text('Autre version : le décalage des sous-titres repart de zéro. Mal calés ? Menu Sous-titres.'),
      ));
  }

  void _setDelay(double seconds) {
    setState(() => _subDelay = seconds);
    // Un sous-titre téléchargé est dessiné par VJOD, qui le décale lui-même :
    // le dire au moteur lui ferait rouvrir le film pour rien.
    if (_webSub == null) unawaited(_engine.setSubtitleDelay(seconds));
  }

  static String _fmt(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  /// Sends the film to a Chromecast; the phone pauses once it plays there.
  Future<void> _cast() => showIptvCastSheet(
    context,
    // La version qui joue, pas celle du départ.
    playUrl: _urlOverride ?? widget.url,
    title: widget.title,
    position: _pos,
    onStarted: () {
      if (mounted) _setPlaying(false);
    },
  );

  Widget _button(IconData icon, String label, VoidCallback onTap, {FocusNode? focusNode}) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 6),
    child: FilledButton.tonalIcon(
      focusNode: focusNode,
      onPressed: () {
        onTap();
        _showControls();
      },
      icon: Icon(icon),
      label: Text(label),
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (_inPip) {
      return ColoredBox(
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            KeyedSubtree(key: GlobalObjectKey(_engine), child: _engine.view(scale: _subScale, raised: _subRaised)),
            if (_webSub != null) _webSubLayer(),
          ],
        ),
      );
    }
    final audio = _engine.audio.where((a) => a.id == _engine.audioId).firstOrNull;
    final audioName = audio == null ? '' : trackLanguageName(audio.language, null);
    final sub = _engine.subtitles.where((s) => s.id == _engine.subtitleId).firstOrNull;
    final webSub = _webSub;
    final subName = webSub != null
        ? iptvSubtitleLanguageName(webSub.lang)
        : (sub == null ? 'Désactivés' : _trackName(sub, 'activés'));
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: MouseRegion(
          onHover: (_) {
            if (_bigScreen && !_controls) _showControls();
          },
          cursor: _bigScreen && !_controls ? SystemMouseCursors.none : MouseCursor.defer,
          child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _controls ? setState(() => _controls = false) : _showControls(),
          onDoubleTap: _bigScreen ? () => unawaited(_toggleFullscreen()) : null,
          child: Stack(
            fit: StackFit.expand,
            children: [
              KeyedSubtree(
                key: GlobalObjectKey(_engine),
                child: _engine.view(scale: _subScale, raised: _subRaised),
              ),
              if (_webSub != null && _error == null) _webSubLayer(controls: _controls),
              if (_error != null)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error!, textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white, fontSize: 20)),
                        Padding(
                          padding: const EdgeInsets.only(top: 20),
                          child: FilledButton.icon(
                            focusNode: _retryFocus,
                            onPressed: _retry,
                            icon: const Icon(Icons.refresh_rounded),
                            label: const Text('Réessayer'),
                          ),
                        ),
                        // To the admin by WhatsApp, with the title and the error.
                        ValueListenableBuilder<String?>(
                          valueListenable: vjodSupportNumber,
                          builder: (context, number, _) => number == null
                              ? const SizedBox.shrink()
                              : Padding(
                                  padding: const EdgeInsets.only(top: 20),
                                  child: FilledButton.tonalIcon(
                                    focusNode: _reportFocus,
                                    onPressed: () => unawaited(openReportProblem(
                                      context,
                                      what: '${widget.title.isEmpty ? 'Film ou épisode IPTV' : widget.title} · ${_error ?? ''}',
                                    )),
                                    icon: const Icon(Icons.chat_rounded),
                                    label: const Text('Signaler un problème'),
                                  ),
                                ),
                        ),
                      ],
                    ),
                  ),
                )
              else if (_loading || _buffering)
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CircularProgressIndicator(),
                      if (_loading) ...[
                        const SizedBox(height: 16),
                        Text(_versionNote ?? 'Recherche de la meilleure source… (${_engine.name})',
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white70, fontSize: 18)),
                      ],
                    ],
                  ),
                ),
              if (_voteVisible && _error == null) _votePrompt(),
              if (_adPillVisible && !_controls) _adPill(),
              if (_nextShown) _nextPrompt(),
              // Sur une erreur, sans commandes : une sortie visible.
              if (_error != null && !_controls)
                Positioned(
                  left: 16,
                  top: 12,
                  child: SafeArea(
                    child: FilledButton.tonalIcon(
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(Icons.arrow_back_rounded),
                      label: const Text('Retour'),
                    ),
                  ),
                ),
              // Les commandes, dessinées comme celles du lecteur du serveur :
              // titre en haut, Lecture au centre (au doigt), la barre et les
              // boutons en bas. Le moteur et ses protections ne changent pas.
              if (_controls) _osdTop(),
              if (_controls && _error == null && !PlatformDetection.isTV) Center(child: _osdCenter()),
              if (_controls && _error == null) _osdBottom(audioName, subName),
            ],
          ),
        ),
        ),
      ),
    );
  }

  double get _osdScale => PlatformDetection.useMobileUi ? 1.0 : 1.0;

  /// Le titre comme sur le serveur : la série ou le film en grand, puis
  /// « Saison 1 · Ép. 2 · titre » (ou la langue et la qualité d'un film).
  (String, String) get _osdTitle {
    final l10n = AppLocalizations.of(context);
    return osdTitleParts(widget.title, watch: widget.watch, season: l10n.vjodSeason, episode: l10n.vjodEpisodeShort);
  }

  Widget _osdTop() {
    final (big, line) = _osdTitle;
    final padding = MediaQuery.of(context).padding;
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: Container(
        padding: EdgeInsets.only(top: padding.top + 8, left: 24, right: 24, bottom: 16),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.black87, Colors.transparent],
          ),
        ),
        child: Row(
          children: [
            if (!PlatformDetection.isTV)
              IconButton(
                onPressed: () => Navigator.of(context).maybePop(),
                icon: Icon(Icons.arrow_back, color: Colors.white, size: 24 * _osdScale),
              ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    big.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontFamily: 'Anton', fontSize: 30, height: 1.05, color: Colors.white),
                  ),
                  if (line.isNotEmpty)
                    Text(
                      line,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 18),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  VjodOsdButton _osdButton(
    IconData icon,
    String tooltip,
    VoidCallback onTap, {
    FocusNode? focusNode,
    double size = 24,
    double extent = 48,
    Color? fill,
    Color iconColor = Colors.white,
    String? text,
  }) =>
      VjodOsdButton(
        icon: icon,
        text: text,
        tooltip: tooltip,
        focusNode: focusNode,
        size: size * _osdScale,
        extent: extent * _osdScale,
        fill: fill,
        iconColor: iconColor,
        onPressed: () {
          onTap();
          _showControls();
        },
      );

  /// Au doigt : reculer, Lecture sur son disque ivoire, avancer.
  Widget _osdCenter() => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _osdButton(Icons.replay_10_rounded, '−10 s', () => _seekBy(-10), size: 46, extent: 78),
          const SizedBox(width: 12),
          _osdButton(
            _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
            _playing ? 'Pause' : 'Lecture',
            _playPause,
            focusNode: PlatformDetection.isTV ? null : _playFocus,
            size: 44,
            extent: 92,
            fill: vjodOsdIvory,
            iconColor: vjodOsdInk,
          ),
          const SizedBox(width: 12),
          _osdButton(Icons.forward_30_rounded, '+30 s', () => _seekBy(30), size: 46, extent: 78),
        ],
      );

  /// À la télécommande : les mêmes, en bas à gauche, comme sur le serveur.
  Widget _osdTvTransport() => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _osdButton(Icons.replay_rounded, '−10 s', () => _seekBy(-10), size: 28, extent: 56, fill: vjodOsdVeil),
          const SizedBox(width: 8),
          _osdButton(
            _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
            _playing ? 'Pause' : 'Lecture',
            _playPause,
            focusNode: _playFocus,
            size: 28,
            extent: 56 * 1.2,
            fill: vjodOsdIvory,
            iconColor: vjodOsdInk,
          ),
          const SizedBox(width: 8),
          _osdButton(Icons.refresh_rounded, '+30 s', () => _seekBy(30), size: 28, extent: 56, fill: vjodOsdVeil),
        ],
      );

  /// Web only: asks the browser to save the current film so it can be watched
  /// offline on the computer. The browser decides where it lands; depending on
  /// the format it downloads straight away or opens so it can be saved by hand.
  void _downloadToComputer() {
    final url = _urlOverride ?? widget.url;
    triggerBrowserDownload(url, maTvDownloadName(widget.title, url));
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(content: Text('Téléchargement lancé dans le navigateur.')),
    );
  }

  /// Les boutons de droite, icônes seules, dans l'ordre du serveur : vitesse,
  /// sous-titres, audio, puis ce que le lecteur Ma TV a en plus.
  List<Widget> _osdSecondary(String audioName, String subName) {
    final landscape = MediaQuery.of(context).orientation == Orientation.landscape;
    final size = landscape ? 28.0 : 24.0;
    final extent = landscape ? 56.0 : 48.0;
    VjodOsdButton b(IconData i, String tip, VoidCallback f) => _osdButton(i, tip, f, size: size, extent: extent);
    return [
      _osdButton(Icons.speed_rounded, 'Vitesse : ${speedLabel(_speed)}', () => unawaited(_speedMenu()),
          text: '${_speed.toString().replaceAll('.0', '')}x', size: size, extent: extent),
      b(Icons.subtitles_outlined, 'Sous-titres : $subName', () => unawaited(_subsMenu())),
      b(Icons.audiotrack_outlined, audioName.isEmpty ? 'Audio' : 'Audio : $audioName', () => unawaited(_audioMenu())),
      // Web only: let the computer save the film file to watch it offline.
      // Films have a movie URL; live and recordings don't, so they never show it.
      if (kIsWeb && movieIdOfUrl(_urlOverride ?? widget.url) != null)
        b(Icons.download_rounded, 'Télécharger', _downloadToComputer),
      if (_versionCopies.isNotEmpty) b(Icons.video_library_outlined, 'Version', () => unawaited(_versionMenu())),
      if (iptvCastAvailable) b(Icons.cast, 'Caster', () => unawaited(_cast())),
      b(_sleepStep == 0 ? Icons.bedtime_outlined : Icons.bedtime_rounded, videoSleepTip(_sleepStep), _nextSleep),
      if (SecondScreen.offered) b(Icons.phonelink_rounded, 'Téléphone en 2e écran', () => unawaited(showSecondScreenDialog(context))),
      if (_engine.canZoom) b(Icons.aspect_ratio_rounded, 'Image : ${_zoom.label}', _nextZoom),
      b(Icons.info_outline_rounded, 'Infos', () => unawaited(_infoSheet(audioName, subName))),
      if (_bigScreen)
        b(_volume <= 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded, 'Volume',
            () => setState(() => _volumeOpen = !_volumeOpen)),
      if (_bigScreen && _volumeOpen)
        SizedBox(
          width: 160,
          child: Slider(
            value: _volume,
            max: 100,
            onChanged: (v) {
              unawaited(_setVolume(v));
              _showControls();
            },
          ),
        ),
      if (_bigScreen)
        b(_fullscreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded,
            _fullscreen ? 'Quitter le plein écran' : 'Plein écran', () => unawaited(_toggleFullscreen())),
    ];
  }

  Widget _osdBottom(String audioName, String subName) {
    final padding = MediaQuery.of(context).padding;
    final tv = PlatformDetection.isTV;
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: Container(
        padding: EdgeInsets.only(bottom: padding.bottom + 8, left: 24, right: 24, top: 48),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [Colors.black87, Colors.transparent],
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            // Ce que le lecteur Ma TV propose au bon moment, à droite comme
            // « Passer l'intro » sur le serveur.
            if (_canSkipIntro || _canSkipAds || _adPillVisible || _offer != null || _resumedFrom != null)
              Align(
                alignment: Alignment.centerRight,
                child: Wrap(
                  spacing: 8,
                  children: [
                    if (_canSkipIntro) _button(Icons.fast_forward_rounded, 'Passer le générique', _skipIntro),
                    if (_canSkipAds) _button(Icons.fast_forward_rounded, 'Passer la pub', () => _seekBy(180)),
                    if (_adPillVisible)
                      _adSkipped != null
                          ? _button(Icons.replay_rounded, 'Revoir la pub', _adAction)
                          : _button(Icons.fast_forward_rounded, 'Passer la pub', _adAction),
                    if (_offer case final at?) _button(Icons.history_rounded, 'Reprendre à ${_fmt(at)}', _takeOffer),
                    if (_resumedFrom != null) _button(Icons.restart_alt_rounded, 'Depuis le début', _restart),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            _osdSeekbar(),
            const SizedBox(height: 4),
            Row(
              children: [
                if (tv) ...[_osdTvTransport(), const SizedBox(width: 8)],
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    reverse: !tv,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: _osdSecondary(audioName, subName),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// La barre : où on en est à gauche, ce qui reste et l'heure de fin à
  /// droite. Atteinte à la télécommande (haut depuis les boutons) : gauche et
  /// droite avancent, OK ou pause y saute.
  Widget _osdSeekbar() {
    final at = _scrubTo ?? _pos;
    final left = _dur > at ? _dur - at : Duration.zero;
    final end = endsAtLabel(at, _dur, DateTime.now(), speed: _speed);
    final accent = Theme.of(context).colorScheme.primary;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Focus(
          focusNode: _barFocus,
          onKeyEvent: _onBarKey,
          onFocusChange: (_) => setState(() {}),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: _barFocus.hasFocus ? Colors.white : Colors.transparent, width: 2),
            ),
            child: ExcludeFocus(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 4,
                  activeTrackColor: vjodOsdIvory,
                  inactiveTrackColor: Colors.white24,
                  thumbColor: vjodOsdIvory,
                  overlayShape: SliderComponentShape.noOverlay,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                ),
                child: Slider(
                  value: _dur.inMilliseconds == 0 ? 0 : (at.inMilliseconds / _dur.inMilliseconds).clamp(0.0, 1.0),
                  onChangeStart: _dur == Duration.zero ? null : (_) => _dragging = true,
                  onChanged: _dur == Duration.zero
                      ? null
                      : (v) {
                          // Un seul saut, quand le doigt se lève.
                          _scrubTimer?.cancel();
                          setState(() => _scrubTo = _dur * v);
                          _showControls();
                        },
                  onChangeEnd: _dur == Duration.zero
                      ? null
                      : (v) {
                          _dragging = false;
                          _commitScrub();
                        },
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              Text(
                _fmt(at),
                style: TextStyle(
                  color: _scrubTo != null ? accent : Colors.white,
                  fontWeight: _scrubTo != null ? FontWeight.w700 : FontWeight.normal,
                ),
              ),
              const Spacer(),
              Text(
                [
                  if (_dur > Duration.zero) '-${_fmt(left)}',
                  if (end != null) 'Fin à $end',
                ].join(' \u00b7 '),
                style: const TextStyle(color: Colors.white70),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The page of a title read from the IPTV provider opens this player.
String providerPlayerTitle(XtreamTitle copy, {String quality = ''}) => [
  copy.name,
  if (copy.tag.isNotEmpty) languageName(copy.tag),
  if (quality.isNotEmpty) quality,
].join(' · ');
