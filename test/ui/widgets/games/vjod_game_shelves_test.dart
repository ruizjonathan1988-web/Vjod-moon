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
}
