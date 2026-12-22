/// VJOD 5.87 : Ma TV répond-elle ? Le bandeau « Ma TV fait une petite pause »
/// (ma_tv_pause_banner.dart) et les écrans de la TV suivent [MaTvHealth.down].
///
/// Une demande ratée ne suffit pas (une page lente, un Wi-Fi qui hoquette) :
/// Ma TV est revérifiée deux fois avant d'être dite en pause, puis à
/// intervalles réguliers jusqu'à son retour. Rien ne tourne tant que tout va.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

class MaTvHealth {
  MaTvHealth({
    this.firstCheck = const Duration(seconds: 3),
    this.secondCheck = const Duration(seconds: 8),
    this.whileDown = const Duration(seconds: 20),
  });

  static final MaTvHealth instance = MaTvHealth();

  final Duration firstCheck;
  final Duration secondCheck;
  final Duration whileDown;

  final ValueNotifier<bool> _down = ValueNotifier(false);

  /// Vrai quand Ma TV est en panne, confirmé.
  ValueListenable<bool> get down => _down;

  Timer? _next;
  int _missed = 0;

  /// Change à chaque réponse : une vérification partie avant ne compte plus.
  int _round = 0;

  /// Le serveur a-t-il répondu ? 502, 503 et 504 viennent de nginx, quand
  /// Ma TV est arrêtée derrière lui ; toute autre réponse vient d'elle.
  static bool isAnswer(int status) => status < 502 || status > 504;

  void answered() {
    _next?.cancel();
    _next = null;
    _missed = 0;
    _round++;
    _down.value = false;
  }

  /// Une demande est restée sans réponse ; [probe] redemande si Ma TV est là.
  void failed(Future<bool> Function() probe) {
    if (_next != null || _missed > 0 || _down.value) return;
    _schedule(probe, firstCheck);
  }

  void _schedule(Future<bool> Function() probe, Duration wait) {
    _next = Timer(wait, () async {
      final round = _round;
      var ok = false;
      try {
        ok = await probe();
      } catch (_) {
        // Pas de réponse.
      }
      if (round != _round) return;
      if (ok) {
        answered();
        return;
      }
      _missed++;
      if (_missed >= 2) _down.value = true;
      _schedule(probe, _down.value ? whileDown : secondCheck);
    });
  }
}
