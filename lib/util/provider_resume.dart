/// Où reprendre un film, un épisode ou un replay du fournisseur : la place
/// gardée sur cet appareil et celle que Ma TV connaît, la plus récente des deux.
library;

import '../data/services/vjod/iptv_progress.dart';

/// Une place gardée en mémoire, le temps que l'appli reste ouverte.
class KeptPlace {
  final Duration position;
  final DateTime at;

  /// Regardé jusqu'au bout : on ne rouvre pas sur le générique.
  final bool finished;

  /// Faux quand Ma TV n'a jamais dit où en était ce titre : la place de cet
  /// appareil ne doit pas passer devant une avance prise ailleurs.
  final bool sure;

  /// Posée exprès par un autre écran (reprendre un film du serveur) : elle
  /// passe avant tout, une fois.
  final bool seeded;

  const KeptPlace(this.position, this.at, {this.finished = false, this.sure = true, this.seeded = false});
}

const _worthIt = Duration(minutes: 1);

/// Deux places à moins de ça l'une de l'autre sont la même séance.
const _sameSitting = Duration(seconds: 40);

/// La place où rouvrir, null pour le début.
Duration? bestResume({KeptPlace? local, IptvProgress? remote}) {
  if (local != null && local.seeded) return local.position;
  if (remote != null) {
    final elsewhere = local == null ||
        (local.sure
            ? remote.at.isAfter(local.at) && (remote.position - local.position).abs() > _sameSitting
            : remote.resumable && remote.position > local.position);
    if (elsewhere) return remote.resumable ? remote.position : null;
  }
  if (local == null || local.finished || local.position <= _worthIt) return null;
  return local.position;
}

/// Regardé jusqu'au bout, comme Ma TV le décide (`finished` dans vod.py).
/// [kind] : `movie`, `series` ou `replay` ; `rec` pour un enregistrement, qui
/// dure trois minutes de plus que l'émission (`MARGIN_AFTER` dans record.py) ;
/// null quand on ne sait pas, et seule la dernière minute compte.
bool watchedToTheEnd(String? kind, Duration position, Duration duration) {
  if (duration <= Duration.zero) return false;
  final left = duration - position;
  final part = position.inMilliseconds / duration.inMilliseconds;
  Duration atMost(Duration d) => d < duration ~/ 4 ? d : duration ~/ 4;
  return switch (kind) {
    null => left <= atMost(const Duration(minutes: 1)),
    'rec' => watchedToTheEnd('replay', position, duration) && left <= const Duration(minutes: 5),
    'series' || 'replay' => part >= 0.85 || left <= atMost(const Duration(minutes: 3)),
    _ => part >= 0.9 || left <= atMost(const Duration(minutes: 8)),
  };
}

/// Où rouvrir un replay du fournisseur, qui ne s'ouvre qu'à une minute ronde :
/// la plus proche de [target], mais toujours du bon côté de [position], sinon
/// « +30 s » ne ferait rien ou reculerait. Null quand il n'y a plus rien de ce
/// côté.
Duration? replayMinute(Duration position, Duration target, Duration total) {
  final last = total.inMinutes > 0 ? total.inMinutes - 1 : 0;
  int minute;
  if (target > position) {
    minute = (target.inSeconds / 60).round();
    if (Duration(minutes: minute) <= position) minute++;
    if (minute > last) minute = last;
    if (Duration(minutes: minute) <= position) return null;
  } else {
    minute = target.isNegative ? 0 : target.inMinutes.clamp(0, last);
  }
  return Duration(minutes: minute);
}

/// Le flux s'est arrêté à [position] : est-ce la fin, ou une coupure ?
bool stoppedAtTheEnd(Duration position, Duration duration) =>
    duration > Duration.zero ? duration - position <= const Duration(minutes: 1) : position > const Duration(minutes: 1);
