// VJOD : relais Ma TV d'un film du serveur bloqué.
//
// Un film du serveur qui ne montre rien au bout de 20 s (la seedbox convertit
// le fichier trop lentement pour cet appareil, par exemple), ou qui reste
// bloqué 20 s en pleine lecture, est repris par Ma TV : dans une langue du
// profil (le français sinon), à la qualité de l'écran, à la même minute.
// Seulement quand Ma TV a le film : sans copie, rien ne change.

import '../data/services/vjod/xtream_catalog.dart';

class ServerFilmRescue {
  /// Le temps laissé au serveur avant de passer à Ma TV.
  static const wait = Duration(seconds: 20);

  static String? _armedId;
  static String? _requestedId;
  static Duration _requestedAt = Duration.zero;

  /// « Lire » sur un film du serveur qui a une copie Ma TV : le lecteur peut
  /// demander le relais pour [itemId].
  static void arm(String itemId) {
    _armedId = itemId;
    _requestedId = null;
    _requestedAt = Duration.zero;
  }

  /// Le lecteur surveille [itemId] (armé, relais pas encore demandé).
  static bool isArmed(String? itemId) =>
      itemId != null && itemId == _armedId && _requestedId == null;

  /// Le lecteur abandonne le serveur pour [itemId], arrêté à [position].
  static void request(String itemId, Duration position) {
    if (!isArmed(itemId)) return;
    _requestedId = itemId;
    _requestedAt = position;
  }

  /// Une fois le lecteur fermé : la minute où reprendre par Ma TV quand le
  /// relais a été demandé pour [itemId], sinon null. Désarme toujours.
  static Duration? take(String itemId) {
    final asked = _armedId == itemId && _requestedId == itemId;
    final at = _requestedAt;
    _armedId = null;
    _requestedId = null;
    _requestedAt = Duration.zero;
    return asked ? at : null;
  }

  /// La copie Ma TV qui prend le relais : un film dans une langue du profil
  /// ([preferred], le français quand le profil n'en a pas), sinon null.
  static XtreamTitle? copyFor(List<XtreamTitle> copies, List<String> preferred) {
    final wanted = preferred.isEmpty ? const ['FR'] : preferred;
    for (final c in copies) {
      if (c.kind == XtreamKind.movie && isPreferredLanguage(c.tag, wanted)) return c;
    }
    return null;
  }

  static void resetForTest() {
    _armedId = null;
    _requestedId = null;
    _requestedAt = Duration.zero;
  }
}

/// Dit quand un lecteur qui attend (démarrage, chargement) n'a rien fait
/// avancer depuis [wait]. Appelée toutes les deux secondes environ.
class StuckWatch {
  StuckWatch({this.wait = ServerFilmRescue.wait});

  final Duration wait;

  /// Moins que ça entre deux relevés : la lecture n'avance pas.
  static const moved = Duration(milliseconds: 500);

  DateTime? _since;
  Duration? _last;

  /// [waiting] : le lecteur démarre ou charge (pas une pause voulue).
  bool observe(DateTime now, Duration position, {required bool waiting}) {
    final last = _last;
    _last = position;
    final advanced = last != null && (position - last).abs() >= moved;
    if (!waiting || advanced) {
      _since = null;
      return false;
    }
    final since = _since ??= now;
    return now.difference(since) >= wait;
  }

  void reset() {
    _since = null;
    _last = null;
  }
}
