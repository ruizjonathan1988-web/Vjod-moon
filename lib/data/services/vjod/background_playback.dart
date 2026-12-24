// VJOD 4.17: a Ma TV channel or an IPTV film keeps playing with the screen
// off or the app reduced (phone and tablet, Android). While a VJOD player is
// open, a media notification (Pause / Lecture, Arrêter) keeps the app alive
// with the Wi-Fi awake; Moonfin's lifecycle handler then leaves the player
// alone instead of releasing it when the app goes to the background.
//
// The notification is started with the player, in the foreground: Android
// does not allow it to start once the app is already in the background.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';

import '../../../util/platform_detection.dart';

/// VJOD 5.55 : comme YouTube, la lecture en arrière-plan se règle en trois
/// choix : toujours, seulement avec des écouteurs (ou une enceinte), jamais.
enum VjodBackgroundMode { always, headphones, off }

/// Le son peut-il continuer appli réduite ou écran éteint ?
bool backgroundSoundAllowed(VjodBackgroundMode mode, {required bool headphones}) => switch (mode) {
      VjodBackgroundMode.always => true,
      VjodBackgroundMode.headphones => headphones,
      VjodBackgroundMode.off => false,
    };

/// Le mode suivant, pour la ligne des réglages (un appui = le choix suivant).
VjodBackgroundMode nextBackgroundMode(VjodBackgroundMode m) =>
    VjodBackgroundMode.values[(m.index + 1) % VjodBackgroundMode.values.length];

class VjodBackgroundPlayback {
  VjodBackgroundPlayback._();

  static const modeKey = 'vjod_background_mode';
  static bool _headphones = false;

  /// Des écouteurs (filaires, Bluetooth, USB) ou une enceinte sont branchés.
  static bool get headphones => _headphones;

  static const _channel = MethodChannel('vjod/background');
  static const prefKey = 'vjod_background_playback';

  static Object? _owner;
  static void Function(String command)? _onCommand;
  static bool _bound = false;
  static String _title = '';
  static String _text = '';
  static bool _playing = true;
  static bool _awake = false;

  /// À la fin du texte : en pause, mais le téléphone doit rester éveillé
  /// (invisible à l'écran ; lu par VjodPlaybackService).
  static const _awakeMark = '\u200B';

  /// Whether this device may play on in the background (phone or tablet on
  /// Android; set per device, on by default).
  static bool get supported => !kIsWeb && PlatformDetection.isAndroid && !PlatformDetection.isTV;

  static VjodBackgroundMode get mode {
    if (!supported) return VjodBackgroundMode.off;
    final getIt = GetIt.instance;
    if (!getIt.isRegistered<PreferenceStore>()) return VjodBackgroundMode.always;
    try {
      final store = getIt<PreferenceStore>();
      final saved = store.getString(modeKey);
      for (final m in VjodBackgroundMode.values) {
        if (m.name == saved) return m;
      }
      // Avant la 5.55 : un simple interrupteur.
      return (store.getBool(prefKey) ?? true) ? VjodBackgroundMode.always : VjodBackgroundMode.off;
    } catch (_) {
      return VjodBackgroundMode.always;
    }
  }

  static Future<void> setMode(VjodBackgroundMode m) async {
    final getIt = GetIt.instance;
    if (getIt.isRegistered<PreferenceStore>()) {
      await getIt<PreferenceStore>().setString(modeKey, m.name);
      await getIt<PreferenceStore>().setBool(prefKey, m != VjodBackgroundMode.off);
    }
    if (m == VjodBackgroundMode.off && _owner != null) await _stopNative();
  }

  static bool get enabled => mode != VjodBackgroundMode.off;

  static Future<void> setEnabled(bool on) => setMode(on ? VjodBackgroundMode.always : VjodBackgroundMode.off);

  /// Le son a le droit de continuer maintenant (selon le mode et les écouteurs).
  static bool get allowsSoundNow => backgroundSoundAllowed(mode, headphones: _headphones);

  /// Whether a VJOD player is open with background playback on: Moonfin's
  /// lifecycle handler must not release the player then.
  static bool get keepsPlaying => _owner != null && allowsSoundNow;

  /// A VJOD player opens: [onCommand] receives `playPause` and `stop` from
  /// the notification.
  static Future<void> start(
    Object owner, {
    required String title,
    String text = '',
    required void Function(String command) onCommand,
  }) async {
    if (!enabled) return;
    _owner = owner;
    _onCommand = onCommand;
    _title = title;
    _text = text;
    if (!_bound) {
      _bound = true;
      _channel.setMethodCallHandler((call) async {
        switch (call.method) {
          case 'command':
            _onCommand?.call('${call.arguments}');
          case 'headphones':
            _headphones = call.arguments == true;
          case 'noisy':
            // Écouteurs débranchés : pause, comme YouTube.
            _onCommand?.call('pause');
        }
        return null;
      });
      try {
        _headphones = await _channel.invokeMethod<bool>('headphones') ?? false;
      } catch (_) {}
      WidgetsBinding.instance.addObserver(_Lifecycle());
    }
    await _send(playing: true);
  }

  /// The channel changed, or the picture was paused or resumed ([playing] left
  /// out: no change). The service lets the processor and the Wi-Fi sleep while
  /// paused, unless [awake] (a paused channel asks Ma TV to keep what follows).
  static Future<void> update(Object owner, {String? title, String? text, bool? playing, bool awake = false}) async {
    if (!identical(owner, _owner) || !enabled) return;
    final changed = (title != null && title != _title) || (text != null && text != _text) ||
        (playing != null && (playing != _playing || awake != _awake));
    _title = title ?? _title;
    _text = text ?? _text;
    if (playing != null) _awake = awake;
    if (changed) await _send(playing: playing ?? _playing);
  }

  /// The player closes.
  static Future<void> stop(Object owner) async {
    if (!identical(owner, _owner)) return;
    _owner = null;
    _onCommand = null;
    await _stopNative();
  }

  static Future<void> _send({required bool playing}) async {
    _playing = playing;
    try {
      await _channel.invokeMethod<bool>('start', {
        'title': _title,
        'text': !playing && _awake ? '$_text$_awakeMark' : _text,
        'playing': playing,
      });
    } catch (_) {}
  }

  static Future<void> _stopNative() async {
    try {
      await _channel.invokeMethod<bool>('stop');
    } catch (_) {}
  }
}

/// Appli réduite ou écran éteint alors que le son n'a pas le droit de
/// continuer (mode « Jamais », ou « Avec écouteurs » sans écouteurs) : pause.
/// La petite fenêtre (image dans l'image) n'est pas concernée : l'appli y
/// reste « inactive », pas « en pause ».
class _Lifecycle with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.paused && state != AppLifecycleState.hidden) return;
    if (VjodBackgroundPlayback._owner == null || VjodBackgroundPlayback.allowsSoundNow) return;
    // Après tous les autres observateurs : un lecteur qui s'arrête lui-même
    // (AppAway) doit l'avoir su d'abord, quel que soit l'ordre d'inscription.
    scheduleMicrotask(() => VjodBackgroundPlayback._onCommand?.call('pause'));
  }
}
