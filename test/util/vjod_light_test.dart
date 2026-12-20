import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/preference/preference_constants.dart';
import 'package:moonfin/util/device_performance.dart';
import 'package:moonfin/util/vjod_light.dart';

void main() {
  const gb = 1073741824;
  Map<String, dynamic> mem(num total, {String maker = 'SDMC', int sdk = 30}) =>
      {'totalMem': total, 'lowRam': false, 'manufacturer': maker, 'sdk': sdk};

  bool auto(Map<String, dynamic> m, {bool web = false, bool tv = false}) =>
      vjodLightFor(mode: DevicePerformanceMode.auto, memory: m, isWeb: web, isTv: tv);

  test('box SFR, ADT-3, projecteur, Fire TV (2 Go au plus) : marche allégée', () {
    expect(auto(mem(2 * gb), tv: true), isTrue);
    expect(auto(mem(1.5 * gb, maker: 'Amazon'), tv: true), isTrue);
  });

  test('box dont la mémoire n’a pas pu être lue : allégée par prudence', () {
    expect(auto(const {}, tv: true), isTrue);
  });

  test('navigateur : allégé', () {
    expect(auto(const {}, web: true), isTrue);
  });

  test('téléphone (le Fold) et grosse box : tout reste', () {
    expect(auto(mem(12 * gb)), isFalse);
    expect(auto(mem(2 * gb)), isFalse, reason: 'un téléphone n’est pas concerné par le seuil des box');
    expect(auto(mem(4 * gb), tv: true), isFalse);
  });

  test('le réglage Performance l’emporte', () {
    expect(vjodLightFor(mode: DevicePerformanceMode.standard, memory: mem(1 * gb), isWeb: true, isTv: true), isFalse);
    expect(vjodLightFor(mode: DevicePerformanceMode.reduced, memory: mem(12 * gb), isWeb: false, isTv: false), isTrue);
  });

  test('pastille En route : 5 min en marche allégée, 45 s sinon', () {
    expect(VjodLight.enRouteBadgeInterval(true), const Duration(minutes: 5));
    expect(VjodLight.enRouteBadgeInterval(false), const Duration(seconds: 45));
  });

  group('box qui saccade (X98 Max, projecteurs qui mentent sur leur mémoire)', () {
    test('une box de 4 Go mesurée saccadée passe en allégé', () {
      expect(auto(mem(4 * gb), tv: true), isFalse);
      expect(
        vjodLightFor(mode: DevicePerformanceMode.auto, memory: mem(4 * gb), isWeb: false, isTv: true, learnedSlow: true),
        isTrue,
      );
    });

    test('la mesure ne touche jamais un téléphone ni les choix Standard et Réduit', () {
      expect(
        vjodLightFor(mode: DevicePerformanceMode.auto, memory: mem(12 * gb), isWeb: false, isTv: false, learnedSlow: true),
        isFalse,
        reason: 'le Fold reste complet',
      );
      expect(
        vjodLightFor(mode: DevicePerformanceMode.standard, memory: mem(4 * gb), isWeb: false, isTv: true, learnedSlow: true),
        isFalse,
        reason: 'Standard choisi à la main l’emporte sur la mesure',
      );
    });

    bool? verdict(int frames, int slow, {DevicePerformanceMode mode = DevicePerformanceMode.auto, bool tv = true, bool light = false}) =>
        vjodLightVerdict(mode: mode, isTv: tv, alreadyLight: light, frames: frames, slowFrames: slow);

    test('trop peu d’images : on attend encore', () {
      expect(verdict(599, 599), isNull);
    });

    test('une image sur quatre saccadée : allégé', () {
      expect(verdict(600, 150), isTrue);
      expect(verdict(1000, 400), isTrue);
    });

    test('box fluide : quelques saccades n’allègent pas, et la surveillance s’arrête', () {
      expect(verdict(600, 60), isNull);
      expect(verdict(3000, 300), isFalse);
    });

    test('pas de mesure hors « Auto », sur un téléphone, ou déjà allégé', () {
      expect(verdict(1000, 900, mode: DevicePerformanceMode.standard), isFalse);
      expect(verdict(1000, 900, mode: DevicePerformanceMode.reduced), isFalse);
      expect(verdict(1000, 900, tv: false), isFalse);
      expect(verdict(1000, 900, light: true), isFalse);
    });

    test('l’Accueil compte « / » et « /home » ensemble', () {
      final c = homeSmoothnessCounts((s) => switch (s) {
            'Accueil' => (100, 10),
            '/home' => (500, 200),
            _ => (9999, 9999),
          });
      expect(c, (600, 210));
    });

    test('Réglages dit quand la mesure a allégé l’appareil', () {
      expect(performanceAutoLabel('Auto', learned: false), 'Auto');
      expect(performanceAutoLabel('Auto', learned: true), contains('allégé ici'));
      expect(vjodLightLearnedNote, contains('Réglages › Général › Performance'));
    });
  });

  test('allégé : l’interface passe au palier réduit (bandes-annonces, effets de saison, catalogue)', () {
    expect(interfaceTierFor(DevicePerformanceTier.standard, light: true), DevicePerformanceTier.reduced);
    expect(interfaceTierFor(DevicePerformanceTier.standard, light: false), DevicePerformanceTier.standard);
    expect(interfaceTierFor(DevicePerformanceTier.reduced, light: false), DevicePerformanceTier.reduced);
    expect(
      inlinePreviewAllowed(
        userEnabled: true,
        tier: interfaceTierFor(DevicePerformanceTier.standard, light: true),
      ),
      isFalse,
      reason: 'une box allégée garde l’image fixe dans le bandeau',
    );
  });

  group('mémoire qui manque', () {
    bool memo(int warnings, {DevicePerformanceMode mode = DevicePerformanceMode.auto, bool tv = true, bool light = false}) =>
        vjodLightMemoryVerdict(mode: mode, isTv: tv, alreadyLight: light, warnings: warnings);

    test('deux alertes d’Android : la box s’allège ; une seule ne suffit pas', () {
      expect(memo(1), isFalse);
      expect(memo(2), isTrue);
    });

    test('jamais sur un téléphone, hors « Auto », ou déjà allégé', () {
      expect(memo(5, tv: false), isFalse);
      expect(memo(5, mode: DevicePerformanceMode.standard), isFalse);
      expect(memo(5, light: true), isFalse);
    });

    test('« À propos » dit combien de fois la mémoire a manqué', () {
      expect(memoryWarningsLine(0), contains('n’a pas manqué'));
      expect(memoryWarningsLine(3), contains('3 fois'));
      expect(vjodLightMemoryNote, contains('Réglages › Général › Performance'));
    });
  });
}
