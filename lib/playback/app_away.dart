import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../data/services/vjod/background_playback.dart';
import '../util/platform_detection.dart';

/// Appli réduite, bouton Accueil ou télé en veille (Android) : quand le son
/// n'a pas le droit de continuer, Android reprend le lecteur vidéo. L'écran du
/// lecteur s'arrête alors lui-même ([onAway]) et rouvre au même endroit au
/// retour ([onBack]), sinon il reste noir.
///
/// La petite fenêtre (image dans l'image) n'est pas concernée : l'appli y
/// reste « inactive », pas « en pause ».
class AppAway with WidgetsBindingObserver {
  AppAway({required this.onAway, required this.onBack});

  final VoidCallback onAway;
  final VoidCallback onBack;

  bool _away = false;
  bool get isAway => _away;

  /// Le son a de nouveau le droit de jouer, appli toujours derrière (écouteurs
  /// branchés puis « Lecture » dans la notification). Vrai si c'est reparti.
  bool comeBack() {
    if (!_away || !VjodBackgroundPlayback.keepsPlaying) return false;
    _away = false;
    onBack();
    return true;
  }

  /// Le son vient de perdre le droit de jouer, ou « Arrêter » est demandé, appli
  /// déjà derrière : aucun changement d'état ne le dira.
  void goAway() {
    final state = WidgetsBinding.instance.lifecycleState;
    if (_away || (state != AppLifecycleState.paused && state != AppLifecycleState.hidden)) return;
    _away = true;
    onAway();
  }

  void attach() => WidgetsBinding.instance.addObserver(this);
  void detach() => WidgetsBinding.instance.removeObserver(this);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Sur ordinateur et dans un navigateur, une fenêtre cachée joue encore.
    if (kIsWeb || !PlatformDetection.isAndroid) return;
    switch (state) {
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        if (_away || VjodBackgroundPlayback.keepsPlaying) return;
        _away = true;
        onAway();
      case AppLifecycleState.resumed:
        if (!_away) return;
        _away = false;
        onBack();
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }
}
