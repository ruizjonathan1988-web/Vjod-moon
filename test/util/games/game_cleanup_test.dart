import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/games/game_cleanup.dart';

void main() {
  group('Effacement du jeu du serveur en quittant', () {
    test('effacé quand la partie est arrivée sur le serveur', () {
      expect(
        shouldForgetServerGameFile(isLocalGame: false, progressOnServer: true),
        isTrue,
      );
    });

    test('gardé si l\'envoi de la partie a échoué', () {
      expect(
        shouldForgetServerGameFile(isLocalGame: false, progressOnServer: false),
        isFalse,
      );
    });

    test('un jeu de l\'appareil n\'est jamais effacé', () {
      for (final saved in [true, false]) {
        expect(
          shouldForgetServerGameFile(isLocalGame: true, progressOnServer: saved),
          isFalse,
        );
      }
    });
  });
}
