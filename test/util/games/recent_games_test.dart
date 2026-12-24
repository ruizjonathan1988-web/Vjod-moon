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

  test('un jeu RomM noté avec le numéro de sa console ne le montre pas', () {
    final list = decodeRecentGames(
      '[{"route":"/game/romm/1","title":"Zelda","system":"19"},'
      '{"route":"/game/a/1","title":"Mario","system":"snes"}]',
    );
    expect([for (final g in list) g.system], ['', 'snes']);
  });

  test('Accueil : seulement les parties de la semaine, trois au plus', () {
    final now = DateTime(2026, 12, 16, 12);
    final list = [
      for (var i = 0; i < 5; i++) RecentGame(route: '/game/r/$i', title: 'Jeu $i', at: now.subtract(Duration(days: i * 2))),
      const RecentGame(route: '/game/r/x', title: 'Sans date'),
    ];
    expect([for (final g in recentGamesForHome(list, now)) g.title], ['Jeu 0', 'Jeu 1', 'Jeu 2']);
    expect(recentGamesForHome([list[4]], now), isEmpty); // 8 jours
    final back = decodeRecentGames('[{"route":"/game/a/1","title":"Zelda","at":"2026-12-15T10:00:00Z"}]');
    expect(back.single.at, DateTime.utc(2026, 12, 15, 10));
  });
}
