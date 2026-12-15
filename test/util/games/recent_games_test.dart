import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/games/recent_games.dart';

void main() {
  const zelda = RecentGame(route: '/game/retro/1', title: 'Zelda', system: 'snes');
  const mario = RecentGame(route: '/game/retro/2', title: 'Mario', system: 'nes');

  test('le dernier jeu lancé passe en tête, sans doublon', () {
    final list = pushRecentGame(pushRecentGame([zelda], mario), zelda);
    expect([for (final g in list) g.title], ['Zelda', 'Mario']);
  });

  test('on en garde huit au plus', () {
    var list = <RecentGame>[];
    for (var i = 0; i < 12; i++) {
      list = pushRecentGame(list, RecentGame(route: '/game/r/$i', title: 'Jeu $i'));
    }
    expect(list.length, recentGamesKept);
    expect(list.first.title, 'Jeu 11');
  });

  test('un texte abîmé donne une liste vide', () {
    expect(decodeRecentGames('pas du json'), isEmpty);
    expect(decodeRecentGames('[{"route":"","title":"x"}]'), isEmpty);
    expect(decodeRecentGames('[{"route":"/game/a/1","title":"Zelda","system":"snes"}]').single.title, 'Zelda');
  });
}
