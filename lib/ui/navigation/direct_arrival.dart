import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import '../../util/platform_detection.dart';
import '../../util/vjod_light.dart';
import 'destinations.dart';

/// Après l'ouverture de VJOD ou le choix du profil, l'Accueil se montre d'un coup sur une box et sur
/// un petit appareil. Le fondu et le zoom de la page entière redessinent tout
/// l'écran à chaque image, au moment où l'Accueil se construit et reçoit ses
/// affiches : c'est là que ça saccadait. Les autres changements de page gardent
/// la vitesse choisie dans Réglages.
abstract final class DirectArrival {
  static bool _pending = false;

  /// Les pages arrivées ainsi le restent, sinon leur animation repartirait au
  /// premier changement.
  static final _routes = Expando<bool>();

  /// Va à l'Accueil depuis un écran d'avant l'Accueil (profil, connexion,
  /// premiers réglages).
  static void goHome(BuildContext context) {
    prepare(Destinations.home);
    context.go(Destinations.home);
  }

  /// À appeler juste avant d'aller à [location].
  static void prepare(String location) {
    _pending = location == Destinations.home &&
        (PlatformDetection.isTV || VjodLight.on);
  }

  /// Si [route] est l'Accueil que [prepare] annonçait.
  static bool of(Route<Object?> route) {
    if (_routes[route] ?? false) return true;
    if (!_pending || route.settings.name != Destinations.home) return false;
    _pending = false;
    _routes[route] = true;
    return true;
  }
}
