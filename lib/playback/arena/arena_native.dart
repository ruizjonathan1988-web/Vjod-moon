import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// VJOD 5.89 : ce que l'Arena demande à Android (VjodArena.kt) : une petite
/// image du jeu en cours, et la voix de Pop. Ailleurs, ni l'une ni l'autre :
/// les tournois marchent, sans la chaîne ni la voix.
class ArenaNative {
  const ArenaNative([this._channel = const MethodChannel('vjod/arena')]);

  final MethodChannel _channel;

  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// L'image du jeu en JPEG, [width] pixels de large ; null si l'appareil ne
  /// sait pas la prendre.
  Future<Uint8List?> frame({required int width, required double aspect}) async {
    if (!supported) return null;
    try {
      return await _channel
          .invokeMethod<Uint8List>('frame', {
            'width': width,
            'height': (width / aspect).round().clamp(16, width * 2),
          })
          .timeout(const Duration(seconds: 3));
    } catch (_) {
      return null;
    }
  }

  Future<void> speak(String text) => _quiet('speak', {'text': text});
  Future<void> hush() => _quiet('hush');

  Future<void> _quiet(String method, [Object? args]) async {
    if (!supported) return;
    try {
      await _channel.invokeMethod<void>(method, args);
    } catch (_) {
      // Pas de voix sur cet appareil : le texte reste à l'écran.
    }
  }
}
