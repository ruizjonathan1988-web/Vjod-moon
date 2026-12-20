// Multiview (VJOD 4.7): two live channels side by side, four on a computer.
//
// Only where it can't slow the device down: never on a Fire TV, never in the
// light mode (reduced tier), never on the Mac or the iPad (Moonfin's Apple
// player plays one video at a time). Each extra channel takes one connection
// at the provider, which is why it stays at two outside a computer.
//
// VJOD 20/12 : une box allégée peut l'essayer. Si elle ne tient pas (VJOD
// fermé par Android en pleine multivue, mémoire qui manque, images
// saccadées), la multivue est retirée de cet appareil et VJOD le dit. Changer
// le réglage Performance permet de réessayer.
import 'package:device_info_plus/device_info_plus.dart';
import 'package:get_it/get_it.dart';

import '../../../preference/user_preferences.dart';
import '../../../util/device_performance.dart';
import '../../../util/platform_detection.dart';
import '../../../util/vjod_light.dart';

/// How many tiles this device may show; 0 hides Multiview.
int multiviewTilesFor({
  required bool web,
  required bool android,
  required bool desktop,
  required bool apple,
  required bool reduced,
  String manufacturer = '',
  bool tooHeavy = false,
}) {
  if (reduced || apple || tooHeavy) return 0;
  if (manufacturer.trim().toLowerCase() == 'amazon') return 0;
  if (web) return 2;
  if (desktop) return 4;
  if (android) return 2;
  return 0;
}

/// Si la multivue rame (testable) : sur au moins [vjodLightJudgeFrames]
/// images, une sur quatre saccadée, comme pour l'Accueil.
bool multiviewStruggles({required int frames, required int slowFrames}) =>
    frames >= vjodLightJudgeFrames && slowFrames * 100 >= frames * vjodLightSlowPercent;

/// Le message quand la multivue est retirée.
const multiviewTooHeavyNote =
    'Multivue retirée : elle était trop lourde pour cet appareil. '
    'Pour la réessayer : Réglages › Général › Performance.';

class MaTvMultiview {
  static int? _tiles;

  static UserPreferences? get _prefs {
    final getIt = GetIt.instance;
    return getIt.isRegistered<UserPreferences>() ? getIt<UserPreferences>() : null;
  }

  /// Une multivue à plusieurs chaînes s'ouvre ([open] vrai) ou se ferme.
  /// Retenu sur l'appareil : si VJOD est fermé entre les deux, c'est que
  /// la multivue ne tenait pas.
  static Future<void> setOpen(bool open) async {
    try {
      await _prefs?.set(UserPreferences.multiviewOpen, open);
    } catch (_) {}
  }

  /// La multivue ne tient pas ici : retirée de l'appareil, et dit à l'écran.
  static Future<void> tooHeavy() async {
    _tiles = 0;
    try {
      await _prefs?.set(UserPreferences.multiviewTooHeavy, true);
      await _prefs?.set(UserPreferences.multiviewOpen, false);
    } catch (_) {}
    VjodLight.notes.add(multiviewTooHeavyNote);
  }

  /// The answer for this device, once [resolve] has run (0 before).
  static int get tiles => _tiles ?? 0;

  /// Reads what's needed (the maker, on Android) once per launch.
  static Future<int> resolve() async {
    final known = _tiles;
    if (known != null) return known;
    var maker = '';
    if (PlatformDetection.isAndroid) {
      try {
        maker = (await DeviceInfoPlugin().androidInfo).manufacturer;
      } catch (_) {
        // Unknown maker: treated as not a Fire TV; the tier still applies.
      }
    }
    final prefs = _prefs;
    final reduced = prefs != null &&
        prefs.resolveDevicePerformanceTier() == DevicePerformanceTier.reduced;
    var heavy = false;
    try {
      if (prefs != null) {
        heavy = prefs.get(UserPreferences.multiviewTooHeavy);
        if (prefs.get(UserPreferences.multiviewOpen)) {
          // VJOD a été fermé en pleine multivue la dernière fois.
          heavy = true;
          await prefs.set(UserPreferences.multiviewOpen, false);
          await prefs.set(UserPreferences.multiviewTooHeavy, true);
        }
      }
    } catch (_) {}
    return _tiles = multiviewTilesFor(
      web: PlatformDetection.isWeb,
      android: PlatformDetection.isAndroid,
      desktop: PlatformDetection.isWindows || PlatformDetection.isLinux,
      apple: PlatformDetection.isApple,
      reduced: reduced,
      manufacturer: maker,
      tooHeavy: heavy,
    );
  }
}
