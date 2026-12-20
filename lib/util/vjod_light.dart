/// VJOD 5.11 : les petits appareils (box SFR, Fire TV, projecteurs, ADT-3,
/// navigateur) gardent le même VJOD, sans le travail d'arrière-plan qui ne
/// gêne pas un téléphone récent mais sature leur processeur : fiche préparée
/// d'avance, pages Seerr enregistrées sur l'appareil, pastille En route
/// relue toutes les 45 s, Accueil redessiné à chaque rangée qui arrive.
///
/// Et depuis le 20/12 : une box qui annonce beaucoup de mémoire mais saccade
/// (X98 Max, projecteurs à 50 €, qui mentent souvent sur leur mémoire)
/// passe aussi en marche allégée, si VJOD mesure lui-même que l'Accueil
/// saccade. Le choix reste dans Réglages › Général › Performance.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:get_it/get_it.dart';

import '../preference/preference_constants.dart';
import '../preference/user_preferences.dart';
import 'device_performance.dart';
import 'platform_detection.dart';
import 'vjod_smoothness.dart';

/// Sous cette mémoire, une box ou une télé Android est un petit appareil.
/// 3 Go : la box SFR, les Fire TV, les projecteurs et l'ADT-3 ont 2 Go au plus.
const vjodLightTvMemoryCeilingBytes = 3221225472; // 3 Gio

/// Le choix, sans rien lire de l'appareil (testable).
///
/// « Standard » dans Réglages › Général › Performance garde tout ; « Réduit »
/// allège partout. En « Auto » : le navigateur, et une box ou une télé Android
/// de 3 Go ou moins (ou dont la mémoire n'a pas pu être lue), ou une box
/// dont VJOD a mesuré que l'Accueil saccade ([learnedSlow]).
bool vjodLightFor({
  required DevicePerformanceMode mode,
  required Map<String, dynamic> memory,
  required bool isWeb,
  required bool isTv,
  bool learnedSlow = false,
}) {
  switch (mode) {
    case DevicePerformanceMode.standard:
      return false;
    case DevicePerformanceMode.reduced:
      return true;
    case DevicePerformanceMode.auto:
      if (resolveDevicePerformanceTierFor(mode, memory) == DevicePerformanceTier.reduced) return true;
      if (isWeb) return true;
      if (!isTv) return false;
      if (learnedSlow) return true;
      final total = memory['totalMem'];
      if (total is! num || total <= 0) return true;
      return total < vjodLightTvMemoryCeilingBytes;
  }
}

/// Images regardées avant de juger l'Accueil (une dizaine de secondes
/// d'images dessinées), et au-delà desquelles une box fluide n'est plus
/// surveillée.
const vjodLightJudgeFrames = 600;
const vjodLightStopFrames = 3000;

/// Part des images saccadées (plus de 32 ms) qui fait passer en allégé. Un
/// appareil fluide en rate quelques-unes en ouvrant un écran ; à une sur
/// quatre, l'œil voit l'Accueil ramer.
const vjodLightSlowPercent = 25;

/// Le verdict de la mesure, sans rien lire de l'appareil (testable) :
/// true pour passer en allégé, false pour arrêter de surveiller (l'appareil
/// est fluide), null pour attendre encore. Seulement en « Auto », sur une
/// box ou une télé qui n'est pas déjà allégée : un téléphone qui saccade a
/// d'autres causes (économie d'énergie, appli derrière).
bool? vjodLightVerdict({
  required DevicePerformanceMode mode,
  required bool isTv,
  required bool alreadyLight,
  required int frames,
  required int slowFrames,
}) {
  if (mode != DevicePerformanceMode.auto || !isTv || alreadyLight) return false;
  if (frames < vjodLightJudgeFrames) return null;
  if (slowFrames * 100 >= frames * vjodLightSlowPercent) return true;
  if (frames >= vjodLightStopFrames) return false;
  return null;
}

/// Le verdict du manque de mémoire (testable) : à partir de deux alertes
/// d'Android dans la même utilisation, une box en « Auto » s'allège. Une
/// seule peut venir d'une autre appli qui démarre.
bool vjodLightMemoryVerdict({
  required DevicePerformanceMode mode,
  required bool isTv,
  required bool alreadyLight,
  required int warnings,
}) =>
    mode == DevicePerformanceMode.auto && isTv && !alreadyLight && warnings >= 2;

/// La ligne « À propos » sur la mémoire.
String memoryWarningsLine(int warnings) => warnings == 0
    ? 'Android n’a pas manqué de mémoire depuis le lancement.'
    : 'Android a manqué de mémoire $warnings fois depuis le lancement.';

/// Le message quand c'est la mémoire qui allège.
const vjodLightMemoryNote =
    'VJOD s’allège sur cet appareil : la mémoire manquait. '
    'Pour revenir en arrière : Réglages › Général › Performance.';

/// Les images de l'Accueil (« / » ou « /home » selon l'entrée), additionnées.
(int, int) homeSmoothnessCounts((int, int) Function(String screen) counts) {
  final a = counts('Accueil'), b = counts('/home');
  return (a.$1 + b.$1, a.$2 + b.$2);
}

/// Le nom du choix « Auto » dans Réglages, qui dit quand la mesure a allégé
/// cet appareil.
String performanceAutoLabel(String auto, {required bool learned}) =>
    learned ? '$auto · allégé ici (l’Accueil saccadait)' : auto;

/// Le message montré quand VJOD s'allège tout seul.
const vjodLightLearnedNote =
    'VJOD s’allège sur cet appareil : l’Accueil saccadait. '
    'Pour revenir en arrière : Réglages › Général › Performance.';

/// Ce que doit faire l'appareil en marche allégée.
abstract final class VjodLight {
  /// Pour les tests.
  static bool? debugOverride;

  static UserPreferences? get _prefs {
    try {
      return GetIt.instance<UserPreferences>();
    } catch (_) {
      return null;
    }
  }

  static bool get on {
    final forced = debugOverride;
    if (forced != null) return forced;
    var mode = DevicePerformanceMode.auto;
    var learned = false;
    try {
      final prefs = _prefs;
      if (prefs != null) {
        mode = prefs.get(UserPreferences.performanceMode);
        learned = prefs.get(UserPreferences.vjodLightLearned);
      }
    } catch (_) {}
    return vjodLightFor(
      mode: mode,
      memory: PlatformDetection.deviceMemory,
      isWeb: PlatformDetection.isWeb,
      isTv: PlatformDetection.isTV,
      learnedSlow: learned,
    );
  }

  /// Si l'allègement vient de la mesure (pour le dire dans Réglages).
  static bool get learned {
    try {
      return _prefs?.get(UserPreferences.vjodLightLearned) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Le choix Performance vient de changer : la mesure est oubliée, pour que
  /// « Auto » reparte de zéro et que chacun voie ce qui marche chez lui.
  static Future<void> forgetLearned() async {
    try {
      await _prefs?.set(UserPreferences.vjodLightLearned, false);
      await _prefs?.set(UserPreferences.multiviewTooHeavy, false);
    } catch (_) {}
  }

  /// Alertes « mémoire basse » d'Android depuis le lancement.
  static int memoryWarnings = 0;

  /// Les alertes, pour qui en a besoin à l'instant (la multivue).
  static final memoryPressure = StreamController<void>.broadcast();

  static _MemoryWatch? _memoryWatch;

  static void _onMemoryPressure() {
    memoryWarnings++;
    memoryPressure.add(null);
    var mode = DevicePerformanceMode.auto;
    try {
      mode = _prefs?.get(UserPreferences.performanceMode) ?? mode;
    } catch (_) {}
    if (vjodLightMemoryVerdict(
      mode: mode,
      isTv: PlatformDetection.isTV,
      alreadyLight: on,
      warnings: memoryWarnings,
    )) {
      _watch?.cancel();
      _learn(vjodLightMemoryNote);
    }
  }

  static void _learn(String note) {
    unawaited(() async {
      try {
        await _prefs?.set(UserPreferences.vjodLightLearned, true);
      } catch (_) {}
      notes.add(note);
    }());
  }

  /// Les messages à montrer à l'écran (VJOD s'allège).
  static final notes = StreamController<String>.broadcast();

  static Timer? _watch;
  static (int, int)? _start;

  /// Surveille la fluidité de l'Accueil : appelé une fois, au lancement.
  /// Les 30 premières secondes (démarrage, premières affiches) ne comptent
  /// pas. Ensuite, toutes les 30 s, le verdict tombe.
  static void watchSmoothness() {
    if (_memoryWatch == null) {
      _memoryWatch = _MemoryWatch();
      WidgetsBinding.instance.addObserver(_memoryWatch!);
    }
    if (_watch != null || !PlatformDetection.isTV || on) return;
    _watch = Timer.periodic(const Duration(seconds: 30), (_) => _check());
  }

  static void _check() {
    final now = homeSmoothnessCounts(VjodSmoothness.counts);
    final start = _start;
    if (start == null) {
      _start = now;
      return;
    }
    var mode = DevicePerformanceMode.auto;
    try {
      mode = _prefs?.get(UserPreferences.performanceMode) ?? mode;
    } catch (_) {}
    final verdict = vjodLightVerdict(
      mode: mode,
      isTv: PlatformDetection.isTV,
      alreadyLight: on,
      frames: now.$1 - start.$1,
      slowFrames: now.$2 - start.$2,
    );
    if (verdict == null) return;
    _watch?.cancel();
    if (!verdict) return;
    _learn(vjodLightLearnedNote);
  }

  /// La pastille En route : toutes les 45 s, toutes les 5 min en marche allégée.
  static Duration enRouteBadgeInterval(bool light) =>
      light ? const Duration(minutes: 5) : const Duration(seconds: 45);

  /// L'Accueil se redessine au plus une fois par ce délai pendant que les
  /// rangées arrivent (au lieu d'une fois par rangée).
  static const homeRowsBatch = Duration(milliseconds: 1500);
}

/// Reçoit l'alerte d'Android (« il manque de la mémoire ») que Flutter fait
/// suivre. Flutter vide déjà sa réserve d'images à ce moment-là.
class _MemoryWatch with WidgetsBindingObserver {
  @override
  void didHaveMemoryPressure() => VjodLight._onMemoryPressure();
}
