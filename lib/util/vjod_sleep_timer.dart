/// VJOD 5.54 : la minuterie de sommeil du lecteur. Un appui passe à l'étape
/// suivante : 30 min, 1 h, 1 h 30, puis arrêt de la minuterie.
library;

const List<int> sleepSteps = [0, 30, 60, 90];

/// L'étape après [minutes] (0 = pas de minuterie).
int nextSleepStep(int minutes) {
  final i = sleepSteps.indexOf(minutes);
  return sleepSteps[(i < 0 ? 0 : i + 1) % sleepSteps.length];
}

/// « Minuterie : non », « Minuterie : 30 min », puis le temps qui reste.
String sleepLabel(DateTime? endsAt, DateTime now) {
  if (endsAt == null) return 'Minuterie de sommeil : non';
  final left = endsAt.difference(now);
  if (left.isNegative) return 'Minuterie de sommeil : non';
  final m = (left.inSeconds / 60).ceil();
  if (m < 60) return 'Arrêt dans $m min';
  final h = m ~/ 60, r = m % 60;
  return 'Arrêt dans $h h ${r.toString().padLeft(2, '0')}';
}

/// Le lecteur des films et séries : 30 min, 1 h, 1 h 30, « fin de
/// l'épisode » (-1), puis arrêt de la minuterie (0).
const List<int> videoSleepSteps = [0, 30, 60, 90, -1];

int nextVideoSleepStep(int step) {
  final i = videoSleepSteps.indexOf(step);
  return videoSleepSteps[(i < 0 ? 0 : i + 1) % videoSleepSteps.length];
}

/// Le temps avant l'arrêt : pour « fin de l'épisode », ce qui reste à voir
/// (à la vitesse de lecture), rien si la durée est inconnue.
Duration? videoSleepDelay(int step, Duration position, Duration duration, {double speed = 1}) {
  if (step > 0) return Duration(minutes: step);
  if (step == -1 && duration > position) {
    final s = speed <= 0 ? 1.0 : speed;
    return Duration(milliseconds: ((duration - position).inMilliseconds / s).round());
  }
  return null;
}

String videoSleepTip(int step) => switch (step) {
      0 => 'Minuterie de sommeil',
      -1 => 'Arrêt à la fin de l’épisode',
      _ => 'Arrêt dans ${step < 60 ? '$step min' : '${step ~/ 60} h${step % 60 == 0 ? '' : ' ${step % 60}'}'}',
    };
