import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/data/services/game_requests/game_request_models.dart';
import 'package:moonfin/data/services/game_requests/seerrng_games_client.dart';
import 'package:moonfin/ui/theme/app_theme.dart';
import 'package:moonfin/ui/widgets/games/vjod_game_shelves.dart';
import 'package:moonfin/ui/widgets/games/vjod_request_shelves.dart';
import 'package:moonfin/util/games/game_lists.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:server_core/server_core.dart' as core;

class _MockServer extends Mock implements core.MediaServerClient {}

class _MockGamesApi extends Mock implements core.GamesApi {}

class _MockSeerr extends Mock implements SeerrngGamesClient {}

CatalogGame _g(String title, int id) => CatalogGame(
      igdbId: id,
      title: title,
      summary: '',
      platforms: const [],
      genres: const [],
      screenshots: const [],
    );

void main() {
  test('titres comparés sans ponctuation ni (USA)', () {
    expect(vjodRequestKey('Golden Sun (Europe)'), vjodRequestKey('golden sun'));
    expect(vjodRequestKey('Pokémon: Rubis'), isNot(''));
  });

  test('la console SeerrNG d\'une rangée', () {
    const systems = [
      GameSystem(slug: 'gba', name: 'Game Boy Advance', group: 'retro'),
      GameSystem(slug: 'snes', name: 'Super Nintendo', group: 'retro'),
    ];
    expect(vjodRequestSystemFor(systems, id: 'gba', title: 'GBA')?.slug, 'gba');
    expect(vjodRequestSystemFor(systems, id: '42', title: 'Game Boy Advance')?.slug, 'gba');
    expect(vjodRequestSystemFor(systems, id: '7', title: 'Dreamcast'), isNull);
  });

  testWidgets('un jeu qu\'on a, même loin dans la console, n\'est pas proposé', (tester) async {
    await GetIt.instance.reset();
    addTearDown(GetIt.instance.reset);
    GameLists.clear();
    ThemeRegistry.setActiveById(ThemeRegistry.moonfinId);
    final server = _MockServer();
    final games = _MockGamesApi();
    final seerr = _MockSeerr();
    GetIt.instance.registerSingleton<core.MediaServerClient>(server);
    GetIt.instance.registerSingleton<SeerrngGamesClient>(seerr);
    when(() => server.gamesApi).thenReturn(games);
    when(() => seerr.isConfigured).thenReturn(true);
    const gba = GameSystem(slug: 'gba', name: 'Game Boy Advance', group: 'retro');
    when(() => seerr.systems()).thenAnswer((_) async => const [gba]);
    when(() => seerr.popular(gba, limit: any(named: 'limit')))
        .thenAnswer((_) async => [_g('Golden Sun', 1), _g('Metroid Fusion', 2)]);
    // Le 30e jeu de la console : il ne tient pas dans la rangée de l'écran.
    when(() => games.getGames('maison', system: 'gba')).thenAnswer((_) async => [
          for (var i = 0; i < 30; i++)
            core.GameSummary(
              id: '$i',
              title: i == 29 ? 'Golden Sun (Europe)' : 'Jeu $i',
              system: 'gba',
              core: 'gba',
              fileName: '$i.gba',
            ),
        ]);

    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.buildTheme(ThemeRegistry.active),
      home: const Scaffold(
        body: SingleChildScrollView(
          child: VjodRequestShelves(
            shelves: [
              VjodGameShelf(
                libraryId: 'maison',
                system: core.GameSystem(id: 'gba', name: 'gba', core: 'gba', gameCount: 30),
                games: [],
              ),
            ],
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump();
    expect(find.text('Metroid Fusion'), findsWidgets);
    expect(find.textContaining('Golden Sun'), findsNothing);
  });

  test('on ne propose ni un jeu qu\'on a, ni deux fois le même', () {
    final list = vjodRequestable(
      [_g('Golden Sun', 1), _g('Metroid Fusion', 2), _g('Metroid Fusion', 3), _g('Advance Wars', 4)],
      {vjodRequestKey('Golden Sun (USA)')},
    );
    expect([for (final g in list) g.igdbId], [2, 4]);
  });
}
