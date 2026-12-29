// The two engines behind the IPTV films and episodes player, behind one face
// (same idea as the live TV's tv_engine.dart):
//
// - ExoPlayer (Media3), Android's own engine, already in Moonfin for
//   Jellyfin: the box's video decoder, frame-rate matching.
// - mpv (media_kit), the fallback for what ExoPlayer won't open, and the only
//   engine off Android.
// - In a browser only, its own <video> (Moonfin's web player, see
//   WebVodEngine at the end): what the browser decodes, without the file's
//   audio and subtitle tracks to choose from.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:moonfin_native_video/moonfin_native_video.dart';

import '../../../data/services/vjod/iptv_cast.dart';
import '../../../data/services/vjod/ma_tv_ceiling.dart';
import '../../../data/services/vjod/web_iptv.dart';
import '../../../playback/aether_backend.dart';
import '../../../playback/html_video_backend.dart';
import '../../../playback/iptv_exo_policy.dart';
import '../../../playback/iptv_mpv_cache.dart';
import '../../../playback/media3_player_backend.dart';
import '../../../playback/shared_player_owner.dart';
import '../../../playback/subtitle_style.dart';
import '../../../playback/web_playback_capabilities.dart';
import '../../../preference/user_preferences.dart';
import '../../../util/platform_detection.dart';
import '../../../util/vjod_log.dart';
import '../../widgets/aether_video_view.dart';

/// One audio or subtitle track of the file.
class VodTrack {
  final String id;
  final String language;
  final String title;
  const VodTrack(this.id, this.language, this.title);
}

/// Le cadrage de l'image, comme le bouton Zoom du lecteur du serveur.
enum VodZoom {
  /// Toute l'image, bandes noires si besoin.
  fit('Adapter', 'fit', BoxFit.contain),

  /// L'écran rempli, les bords rognés.
  fill('Remplir', 'zoomToFill', BoxFit.cover),

  /// L'image étirée à l'écran.
  stretch('Étirer', 'stretch', BoxFit.fill);

  const VodZoom(this.label, this.wire, this.boxFit);
  final String label;
  final String wire;
  final BoxFit boxFit;

  VodZoom get next => VodZoom.values[(index + 1) % VodZoom.values.length];
}

abstract class VodEngine {
  String get name;
  Stream<Duration> get position;
  Stream<Duration> get duration;
  Stream<bool> get playing;
  Stream<bool> get buffering;
  Stream<String> get errors;
  Stream<void> get firstFrame;

  /// Le fichier est lu jusqu'au bout (ou le flux s'est arrêté là).
  Stream<bool> get completed;

  /// Faux quand [duration] n'est que la partie déjà préparée (le relais de la
  /// version web) : la vraie fin est inconnue.
  bool get durationKnown;

  /// The track lists or the selection changed.
  Stream<void> get tracksChanged;
  List<VodTrack> get audio;
  List<VodTrack> get subtitles;
  String? get audioId;

  /// Null when subtitles are off.
  String? get subtitleId;

  /// Hauteur de l'image vue par le lecteur, null quand elle n'est pas connue.
  int? get videoHeight;

  Future<void> open(String url, Map<String, String> headers, {Duration start = Duration.zero});
  Future<void> seek(Duration position);

  /// Vrai quand un saut à [position] demande de rouvrir (le relais de la
  /// version web ne prépare qu'une partie du film).
  bool reopensFor(Duration position);
  Future<void> playOrPause();
  Future<void> play();
  Future<void> pause();

  /// Arrête la lecture en cours ; [open] peut la relancer.
  Future<void> stop();

  /// The sound level, 0 to 100 (the volume slider on a computer).
  Future<void> setVolume(double volume);

  /// La vitesse de lecture (1 = normale).
  Future<void> setSpeed(double speed);

  /// Le cadrage de l'image ; sans effet là où [canZoom] est faux.
  Future<void> setZoom(VodZoom zoom);
  bool get canZoom;
  Future<void> setAudio(VodTrack track);
  Future<void> setSubtitle(VodTrack? track);

  /// [scale] around the viewer's usual subtitle size; [raised] lifts them.
  Future<void> styleSubtitles({required double scale, required bool raised});
  Future<void> setSubtitleDelay(double seconds);
  Widget view({required double scale, required bool raised});
  Future<void> dispose();
}

/// Un moteur qui sait dire que l'image joue sans son (le navigateur).
abstract class SilentFileEngine {
  /// Le fichier en cours joue sans son. La prochaine ouverture du même
  /// fichier passe par une version préparée par Ma TV.
  Stream<void> get silent;
}

// ---------------------------------------------------------------------- mpv
class MpvVodEngine implements VodEngine {
  MpvVodEngine() {
    _video = VideoController(_player);
    _subs.add(_player.stream.width.listen((w) {
      if ((w ?? 0) > 0 && !_seen) {
        _seen = true;
        _first.add(null);
      }
    }));
    _subs.add(_player.stream.tracks.listen((t) {
      _tracks = t;
      _changed.add(null);
    }));
    _subs.add(_player.stream.track.listen((t) {
      _track = t;
      _changed.add(null);
    }));
  }

  final _player = Player(configuration: const PlayerConfiguration(libass: false));
  late final VideoController _video;
  final _first = StreamController<void>.broadcast();
  final _changed = StreamController<void>.broadcast();
  final _subs = <StreamSubscription<Object?>>[];
  bool _seen = false;
  Tracks _tracks = const Tracks();
  Track _track = const Track();

  static bool _real(String id) => id != 'auto' && id != 'no';

  @override
  String get name => 'mpv';
  @override
  int? get videoHeight => knownHeight(_player.state.height);
  @override
  Stream<Duration> get position => _player.stream.position;
  @override
  Stream<Duration> get duration => _player.stream.duration;
  @override
  Stream<bool> get playing => _player.stream.playing;
  @override
  Stream<bool> get buffering => _player.stream.buffering;
  @override
  Stream<String> get errors => _player.stream.error;
  @override
  Stream<void> get firstFrame => _first.stream;
  @override
  Stream<bool> get completed => _player.stream.completed;
  @override
  bool get durationKnown => true;
  @override
  Stream<void> get tracksChanged => _changed.stream;

  @override
  List<VodTrack> get audio => [
    for (final a in _tracks.audio)
      if (_real(a.id)) VodTrack(a.id, a.language ?? '', a.title ?? ''),
  ];
  @override
  List<VodTrack> get subtitles => [
    for (final s in _tracks.subtitle)
      if (_real(s.id)) VodTrack(s.id, s.language ?? '', s.title ?? ''),
  ];
  @override
  String? get audioId => _track.audio.id;
  @override
  String? get subtitleId => _real(_track.subtitle.id) ? _track.subtitle.id : null;

  @override
  Future<void> open(String url, Map<String, String> headers, {Duration start = Duration.zero}) async {
    try {
      final dynamic native = _player.platform;
      for (final kv in [
        ('network-timeout', '60'),
        ('cache', 'yes'),
        ('demuxer-max-bytes', '150MiB'),
        ('stream-lavf-o', 'reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_delay_max=5'),
        // Sur une télé, une réserve plus petite (voir iptv_mpv_cache.dart).
        ...iptvMpvCacheFor(
          isTv: PlatformDetection.isTV,
          totalMem: PlatformDetection.deviceMemory['totalMem'],
        ),
      ]) {
        try {
          await Future<void>.value(native.setProperty(kv.$1, kv.$2));
        } catch (_) {}
      }
    } catch (e) {
      vjodLogError('Lecteur IPTV : réglages mpv', e);
    }
    _seen = false;
    // La place est donnée à l'ouverture : un saut demandé juste après [open]
    // arrive avant que mpv ait le fichier, et se perd.
    await _player.open(Media(url, httpHeaders: headers, start: start > Duration.zero ? start : null));
  }

  @override
  Future<void> seek(Duration position) => _player.seek(position);
  @override
  bool reopensFor(Duration position) => false;
  @override
  Future<void> playOrPause() => _player.playOrPause();
  @override
  Future<void> play() => _player.play();
  @override
  Future<void> pause() => _player.pause();
  @override
  Future<void> stop() => _player.stop();
  @override
  Future<void> setVolume(double volume) => _player.setVolume(volume.clamp(0, 100).toDouble());
  @override
  Future<void> setSpeed(double speed) => _player.setRate(speed);
  VodZoom _zoom = VodZoom.fit;
  @override
  bool get canZoom => true;
  @override
  Future<void> setZoom(VodZoom zoom) async => _zoom = zoom;

  @override
  Future<void> setAudio(VodTrack track) async {
    final t = _tracks.audio.where((a) => a.id == track.id).firstOrNull;
    if (t != null) await _player.setAudioTrack(t);
  }

  @override
  Future<void> setSubtitle(VodTrack? track) async {
    if (track == null) {
      await _player.setSubtitleTrack(SubtitleTrack.no());
      return;
    }
    final t = _tracks.subtitle.where((s) => s.id == track.id).firstOrNull;
    if (t != null) await _player.setSubtitleTrack(t);
  }

  // Size and place are drawn by the Video widget below.
  @override
  Future<void> styleSubtitles({required double scale, required bool raised}) async {}

  @override
  Future<void> setSubtitleDelay(double seconds) async {
    try {
      final dynamic native = _player.platform;
      await Future<void>.value(native.setProperty('sub-delay', seconds.toStringAsFixed(2)));
    } catch (_) {}
  }

  @override
  Widget view({required double scale, required bool raised}) => Video(
    controller: _video,
    controls: NoVideoControls,
    // Sur Android, l'écran décide lui-même (« Lecture en arrière-plan »).
    pauseUponEnteringBackgroundMode: !PlatformDetection.isAndroid,
    fit: _zoom.boxFit,
    fill: Colors.black,
    subtitleViewConfiguration: SubtitleViewConfiguration(
      style: TextStyle(
        fontSize: 44 * scale,
        color: Colors.white,
        backgroundColor: const Color(0x99000000),
        height: 1.3,
      ),
      padding: EdgeInsets.fromLTRB(24, 24, 24, raised ? 120 : 24),
    ),
  );

  @override
  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
    await _first.close();
    await _changed.close();
    await _player.dispose();
  }
}

// ---------------------------------------------------------------- ExoPlayer
class ExoVodEngine implements VodEngine {
  ExoVodEngine() : _backend = GetIt.instance<Media3PlayerBackend>() {
    _subs.add(_backend.firstFrameStream.where(_mine).listen((_) => _first.add(null)));
    _subs.add(_backend.errorStream.where(_mine).listen((e) {
      // Media3 annonce un échec deux fois : « playerError » (avec le genre
      // de problème) puis « error ». Le second ne doit pas compter pour une
      // deuxième erreur (il ferait passer sur mpv après la nouvelle tentative).
      final now = DateTime.now();
      final last = _lastPlayerError;
      final echo = e['event'] == 'error' && last != null && now.difference(last) < const Duration(seconds: 2);
      _lastPlayerError = e['event'] == 'playerError' ? now : null;
      if (echo) return;
      lastTrouble = IptvExoPolicy.classify(e);
      _errors.add((e['message'] ?? e['error'] ?? e['code'] ?? 'erreur ExoPlayer').toString());
    }));
    _subs.add(_backend.tracksChangedStream.where(_mine).listen((_) => _changed.add(null)));
  }

  /// Ce que dit la dernière erreur (voir [IptvExoPolicy.classify]).
  ExoTrouble lastTrouble = ExoTrouble.unknown;
  DateTime? _lastPlayerError;

  /// Ce qu'ExoPlayer a en réserve devant la position.
  Duration get bufferedAhead {
    final ahead = _backend.buffer - _backend.position;
    return ahead.isNegative ? Duration.zero : ahead;
  }

  final Media3PlayerBackend _backend;
  final _first = StreamController<void>.broadcast();
  final _errors = StreamController<String>.broadcast();
  final _changed = StreamController<void>.broadcast();
  final _subs = <StreamSubscription<Object?>>[];
  Completer<void>? _viewReady = Completer<void>();
  int _opening = 0;

  static List<VodTrack> _list(List<Map<String, dynamic>> infos) => [
    for (final t in infos)
      if (t['supported'] != false)
        VodTrack('${t['position']}', '${t['language'] ?? ''}', '${t['label'] ?? ''}'),
  ];

  static String? _selected(List<Map<String, dynamic>> infos) =>
      infos.where((t) => t['selected'] == true).map((t) => '${t['position']}').firstOrNull;

  static SharedPlayerOwner get _owner => SharedPlayerOwner.exo;

  /// Le lecteur est commun à tous les écrans : ce qu'il raconte n'est écouté
  /// que tant que c'est cet écran-ci qui l'a.
  bool _mine(Object? _) => _owner.isOwner(this);

  @override
  String get name => 'ExoPlayer';
  @override
  int? get videoHeight => knownHeight(_backend.videoHeight);
  @override
  Stream<Duration> get position => _backend.positionStream.where(_mine);
  @override
  Stream<Duration> get duration => _backend.durationStream.where(_mine);
  @override
  Stream<bool> get playing => _backend.playingStream.where(_mine);
  @override
  Stream<bool> get buffering => _backend.bufferingStream.where(_mine);
  @override
  Stream<String> get errors => _errors.stream;
  @override
  Stream<void> get firstFrame => _first.stream;
  @override
  Stream<bool> get completed => _backend.completedStream.where(_mine);
  @override
  bool get durationKnown => true;
  @override
  Stream<void> get tracksChanged => _changed.stream;
  @override
  List<VodTrack> get audio => _list(_backend.audioTrackInfos);
  @override
  List<VodTrack> get subtitles => _list(_backend.textTrackInfos);
  @override
  String? get audioId => _selected(_backend.audioTrackInfos);
  @override
  String? get subtitleId => _selected(_backend.textTrackInfos);

  @override
  Future<void> open(String url, Map<String, String> headers, {Duration start = Duration.zero}) async {
    _owner.claim(this);
    final opening = ++_opening;
    _backend.videoHeight = null;
    final ready = _viewReady;
    if (ready != null && !ready.isCompleted) {
      await ready.future.timeout(const Duration(seconds: 3), onTimeout: () {});
    }
    // Android a pu reprendre le lecteur pendant une mise en veille : il est
    // reconstruit s'il le faut (sans effet sinon).
    await _backend.appResumed();
    // Repris par un autre écran, ou arrêté (veille), pendant l'attente.
    if (!_owner.isOwner(this) || opening != _opening) return;
    await _backend.play({
      'url': url,
      'headers': headers,
      'isLive': false,
      'mediaType': 'video',
      'autoPlay': true,
    }, startPosition: start);
  }

  @override
  Future<void> seek(Duration position) => _backend.seekTo(position);
  @override
  bool reopensFor(Duration position) => false;
  @override
  Future<void> playOrPause() => _backend.isPlaying ? _backend.pause() : _backend.resume();
  @override
  Future<void> play() => _backend.resume();
  @override
  Future<void> pause() => _backend.pause();
  @override
  Future<void> stop() async {
    ++_opening;
    if (_owner.isOwner(this)) await _backend.stop();
  }
  @override
  Future<void> setVolume(double volume) => _backend.setVolume(volume.clamp(0, 100).toDouble());
  @override
  Future<void> setSpeed(double speed) => _backend.setPlaybackSpeed(speed);
  @override
  bool get canZoom => true;
  @override
  Future<void> setZoom(VodZoom zoom) => _backend.setZoomMode(zoom.wire);

  @override
  Future<void> setAudio(VodTrack track) async {
    final i = int.tryParse(track.id);
    if (i != null) await _backend.setAudioTrack(i);
  }

  @override
  Future<void> setSubtitle(VodTrack? track) async {
    final i = track == null ? null : int.tryParse(track.id);
    if (i == null) {
      await _backend.disableSubtitleTrack();
    } else {
      await _backend.setSubtitleTrack(i);
    }
  }

  @override
  Future<void> styleSubtitles({required double scale, required bool raised}) async {
    // The viewer's usual subtitle look (Moonfin's settings), resized and lifted.
    final getIt = GetIt.instance;
    if (!getIt.isRegistered<UserPreferences>()) return;
    final style = SubtitleStyle.resolve(getIt<UserPreferences>(), isHdr: false);
    await _backend.configureSubtitleStyle(
      textColor: style.textColor,
      backgroundColor: style.backgroundColor,
      strokeColor: style.strokeColor,
      fontSize: style.fontSize * scale,
      fontWeight: style.fontWeight,
      verticalOffset: raised ? style.verticalOffset + 0.12 : style.verticalOffset,
    );
  }

  @override
  Future<void> setSubtitleDelay(double seconds) => _backend.setSubtitleDelay(seconds);

  @override
  Widget view({required double scale, required bool raised}) => Media3VideoView(
    fill: Colors.black,
    onPlatformViewCreated: (id) {
      unawaited(_backend.activateView(id));
      final ready = _viewReady;
      if (ready != null && !ready.isCompleted) ready.complete();
    },
  );

  @override
  Future<void> dispose() async {
    _viewReady = null;
    for (final s in _subs) {
      await s.cancel();
    }
    await _first.close();
    await _errors.close();
    await _changed.close();
    // Un autre écran l'a déjà repris : l'arrêter couperait sa lecture.
    if (!_owner.release(this)) return;
    try {
      await _backend.stop();
    } catch (_) {}
  }
}

// -------------------------------------------------------------------- Apple
/// On the Mac (and iPhone), Moonfin plays through its own Apple player
/// (AetherEngine), not mpv: the IPTV films and series go through it too.
/// Step 1: play, pause and seek; the track menus come later.
class AetherVodEngine implements VodEngine {
  AetherVodEngine() : _backend = GetIt.instance<AetherBackend>() {
    _subs.add(_backend.errorStream.where(_mine).listen((e) {
      _errors.add((e['message'] ?? e['error'] ?? e['code'] ?? 'erreur du lecteur').toString());
    }));
    // The first time it plays stands for the first picture.
    _subs.add(_backend.playingStream.where(_mine).listen((on) {
      if (on && !_seen) {
        _seen = true;
        _first.add(null);
      }
    }));
    _subs.add(_backend.tracksChangedStream.where(_mine).listen((_) => _changed.add(null)));
  }

  final AetherBackend _backend;
  final _first = StreamController<void>.broadcast();
  final _errors = StreamController<String>.broadcast();
  final _changed = StreamController<void>.broadcast();
  final _subs = <StreamSubscription<Object?>>[];
  bool _seen = false;

  static SharedPlayerOwner get _owner => SharedPlayerOwner.apple;

  /// Le lecteur est commun à tous les écrans : ce qu'il raconte n'est écouté
  /// que tant que c'est cet écran-ci qui l'a.
  bool _mine(Object? _) => _owner.isOwner(this);

  @override
  String get name => 'Apple';
  @override
  int? get videoHeight => null;
  @override
  Stream<Duration> get position => _backend.positionStream.where(_mine);
  @override
  Stream<Duration> get duration => _backend.durationStream.where(_mine);
  @override
  Stream<bool> get playing => _backend.playingStream.where(_mine);
  @override
  Stream<bool> get buffering => _backend.bufferingStream.where(_mine);
  @override
  Stream<String> get errors => _errors.stream;
  @override
  Stream<void> get firstFrame => _first.stream;
  @override
  Stream<bool> get completed => _backend.completedStream.where(_mine);
  @override
  bool get durationKnown => true;
  @override
  Stream<void> get tracksChanged => _changed.stream;
  @override
  List<VodTrack> get audio => const [];
  @override
  List<VodTrack> get subtitles => const [];
  @override
  String? get audioId => null;
  @override
  String? get subtitleId => null;

  @override
  Future<void> open(String url, Map<String, String> headers, {Duration start = Duration.zero}) async {
    _owner.claim(this);
    _seen = false;
    await _backend.play({
      'url': url,
      'headers': headers,
      'isLive': false,
      'mediaType': 'video',
      'autoPlay': true,
    }, startPosition: start);
  }

  @override
  Future<void> seek(Duration position) => _backend.seekTo(position);
  @override
  bool reopensFor(Duration position) => false;
  @override
  Future<void> playOrPause() => _backend.isPlaying ? _backend.pause() : _backend.resume();
  @override
  Future<void> play() => _backend.resume();
  @override
  Future<void> pause() => _backend.pause();
  @override
  Future<void> stop() async {
    if (_owner.isOwner(this)) await _backend.stop();
  }
  @override
  Future<void> setVolume(double volume) => _backend.setVolume(volume.clamp(0, 100).toDouble());
  @override
  Future<void> setSpeed(double speed) => _backend.setPlaybackSpeed(speed);
  @override
  bool get canZoom => false;
  @override
  Future<void> setZoom(VodZoom zoom) async {}
  @override
  Future<void> setAudio(VodTrack track) async {}
  @override
  Future<void> setSubtitle(VodTrack? track) async {}
  @override
  Future<void> styleSubtitles({required double scale, required bool raised}) async {}
  @override
  Future<void> setSubtitleDelay(double seconds) => _backend.setSubtitleDelay(seconds);

  @override
  Widget view({required double scale, required bool raised}) =>
      const ColoredBox(color: Colors.black, child: AetherVideoView());

  @override
  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
    await _first.close();
    await _errors.close();
    await _changed.close();
    // Un autre écran l'a déjà repris : l'arrêter couperait sa lecture.
    if (!_owner.release(this)) return;
    try {
      await _backend.stop();
    } catch (_) {}
  }
}

// ------------------------------------------------------------------ browser
/// The web version's engine, the browser's own <video>. Used only in a
/// browser (kIsWeb), so Android and the TV never see it.
///
/// What the browser can't play (every MKV on Safari, an HEVC film on Chrome…)
/// goes through Ma TV's relay instead: Ma TV prepares an HLS version from the
/// requested point, which every browser plays. Positions are then shifted by
/// where that version starts, and a jump outside it asks for a new one.
class WebVodEngine implements VodEngine, SilentFileEngine {
  WebVodEngine() : _backend = HtmlVideoBackend(GetIt.instance<UserPreferences>()) {
    _subs.add(_backend.errorStream.listen((_) => _fail()));
    // The browser has no "first frame" event of its own, and an error of the
    // element doesn't always come through: both are looked at here.
    _watch = Timer.periodic(const Duration(milliseconds: 500), (_) => _check());
  }

  final HtmlVideoBackend _backend;
  final _first = StreamController<void>.broadcast();
  final _errors = StreamController<String>.broadcast();
  final _subs = <StreamSubscription<Object?>>[];
  Timer? _watch;
  bool _seen = false;
  bool _failed = false;
  // Time moving on without a picture: the sound plays, the picture can't be
  // decoded (HEVC in most browsers).
  int _soundOnly = 0;

  /// L'image jouait et le navigateur a lâché : annoncé une fois par ouverture.
  bool _lost = false;

  // Ma TV's relay: the file asked for, the HLS version playing (null when the
  // file itself plays) and where that version starts in the film.
  String _fileUrl = '';
  Duration _fileStart = Duration.zero;
  String? _relayUrl;
  Duration _offset = Duration.zero;

  /// La durée du film donnée par Ma TV avec la version préparée.
  Duration _total = Duration.zero;
  bool _triedRelay = false;

  final _silent = StreamController<void>.broadcast();
  final _silence = WebSilenceWatch();

  /// Safari lit ces sons lui-même, et son compteur n'est pas sûr.
  final bool _watchSound = !detectWebPlaybackCapabilities().isSafari;

  /// Le fichier que le navigateur lit sans son : Ma TV le prépare.
  String _silentUrl = '';

  /// Celui que Ma TV n'a pas pu préparer : lu sans son plutôt que pas du tout.
  String _acceptedSilentUrl = '';
  bool _switching = false;
  int _openSeq = 0;

  void _check() {
    if (_failed || _switching || _errors.isClosed) return;
    final code = _backend.mediaErrorCode;
    if (code != null) {
      final message = code == 2 ? webUnreachableMessage : webPlaybackFailedMessage;
      if (_seen && !_lost) {
        _lost = true;
        _errors.add(message);
      }
      _fail(message);
      return;
    }
    if (_watchSound &&
        _relayUrl == null &&
        _fileUrl != _acceptedSilentUrl &&
        _backend.isPlaying &&
        _backend.videoWidth > 0 &&
        _silence.check(_backend.position, _backend.audioDecodedBytes)) {
      _silentUrl = _fileUrl;
      _silent.add(null);
      return;
    }
    if (_seen || _backend.position <= Duration.zero) return;
    if (_backend.videoWidth > 0) {
      _seen = true;
      _first.add(null);
    } else if (++_soundOnly >= 8) {
      _fail();
    }
  }

  void _fail([String message = webPlaybackFailedMessage]) {
    if (_failed || _seen || _switching || _errors.isClosed) return;
    // The file doesn't play here: Ma TV prepares a version that does.
    if (message == webPlaybackFailedMessage && !_triedRelay && _fileUrl.isNotEmpty) {
      unawaited(_openRelay(_fileStart));
      return;
    }
    _relayFailed(message);
  }

  void _relayFailed(String message) {
    _failed = true;
    if (_silentUrl.isEmpty || _silentUrl != _fileUrl) {
      _errors.add(message);
      return;
    }
    _acceptedSilentUrl = _silentUrl;
    _silentUrl = '';
    // Sinon la réouverture repasserait par Ma TV.
    unawaited(stopMaTvRelay(_relayUrl));
    _relayUrl = null;
    _errors.add('$message $webSilentRetryHint');
  }

  Future<void> _openRelay(Duration at) async {
    final seq = ++_openSeq;
    _triedRelay = true;
    _switching = true;
    final previous = _relayUrl;
    _relayUrl = null;
    unawaited(stopMaTvRelay(previous));
    try {
      await _backend.stop();
    } catch (_) {}
    final source = await resolveWebRelay(_fileUrl, position: at);
    if (seq != _openSeq || _errors.isClosed) {
      if (source.ok) unawaited(stopMaTvRelay(source.url));
      return;
    }
    _switching = false;
    if (!source.ok) {
      _relayFailed(source.problem ?? webPlaybackFailedMessage);
      return;
    }
    _relayUrl = source.url;
    _offset = source.offset;
    _total = source.total;
    _seen = false;
    _lost = false;
    _failed = false;
    _soundOnly = 0;
    final local = at - _offset;
    await _backend.play(
      {'url': source.url, 'container': 'hls', 'autoPlay': true},
      startPosition: local > Duration.zero ? local : Duration.zero,
    );
  }

  @override
  String get name => 'Navigateur';
  @override
  int? get videoHeight => null;
  @override
  Stream<Duration> get position =>
      _backend.positionStream.where((_) => !_switching).map((p) => p + _offset);
  @override
  Stream<Duration> get duration => _backend.durationStream.map((d) => _total > d + _offset ? _total : d + _offset);
  @override
  bool get durationKnown => _relayUrl == null || _total > Duration.zero;
  @override
  Stream<bool> get completed => _backend.completedStream;
  @override
  Stream<bool> get playing => _backend.playingStream;
  @override
  Stream<bool> get buffering => _backend.bufferingStream;
  @override
  Stream<String> get errors => _errors.stream;
  @override
  Stream<void> get firstFrame => _first.stream;
  @override
  Stream<void> get silent => _silent.stream;
  // The browser doesn't list the file's audio and subtitle tracks.
  @override
  Stream<void> get tracksChanged => const Stream.empty();
  @override
  List<VodTrack> get audio => const [];
  @override
  List<VodTrack> get subtitles => const [];
  @override
  String? get audioId => null;
  @override
  String? get subtitleId => null;

  // A <video> sends no headers of its own: Ma TV tells devices apart by
  // their address instead.
  @override
  Future<void> open(String url, Map<String, String> headers, {Duration start = Duration.zero}) async {
    // Ce fichier passe déjà par le relais : inutile de réessayer sans.
    final relayed = (_relayUrl != null || _switching) && url == _fileUrl;
    _fileUrl = url;
    _fileStart = start;
    _triedRelay = false;
    final safari = detectWebPlaybackCapabilities().isSafari;
    if (relayed || url == _silentUrl || webUsesRelayFirst(safari: safari, extension: extensionOfUrl(url))) {
      return _openRelay(start);
    }
    ++_openSeq;
    _switching = false;
    unawaited(stopMaTvRelay(_relayUrl));
    _relayUrl = null;
    _offset = Duration.zero;
    _total = Duration.zero;
    _seen = false;
    _lost = false;
    _failed = false;
    _soundOnly = 0;
    _silence.reset(start);
    await _backend.play({'url': url, 'autoPlay': true}, startPosition: start);
  }

  @override
  Future<void> seek(Duration position) => _backend.seekTo(_relayUrl == null ? position : position - _offset);

  // Inside what Ma TV has prepared: a plain jump; elsewhere a new version
  // from there (Ma TV prepares from the start point onwards).
  @override
  bool reopensFor(Duration position) {
    // Le relais se prépare : c'est de ce nouvel endroit qu'il doit partir.
    if (_switching) return true;
    if (_relayUrl == null) return false;
    final local = position - _offset;
    return local < Duration.zero || local > _backend.duration + const Duration(seconds: 10);
  }

  @override
  Future<void> playOrPause() => _backend.isPlaying ? _backend.pause() : _backend.resume();
  @override
  Future<void> play() => _backend.resume();
  @override
  Future<void> pause() => _backend.pause();
  @override
  Future<void> stop() async {
    ++_openSeq;
    _switching = false;
    final relay = _relayUrl;
    _relayUrl = null;
    unawaited(stopMaTvRelay(relay));
    await _backend.stop();
  }
  @override
  Future<void> setVolume(double volume) => _backend.setVolume(volume.clamp(0, 100).toDouble());
  @override
  Future<void> setSpeed(double speed) => _backend.setPlaybackSpeed(speed);
  @override
  bool get canZoom => false;
  @override
  Future<void> setZoom(VodZoom zoom) async {}
  @override
  Future<void> setAudio(VodTrack track) async {}
  @override
  Future<void> setSubtitle(VodTrack? track) async {}
  @override
  Future<void> styleSubtitles({required double scale, required bool raised}) async {}
  @override
  Future<void> setSubtitleDelay(double seconds) async {}

  @override
  Widget view({required double scale, required bool raised}) =>
      ColoredBox(color: Colors.black, child: _backend.buildView());

  @override
  Future<void> dispose() async {
    _watch?.cancel();
    ++_openSeq;
    unawaited(stopMaTvRelay(_relayUrl));
    for (final s in _subs) {
      await s.cancel();
    }
    await _first.close();
    await _silent.close();
    await _errors.close();
    try {
      await _backend.stop();
    } catch (_) {}
    _backend.dispose();
  }
}
