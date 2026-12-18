import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/navigation/destinations.dart';
import 'package:moonfin/util/games/game_search.dart';
import 'package:server_core/server_core.dart';

GameSearchItem _item(String title, {String system = 'Mega Drive', String lib = 'serveur', String file = ''}) =>
    GameSearchItem(
      libraryId: lib,
      systemName: system,
      game: GameSummary(id: '$lib-$system-$title', title: title, system: system, core: '', fileName: file),
    );

void main() {
  final items = [
    _item('Sonic the Hedgehog'),
    _item('Sonic the Hedgehog 2'),
    _item('Super Mario Kart', system: 'Super Nintendo'),
    _item('Mario Kart 64', system: 'Nintendo 64'),
    _item('Pokémon Rouge', system: 'Game Boy'),
    _item('The Legend of Zelda', system: 'NES', file: 'zelda1.nes'),
    _item('Sonic the Hedgehog', lib: 'romm'),
  ];

  test('rien tant que rien n’est tapé', () {
    expect(searchGameItems(items, ''), isEmpty);
    expect(searchGameItems(items, '   '), isEmpty);
  });

  test('cherche dans toutes les consoles, chaque mot au début d’un mot', () {
    final titles = searchGameItems(items, 'mario kart').map((i) => i.game.title).toList();
    expect(titles, ['Mario Kart 64', 'Super Mario Kart']);
    expect(searchGameItems(items, 'art'), isEmpty);
  });

  test('accents, majuscules et nom de fichier ne comptent pas', () {
    expect(searchGameItems(items, 'POKEMON').single.game.title, 'Pokémon Rouge');
    expect(searchGameItems(items, 'zelda1').single.game.title, 'The Legend of Zelda');
  });

  test('un même jeu sur une même console n’apparaît qu’une fois, le premier gagne', () {
    final found = searchGameItems(items, 'sonic');
    expect(found.map((i) => i.game.title), ['Sonic the Hedgehog', 'Sonic the Hedgehog 2']);
    expect(found.first.libraryId, 'serveur');
  });

  test('le même titre sur deux consoles reste deux fois', () {
    final two = [_item('Tetris', system: 'Game Boy'), _item('Tetris', system: 'NES')];
    expect(searchGameItems(two, 'tetris'), hasLength(2));
  });

  test('nombre de résultats limité', () {
    final many = [for (var i = 0; i < 300; i++) _item('Jeu $i')];
    expect(searchGameItems(many, 'jeu'), hasLength(120));
    expect(searchGameItems(many, 'jeu', max: 10), hasLength(10));
  });

  test('adresse de la recherche', () {
    expect(Destinations.gameSearchOf('romm'), '/games/romm/search');
    expect(Destinations.gameSearch, '/games/:libraryId/search');
  });

  test('la page Jeux de l’appareil cherche aussi dans RomM (bogue 5.64 : « spyro » ne trouvait rien)', () {
    final local = gameSearchScope(rommLibrary: false, localLibrary: true);
    expect(local.romm, isTrue);
    expect(local.device, isTrue);
    expect(local.server, isFalse);
  });

  test('portée depuis RomM et depuis le serveur', () {
    final romm = gameSearchScope(rommLibrary: true, localLibrary: false);
    expect((romm.romm, romm.server, romm.device), (true, false, false));
    final server = gameSearchScope(rommLibrary: false, localLibrary: false);
    expect((server.romm, server.server, server.device), (true, true, true));
  });
}
