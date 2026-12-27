import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/widgets/games/game_cartridge.dart';
import 'package:moonfin/ui/widgets/games/vjod_recent_games.dart';

void main() {
  group('famille d\'une console', () {
    void family(GameFamily expected, List<String> names) {
      for (final name in names) {
        test('$name : ${expected.label}', () {
          expect(gameFamilyOf(name: name), expected);
        });
      }
    }

    family(GameFamily.sixteen, [
      'Super Nintendo Entertainment System',
      'Super Famicom',
      'SNES',
      'Mega Drive',
      'Sega Genesis',
      'PC Engine',
    ]);
    family(GameFamily.eight, [
      'Nintendo Entertainment System',
      'NES',
      'Famicom',
      'Sega Master System',
      'Atari 2600',
    ]);
    family(GameFamily.portable, [
      'Game Boy',
      'Game Boy Advance',
      'Game Gear',
      'Nintendo DS',
      'Neo Geo Pocket Color',
      'WonderSwan',
    ]);
    family(GameFamily.disc, [
      'PlayStation',
      'PlayStation Portable',
      'PC Engine CD',
      'Sega Mega-CD',
      'Dreamcast',
      'GameCube',
    ]);
    family(GameFamily.other, ['Arcade', 'Nintendo 64', 'DOS', '']);

    test('le nom court du serveur suffit', () {
      expect(gameFamilyOf(id: 'snes'), GameFamily.sixteen);
      expect(gameFamilyOf(id: 'nes'), GameFamily.eight);
      expect(gameFamilyOf(id: 'gba'), GameFamily.portable);
      expect(gameFamilyOf(id: 'psx'), GameFamily.disc);
    });
  });

  test('« Reprendre » lit la bibliothèque et le jeu dans l\'adresse', () {
    expect(recentGameIds('/game/romm/12'), (libraryId: 'romm', gameId: '12'));
    expect(recentGameIds('/game/a%20b/local%3A1'), (libraryId: 'a b', gameId: 'local:1'));
    for (final bad in ['', '/game/romm', '/game//1', '/film/romm/1', '/game/a/b/c', '::%']) {
      expect(recentGameIds(bad), isNull, reason: bad);
    }
  });
}
