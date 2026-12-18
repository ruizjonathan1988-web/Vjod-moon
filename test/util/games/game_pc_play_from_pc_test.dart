import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/games/game_pc.dart';

void main() {
  const pcGames = [
    GamePcGame('Desktop', 0),
    GamePcGame('Steam Big Picture', 1),
    GamePcGame('The Legend of Zelda: The Wind Waker', 2),
    GamePcGame('Super Mario Sunshine', 3),
    GamePcGame('Mario Kart Double Dash!!', 4),
    GamePcGame('Pokémon Colosseum', 5),
  ];

  group('petites box : jeu correspondant sur le PC', () {
    test('même titre, malgré la région, la casse et la ponctuation', () {
      expect(matchGamePcGame('Super Mario Sunshine (Europe)', pcGames)?.index, 3);
      expect(matchGamePcGame('the legend of zelda - the wind waker [!]', pcGames)?.index, 2);
    });

    test('accents ignorés', () {
      expect(matchGamePcGame('Pokemon Colosseum (USA)', pcGames)?.index, 5);
    });

    test('un titre qui contient l\'autre', () {
      expect(matchGamePcGame('Mario Kart: Double Dash', pcGames)?.index, 4);
      expect(matchGamePcGame('Wind Waker', pcGames)?.index, 2);
    });

    test('rien de proche : pas de jeu', () {
      expect(matchGamePcGame('Metroid Prime', pcGames), isNull);
      expect(matchGamePcGame('', pcGames), isNull);
      expect(matchGamePcGame('Zelda', const []), isNull);
    });

    test('un mot trop court ne suffit pas', () {
      expect(matchGamePcGame('Dash', const [GamePcGame('Das', 0)]), isNull);
    });
  });

  group('petites box : bouton « Jouer depuis le PC »', () {
    test('seulement quand tout est réuni', () {
      expect(
        offerPlayFromPc(tooHeavyHere: true, pcConfigured: true, pcAllowed: true, android: true),
        isTrue,
      );
      expect(
        offerPlayFromPc(tooHeavyHere: false, pcConfigured: true, pcAllowed: true, android: true),
        isFalse,
      );
      expect(
        offerPlayFromPc(tooHeavyHere: true, pcConfigured: false, pcAllowed: true, android: true),
        isFalse,
      );
      expect(
        offerPlayFromPc(tooHeavyHere: true, pcConfigured: true, pcAllowed: false, android: true),
        isFalse,
      );
      expect(
        offerPlayFromPc(tooHeavyHere: true, pcConfigured: true, pcAllowed: true, android: false),
        isFalse,
      );
    });
  });
}
