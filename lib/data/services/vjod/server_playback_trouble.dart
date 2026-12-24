// VJOD 5.91 : les films et séries du serveur Jellyfin racontent eux aussi à
// Ma TV ce qui se passe mal (échec, coupure, démarrage trop long). Branché une
// fois sur le lecteur, quel que soit l'écran qui le montre.
import 'dart:async';

import 'package:playback_core/playback_core.dart';

import '../../models/aggregated_item.dart';
import 'ma_tv_reports.dart';
import 'playback_trouble.dart';

class ServerPlaybackTrouble {
  ServerPlaybackTrouble(this._manager, {PlaybackTrouble? trouble, MaTvReports? reports})
    : _reports = reports ?? MaTvReports.instance {
    _trouble = trouble ??
        PlaybackTrouble(
          where: 'serveur',
          now: () => (player: playerName, position: _manager.state.position),
        );
    _subs = [
      _manager.bringupStateStream.listen(onBringup),
      _manager.sessionEndedStream.listen((_) => _closeSoon()),
      _manager.state.bufferingStream.listen(_onBuffering),
      _manager.state.positionStream.listen(onPosition),
    ];
  }

  final PlaybackManager _manager;
  final MaTvReports _reports;
  late final PlaybackTrouble _trouble;
  late final List<StreamSubscription<Object?>> _subs;
  Timer? _closing;

  /// Le film que le lecteur dit prêt, tant que son image n'est pas là. Media3
  /// se dit prêt dès l'ouverture, parfois bien avant : le croire faisait passer
  /// un démarrage de deux minutes pour un démarrage immédiat.
  AggregatedItem? _awaitingPicture;
  Duration _lastPosition = Duration.zero;

  /// Le film en pause avant son image : personne ne l'attend, rien n'est ouvert
  /// jusqu'à la reprise. Rien n'annonce une pause ni une reprise (la position ne
  /// bouge pas encore), alors on regarde.
  String? _heldId;
  Timer? _pauseWatch;

  /// Un pas plus grand est un saut (la reprise), pas l'image qui avance.
  static const _playingStep = Duration(seconds: 5);

  static const _live = {'Program', 'TvChannel', 'LiveTvChannel'};

  String get playerName =>
      (_manager.backend?.runtimeType.toString() ?? '').replaceAll('PlayerBackend', '').replaceAll('Backend', '');

  /// Ni la musique, ni les bandes-annonces, ni les génériques de lancement.
  static const _watched = {'Movie', 'Episode', 'Video', 'MusicVideo', 'Recording', 'Program', 'TvChannel', 'LiveTvChannel'};

  /// Le film dont l'image a déjà été vue.
  String? _seenId;

  /// L'image est bloquée depuis un moment. Rouvrir un film passe aussi par un
  /// chargement, juste avant : celui-là ne compte pas.
  bool _stuck = false;
  Timer? _stuckTimer;

  void _onBuffering(bool on) {
    _stuckTimer?.cancel();
    // Le moteur qu'on arrête pour rouvrir dit aussi « je ne charge plus » :
    // l'image n'est tenue pour revenue qu'un instant après.
    if (on || _stuck) {
      _stuckTimer = Timer(const Duration(seconds: 2), () => _stuck = on && _seenId != null);
    }
    _trouble.buffering(on);
  }

  /// Le film déjà en lecture se rouvre : autre langue, autre qualité.
  /// C’est un nouveau démarrage, pas une image bloquée. Sauf si l'image
  /// l'était déjà, ou si le lecteur rouvre à cause d'une panne : là, c'est la
  /// même panne qui continue, et elle compte.
  void _reopened(AggregatedItem item) {
    if (_seenId == item.id) {
      if (_stuck || _manager.reopenedAfterFault) {
        // Le moteur arrêté ne dira plus qu'il charge : seule l'image revenue
        // met fin à cette panne.
        _trouble.interrupted();
      } else {
        _trouble.close();
        // En direct, l'image ne s'attend pas : rien à suspendre.
        if (_manager.isPausedOnPurpose && !_live.contains(item.type)) _heldId = item.id;
      }
    }
    _seenId = null;
    // Le chargement qui suit est celui de la réouverture.
    _stuckTimer?.cancel();
    _stuck = false;
  }

  /// L'image est là quand la position avance d'elle-même.
  void onPosition(Duration p) {
    final item = _awaitingPicture;
    final last = _lastPosition;
    _lastPosition = p;
    if (item != null) {
      final step = p - last;
      if (step > Duration.zero && step <= _playingStep) {
        if (_heldId == item.id) _open(item);
        _stopAwaiting();
        _heldId = null;
        _seenId = item.id;
        _trouble.picture();
      }
    }
    _trouble.position(p);
  }

  void _open(AggregatedItem item) => _trouble.open(item.id, title: item.displayTitle, source: 'serveur');

  void _awaitPicture(AggregatedItem item) {
    _awaitingPicture = item;
    _lastPosition = _manager.state.position;
    _watchPause(item);
  }

  void _watchPause(AggregatedItem item) {
    _pauseWatch?.cancel();
    _pauseWatch = Timer.periodic(const Duration(seconds: 2), (_) {
      final paused = _manager.isPausedOnPurpose;
      if (paused == (_heldId == item.id)) return;
      if (paused) {
        // Dix secondes d'écran noir puis pause : la personne en a eu assez, et
        // la fermeture le signale. Plus tôt, il n'y a rien à dire.
        _heldId = item.id;
        _trouble.close();
      } else {
        _heldId = null;
        _open(item);
      }
    });
  }

  void _stopAwaiting() {
    _pauseWatch?.cancel();
    _pauseWatch = null;
    _awaitingPicture = null;
  }

  void onBringup(PlaybackBringupState s) {
    if (s.phase != PlaybackBringupPhase.ready) _stopAwaiting();
    if (s.phase == PlaybackBringupPhase.idle) {
      _heldId = null;
      _closeSoon();
      return;
    }
    final item = _manager.queueService.currentItem;
    if (item is! AggregatedItem || !_watched.contains(item.type) || item.rawData['__moonfinIsPreroll'] == true) {
      return;
    }
    switch (s.phase) {
      case PlaybackBringupPhase.resolving ||
          PlaybackBringupPhase.opening ||
          PlaybackBringupPhase.waitingForReady ||
          PlaybackBringupPhase.seekingResume:
        _closing?.cancel();
        _reopened(item);
        if (_heldId == item.id && _manager.isPausedOnPurpose) {
          _watchPause(item);
          return;
        }
        _heldId = null;
        _open(item);
      case PlaybackBringupPhase.ready:
        _closing?.cancel();
        // En direct, la position peut rester sur place : on croit le lecteur.
        if (_live.contains(item.type)) {
          _trouble.picture();
          return;
        }
        _awaitPicture(item);
      case PlaybackBringupPhase.failed:
        _closing?.cancel();
        _heldId = null;
        _trouble.failed();
        final message = failureText(s.error);
        if (message == null) return;
        _reports.play(
          message,
          where: 'serveur',
          title: item.displayTitle,
          player: playerName,
          source: ['serveur', ?s.playMethod].join(' · '),
          position: _manager.state.position,
        );
      case PlaybackBringupPhase.idle ||
          PlaybackBringupPhase.preparing ||
          PlaybackBringupPhase.stoppingPrevious:
        break;
    }
  }

  /// Le lecteur s'arrête aussi entre deux essais du même film (passage à la
  /// conversion par le serveur) : on ne ferme qu'un instant après.
  void _closeSoon() {
    _closing?.cancel();
    _closing = Timer(const Duration(milliseconds: 1500), _trouble.close);
  }

  /// Le mot du lecteur, en français ; null quand c'est la personne qui a arrêté.
  static String? failureText(String? error) => switch (error?.trim()) {
    'startupRecoveryAborted' => null,
    null || '' => 'Lecture impossible',
    liveStreamLostError || streamStarvedError => 'Le flux s’est arrêté en cours de lecture',
    unsupportedVideoError => 'Vidéo illisible sur cet appareil',
    'mediaNotReady' => 'L’image n’est jamais arrivée',
    final e => 'Lecture impossible : $e',
  };

  void dispose() {
    _closing?.cancel();
    _stuckTimer?.cancel();
    _stopAwaiting();
    _trouble.close();
    for (final s in _subs) {
      unawaited(s.cancel());
    }
  }
}
