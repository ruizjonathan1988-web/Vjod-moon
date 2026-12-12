import 'package:flutter/material.dart';

import '../../../data/services/games/local_games.dart';
import '../../navigation/local_game_navigation.dart';

/// Starts a game stored on the device.
typedef LocalGameOpener = Future<void> Function(BuildContext, LocalGame);

/// The single way the games library starts a device game: the device game
/// player (see [openLocalGame]). Tests can swap it.
LocalGameOpener localGameOpener = (c, g) => openLocalGame(c, g);
