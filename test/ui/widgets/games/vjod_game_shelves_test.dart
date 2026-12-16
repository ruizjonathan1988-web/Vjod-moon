// VJOD 5.45 : l'onglet Jeux en rangées de jaquettes, comme Films et Séries.
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/widgets/games/vjod_game_shelves.dart';
import 'package:server_core/server_core.dart';

GameSystem sys(String id, int n) => GameSystem(id: id, name: id, core: '', gameCount: n);
VjodShelfGame g(String id, String cover) =>
    (game: GameSummary(id: id, title: id, system: 's', core: '', fileName: '$id.zip'), cover: cover);

void main() {
  test('les consoles avec des jeux, les mieux fournies d’abord, bornées', () {
    final out = vjodShelfSystems([sys('gba', 12), sys('vide', 0), sys('n64', 40), sys('nes', 12)], maxRows: 2);
    expect(out.map((s) => s.id), ['n64', 'gba']);
  });

  test('les jeux avec jaquette d’abord, ordre gardé, bornés', () {
    final out = vjodShelfGames([g('a', ''), g('b', 'http://x/b'), g('c', ''), g('d', 'http://x/d')], perRow: 3);
    expect(out.map((e) => e.game.id), ['b', 'd', 'a']);
  });

  test('une console déjà montrée ne revient pas (RomM et serveur, plateformes en double)', () {
    final seen = <String>{};
    final romm = vjodShelfDedupe([
      const GameSystem(id: '3', name: 'Sega Mega Drive/Genesis', core: 'segaMD', gameCount: 1266),
      const GameSystem(id: '9', name: 'Sega Mega Drive/Genesis', core: 'segaMD', gameCount: 1266),
      const GameSystem(id: '4', name: 'Game Boy Color', core: 'gb', gameCount: 115),
    ], seen);
    expect(romm.map((s) => s.id), ['3', '4']);
    final server = vjodShelfDedupe([
      const GameSystem(id: 'genesis-slash-megadrive', name: 'genesis-slash-megadrive', core: 'segaMD', gameCount: 1266),
      const GameSystem(id: 'gba', name: 'gba', core: 'gba', gameCount: 244),
    ], seen);
    expect(server.map((s) => s.id), ['gba']);
  });

  test('un nom de dossier du serveur devient le nom de la console', () {
    expect(vjodShelfTitle(const GameSystem(id: 'dc', name: 'dc', core: 'dc', gameCount: 40)), 'Dreamcast');
    expect(vjodShelfTitle(const GameSystem(id: '3', name: 'Sega Mega Drive/Genesis', core: 'segaMD', gameCount: 1)), 'Sega Mega Drive/Genesis');
  });

  test('la Dreamcast du serveur reçoit son émulateur, plus celui de la PS1', () {
    expect(GameSummary.fromJson({'id': '1', 'system': 'dc', 'core': 'psx'}).core, 'dc');
    expect(GameSystem.fromJson({'id': 'dc', 'name': 'dc', 'core': 'psx', 'gameCount': 40}).core, 'dc');
    expect(GameSummary.fromJson({'id': '2', 'system': 'psx', 'core': 'psx'}).core, 'psx');
  });
}
