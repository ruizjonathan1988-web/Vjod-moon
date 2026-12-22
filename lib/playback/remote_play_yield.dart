import 'package:flutter/widgets.dart';

/// VJOD 5.87 : les lecteurs de Ma TV (chaînes, films IPTV) ont leur propre
/// moteur, hors du lecteur du serveur. Quand un film envoyé depuis le
/// téléphone arrive sur la télé, ils se ferment d'abord, sinon la chaîne
/// continue dessous et les deux sons se mélangent.
class RemotePlayYield {
  RemotePlayYield._();

  static final Set<State> _players = {};

  static void attach(State player) => _players.add(player);

  static void detach(State player) => _players.remove(player);

  /// Ferme les lecteurs ouverts (et ce qui est affiché par-dessus), puis leur
  /// laisse le temps de rendre l'image et le son.
  static Future<void> closeAll() async {
    var closed = false;
    for (final player in _players.toList()) {
      if (!player.mounted) continue;
      final route = ModalRoute.of(player.context);
      if (route == null || !route.isActive) continue;
      final navigator = Navigator.of(player.context);
      navigator.popUntil((r) => r == route || r.isFirst);
      if (!route.isCurrent) continue;
      navigator.pop();
      closed = true;
    }
    if (closed) await Future<void>.delayed(const Duration(milliseconds: 500));
  }
}
