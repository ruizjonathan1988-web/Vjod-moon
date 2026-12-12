import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/device_performance.dart';
import 'package:moonfin/util/games/game_weight.dart';

void main() {
  const mo = 1024 * 1024;

  group('Règle de poids', () {
    test('un gros jeu du serveur sur une petite box : mieux sur l\'appareil', () {
      expect(
        serverGameBetterOnDevice(
          sizeBytes: 650 * mo,
          tier: DevicePerformanceTier.reduced,
        ),
        isTrue,
      );
    });

    test('le seuil de 300 Mo est inclus', () {
      expect(
        serverGameBetterOnDevice(
          sizeBytes: heavyServerGameBytes,
          tier: DevicePerformanceTier.reduced,
        ),
        isTrue,
      );
      expect(
        serverGameBetterOnDevice(
          sizeBytes: heavyServerGameBytes - 1,
          tier: DevicePerformanceTier.reduced,
        ),
        isFalse,
      );
    });

    test('rien sur un appareil normal', () {
      expect(
        serverGameBetterOnDevice(
          sizeBytes: 2000 * mo,
          tier: DevicePerformanceTier.standard,
        ),
        isFalse,
      );
    });

    test('rien pour un petit jeu ou une taille inconnue', () {
      for (final size in [0, -1, 4 * mo]) {
        expect(
          serverGameBetterOnDevice(
            sizeBytes: size,
            tier: DevicePerformanceTier.reduced,
          ),
          isFalse,
          reason: '$size',
        );
      }
    });

    test('rien si le jeu est déjà sur l\'appareil', () {
      expect(
        serverGameBetterOnDevice(
          sizeBytes: 650 * mo,
          tier: DevicePerformanceTier.reduced,
          hasDeviceCopy: true,
        ),
        isFalse,
      );
    });

    test('explication en français avec la taille', () {
      expect(betterOnDeviceExplanation(650 * mo), contains('650 Mo'));
      expect(betterOnDeviceExplanation(1536 * mo), contains('1,5 Go'));
      expect(betterOnDeviceExplanation(650 * mo), contains('dossier Jeux'));
      expect(betterOnDeviceLabel, 'Mieux sur l\'appareil');
    });
  });
}
