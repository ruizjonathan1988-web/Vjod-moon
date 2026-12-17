import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/vjod_sleep_timer.dart';

void main() {
  group('VJOD 5.54 : minuterie de sommeil', () {
    test('direct : 30 min, 1 h, 1 h 30 puis non', () {
      expect(nextSleepStep(0), 30);
      expect(nextSleepStep(30), 60);
      expect(nextSleepStep(60), 90);
      expect(nextSleepStep(90), 0);
    });

    test('le libellé montre le temps qui reste', () {
      final now = DateTime(2026, 12, 17, 22);
      expect(sleepLabel(null, now), 'Minuterie de sommeil : non');
      expect(sleepLabel(now.add(const Duration(minutes: 29, seconds: 10)), now), 'Arrêt dans 30 min');
      expect(sleepLabel(now.add(const Duration(minutes: 75)), now), 'Arrêt dans 1 h 15');
    });

    test('films et séries : jusqu’à la fin de l’épisode', () {
      expect(nextVideoSleepStep(90), -1);
      expect(nextVideoSleepStep(-1), 0);
      expect(videoSleepDelay(-1, const Duration(minutes: 30), const Duration(minutes: 42)), const Duration(minutes: 12));
      expect(videoSleepDelay(-1, const Duration(minutes: 30), const Duration(minutes: 42), speed: 2), const Duration(minutes: 6));
      expect(videoSleepDelay(-1, Duration.zero, Duration.zero), isNull);
      expect(videoSleepDelay(60, Duration.zero, Duration.zero), const Duration(hours: 1));
      expect(videoSleepTip(-1), 'Arrêt à la fin de l’épisode');
      expect(videoSleepTip(90), 'Arrêt dans 1 h 30');
    });
  });
}
