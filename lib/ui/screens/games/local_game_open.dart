import 'package:flutter/material.dart';

import '../../../data/services/games/local_games.dart';

/// Starts a game stored on the device.
typedef LocalGameOpener = Future<void> Function(BuildContext, LocalGame);

/// The single way the games library starts a device game. The player wires
/// its own function here (see the « le lecteur lance un jeu local » work);
/// until then a message says it is coming.
LocalGameOpener localGameOpener = _notReady;

Future<void> _notReady(BuildContext context, LocalGame game) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  messenger?.showSnackBar(
    const SnackBar(
      content: Text('Lancement des jeux de l\'appareil bientôt disponible'),
    ),
  );
}
