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
      _manager.state.bufferingStream.listen(_trouble.buffering),
      _manager.state.positionStream.listen(_trouble.position),
    ];
  }

  final PlaybackManager _manager;
  final MaTvReports _reports;
  late final PlaybackTrouble _trouble;
  late final List<StreamSubscription<Object?>> _subs;
  Timer? _closing;

  String get playerName =>
      (_manager.backend?.runtimeType.toString() ?? '').replaceAll('PlayerBackend', '').replaceAll('Backend', '');

  /// Ni la musique, ni les bandes-annonces, ni les génériques de lancement.
  static const _watched = {'Movie', 'Episode', 'Video', 'MusicVideo', 'Recording', 'Program', 'TvChannel', 'LiveTvChannel'};

  void onBringup(PlaybackBringupState s) {
    if (s.phase == PlaybackBringupPhase.idle) {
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
        _trouble.open(item.id, title: item.displayTitle, source: 'serveur');
      case PlaybackBringupPhase.ready:
        _closing?.cancel();
        _trouble.picture();
      case PlaybackBringupPhase.failed:
        _closing?.cancel();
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
    _trouble.close();
    for (final s in _subs) {
      unawaited(s.cancel());
    }
  }
}
