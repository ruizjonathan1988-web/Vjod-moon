// VJOD 5.58 : « Jouer à deux en ligne » seulement sur les jeux qui se jouent
// à plusieurs ; le bouton reste quand on ne sait pas.
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/playback/game_netplay.dart';
import 'package:moonfin/util/games/romm.dart';

void main() {
  test('le bouton suit le nombre de joueurs', () {
    expect(netplayFitsPlayers(1), isFalse);
    expect(netplayFitsPlayers(2), isTrue);
    expect(netplayFitsPlayers(4), isTrue);
    expect(netplayFitsPlayers(null), isTrue);
  });

  test('nombre de joueurs d\'un jeu RomM', () {
    expect(rommPlayers(const [], '1-2'), 2);
    expect(rommPlayers(const [], '1-4'), 4);
    // « 1 » est la valeur par défaut de RomM : elle ne prouve rien.
    expect(rommPlayers(const [], '1'), isNull);
    expect(rommPlayers(const [], ''), isNull);
    expect(rommPlayers(const ['Single player'], '1'), 1);
    expect(rommPlayers(const ['Single player', 'Multiplayer'], '1'), 2);
    expect(rommPlayers(const ['Co-operative'], ''), 2);
    expect(rommPlayers(const ['Split screen'], ''), 2);
  });

  test('la fiche RomM porte le nombre de joueurs', () {
    final rom = RommRom.fromJson({
      'id': 7,
      'platform_id': 1,
      'fs_name': 'sf2.sfc',
      'metadatum': {
        'game_modes': ['Single player', 'Multiplayer'],
        'player_count': '1-2',
      },
    });
    expect(rom.toDetail().players, 2);
    final solo = RommRom.fromJson({
      'id': 8,
      'platform_id': 1,
      'fs_name': 'zelda.sfc',
      'metadatum': {'game_modes': ['Single player'], 'player_count': '1'},
    });
    expect(solo.toDetail().players, 1);
  });
}
