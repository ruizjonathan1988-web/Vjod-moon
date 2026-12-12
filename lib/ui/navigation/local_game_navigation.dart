import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../data/services/games/local_games.dart';
import '../../playback/game_netplay.dart';
import '../screens/playback/native_game_player_screen.dart';
import 'destinations.dart';

/// Opens the native player on [game], a game file of this device, with no
/// server involved.
///
/// This is the entry point for the device games library:
///
/// ```dart
/// onPressed: () => openLocalGame(context, game),
/// ```
///
/// * [startFresh] skips the automatic resume from the last save state.
/// * [hardwareRenderingEnabled] mirrors the server route's `hw` switch
///   (Android's experimental EGL backend).
///
/// The game is handed over in the route's `extra`, so it opens even when
/// [LocalGamesStore] has not loaded yet; a deep link without it (after a
/// process restart) looks the id up in [LocalGamesStore.instance]. Returns
/// when the player is closed.
Future<void> openLocalGame(
  BuildContext context,
  LocalGame game, {
  bool startFresh = false,
  bool hardwareRenderingEnabled = true,
  NetplaySetup? netplay,
}) => context.push<void>(
  Destinations.localGamePlayerOf(
    game.id,
    startFresh: startFresh,
    hardwareRenderingEnabled: hardwareRenderingEnabled,
    netplay: netplay?.toQuery() ?? const {},
  ),
  extra: game,
);

/// What the [Destinations.localGamePlayer] route shows: the player on the
/// game from the route's `extra`, else the one [LocalGamesStore] knows under
/// [localGameId], else a short message.
class LocalGamePlayerRoute extends StatelessWidget {
  const LocalGamePlayerRoute({
    super.key,
    required this.localGameId,
    this.game,
    this.startFresh = false,
    this.hardwareRenderingEnabled = true,
    this.netplay,
  });

  final String localGameId;
  final LocalGame? game;
  final bool startFresh;
  final bool hardwareRenderingEnabled;
  final NetplaySetup? netplay;

  @override
  Widget build(BuildContext context) {
    final given = game;
    if (given != null) return _player(given);
    final store = LocalGamesStore.instance;
    return FutureBuilder<void>(
      future: store.load(),
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const ColoredBox(
            color: Colors.black,
            child: Center(child: CircularProgressIndicator()),
          );
        }
        final found = store.byId(localGameId);
        if (found != null) return _player(found);
        return ColoredBox(
          color: Colors.black,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    "Ce jeu n'est plus dans la liste des jeux de l'appareil.",
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white, fontSize: 20),
                  ),
                  const SizedBox(height: 24),
                  TextButton(
                    autofocus: true,
                    onPressed: () {
                      if (context.canPop()) {
                        context.pop();
                      } else {
                        context.go(Destinations.home);
                      }
                    },
                    child: const Text('Retour'),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _player(LocalGame game) => NativeGamePlayerScreen.local(
    key: ValueKey('local-game-${game.id}'),
    localGame: game,
    startFresh: startFresh,
    hardwareRenderingEnabled: hardwareRenderingEnabled,
    netplay: netplay,
  );
}
