import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/data/services/game_requests/game_request_models.dart';
import 'package:moonfin/data/services/game_requests/seerrng_games_client.dart';
import 'package:moonfin/l10n/app_localizations.dart';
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
    when(() => seerr.requests()).thenAnswer((_) async => const []);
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

  testWidgets('demandé depuis sa fiche : au retour, la jaquette le dit', (tester) async {
    await GetIt.instance.reset();
    addTearDown(GetIt.instance.reset);
    GameLists.clear();
    ThemeRegistry.setActiveById(ThemeRegistry.moonfinId);
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final server = _MockServer();
    final games = _MockGamesApi();
    final seerr = _MockSeerr();
    GetIt.instance.registerSingleton<core.MediaServerClient>(server);
    GetIt.instance.registerSingleton<SeerrngGamesClient>(seerr);
    when(() => server.gamesApi).thenReturn(games);
    when(() => games.getGames('salon', system: 'gba')).thenAnswer((_) async => const []);
    when(() => seerr.isConfigured).thenReturn(true);
    const gba = GameSystem(slug: 'gba', name: 'Game Boy Advance', group: 'retro');
    final metroid = _g('Metroid Fusion', 2);
    final wars = _g('Advance Wars', 4);
    const demande = GameRequest(
      id: 9,
      title: 'Metroid Fusion',
      status: GameRequestStatus.pending,
      catalogId: 2,
      platformSlug: 'gba',
    );
    var demandes = const <GameRequest>[];
    when(() => seerr.systems()).thenAnswer((_) async => const [gba]);
    when(() => seerr.popular(gba, limit: any(named: 'limit'))).thenAnswer((_) async => [metroid, wars]);
    when(() => seerr.requests()).thenAnswer((_) async => demandes);
    when(() => seerr.game(2, gba)).thenAnswer((_) async => metroid);
    when(() => seerr.request(metroid, gba)).thenAnswer((_) async {
      demandes = const [demande];
      return demande;
    });

    Future<void> laisserFinir() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.buildTheme(ThemeRegistry.active),
      locale: const Locale('fr'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const Scaffold(
        body: SingleChildScrollView(
          child: VjodRequestShelves(
            shelves: [
              // Une autre bibliothèque : les rangées lues sont gardées.
              VjodGameShelf(
                libraryId: 'salon',
                system: core.GameSystem(id: 'gba', name: 'gba', core: 'gba', gameCount: 1),
                games: [],
              ),
            ],
          ),
        ),
      ),
    ));
    await laisserFinir();
    expect(find.text('À DEMANDER'), findsNWidgets(2));

    await tester.tap(find.byKey(const ValueKey('ask-gba-2')));
    await laisserFinir();
    await tester.tap(find.text('Demander'));
    await laisserFinir();
    verify(() => seerr.request(metroid, gba)).called(1);
    await tester.tap(find.byType(BackButton));
    await laisserFinir();

    Finder pastille(int id, String mot) => find.descendant(
          of: find.byKey(ValueKey('ask-gba-$id')),
          matching: find.text(mot),
        );
    expect(pastille(2, 'DEMANDÉ'), findsOneWidget);
    // Celui qu'on n'a pas demandé ne change pas.
    expect(pastille(4, 'À DEMANDER'), findsOneWidget);
  });

  group('en panne', () {
    const gba = GameSystem(slug: 'gba', name: 'Game Boy Advance', group: 'retro');
    const snes = GameSystem(slug: 'snes', name: 'Super Nintendo', group: 'retro');
    const panne = GameRequestsException('SeerrNG est injoignable.');
    late _MockGamesApi games;
    late _MockSeerr seerr;

    Widget page(String library, List<String> consoles) => MaterialApp(
          theme: AppTheme.buildTheme(ThemeRegistry.active),
          home: Scaffold(
            body: SingleChildScrollView(
              child: VjodRequestShelves(shelves: [
                for (final id in consoles)
                  VjodGameShelf(
                    libraryId: library,
                    system: core.GameSystem(id: id, name: id, core: id, gameCount: 1),
                    games: const [],
                  ),
              ]),
            ),
          ),
        );

    Future<void> ouvrir(WidgetTester tester, String library, [List<String> consoles = const ['gba', 'snes']]) async {
      await GetIt.instance.reset();
      addTearDown(GetIt.instance.reset);
      GameLists.clear();
      ThemeRegistry.setActiveById(ThemeRegistry.moonfinId);
      final server = _MockServer();
      GetIt.instance.registerSingleton<core.MediaServerClient>(server);
      GetIt.instance.registerSingleton<SeerrngGamesClient>(seerr);
      when(() => server.gamesApi).thenReturn(games);
      when(() => games.getGames(library, system: any(named: 'system'))).thenAnswer((_) async => const []);
      await tester.pumpWidget(page(library, consoles));
      await tester.pump();
      await tester.pump();
    }

    setUp(() {
      games = _MockGamesApi();
      seerr = _MockSeerr();
      when(() => seerr.isConfigured).thenReturn(true);
      when(() => seerr.requests()).thenAnswer((_) async => const []);
      when(() => seerr.systems()).thenAnswer((_) async => const [gba, snes]);
      when(() => seerr.popular(gba, limit: any(named: 'limit'))).thenAnswer((_) async => [_g('Metroid Fusion', 2)]);
      when(() => seerr.popular(snes, limit: any(named: 'limit'))).thenAnswer((_) async => [_g('Chrono Trigger', 5)]);
    });

    testWidgets('SeerrNG absent : la page le dit, « Réessayer » ramène les jeux', (tester) async {
      when(() => seerr.systems()).thenAnswer((_) async => throw panne);
      await ouvrir(tester, 'panne-totale');
      expect(find.text('Impossible de charger les jeux à demander. SeerrNG est injoignable.'), findsOneWidget);

      when(() => seerr.systems()).thenAnswer((_) async => const [gba, snes]);
      await tester.tap(find.text('Réessayer'));
      await tester.pump();
      await tester.pump();
      expect(find.text('Metroid Fusion'), findsWidgets);
      expect(find.text('Réessayer'), findsNothing);
    });

    testWidgets('une console en panne : les autres restent, et le manque se dit', (tester) async {
      when(() => seerr.popular(snes, limit: any(named: 'limit'))).thenAnswer((_) async => throw panne);
      await ouvrir(tester, 'panne-partielle');
      expect(find.text('Metroid Fusion'), findsWidgets);
      expect(find.text('Certains jeux à demander n’ont pas pu être chargés.'), findsOneWidget);

      // Tout tombe au nouvel essai : la rangée déjà là ne disparaît pas.
      when(() => seerr.systems()).thenAnswer((_) async => throw panne);
      await tester.tap(find.text('Réessayer'));
      await tester.pump();
      await tester.pump();
      expect(find.text('Metroid Fusion'), findsWidgets);
      expect(find.text('Certains jeux à demander n’ont pas pu être chargés.'), findsOneWidget);
      expect(find.text('Réessayer'), findsOneWidget);
      verify(() => seerr.systems()).called(2);
    });

    testWidgets('au nouvel essai, c\'est l\'autre console qui tombe : les deux restent', (tester) async {
      when(() => seerr.popular(snes, limit: any(named: 'limit'))).thenAnswer((_) async => throw panne);
      await ouvrir(tester, 'panne-croisee');
      when(() => seerr.popular(gba, limit: any(named: 'limit'))).thenAnswer((_) async => throw panne);
      when(() => seerr.popular(snes, limit: any(named: 'limit'))).thenAnswer((_) async => [_g('Chrono Trigger', 5)]);
      await tester.tap(find.text('Réessayer'));
      await tester.pump();
      await tester.pump();
      expect(find.text('Metroid Fusion'), findsWidgets);
      expect(find.text('Chrono Trigger'), findsWidgets);
    });

    testWidgets('d\'autres consoles, en panne : les rangées d\'avant s\'en vont', (tester) async {
      await ouvrir(tester, 'change');
      expect(find.text('Metroid Fusion'), findsWidgets);
      when(() => seerr.systems()).thenAnswer((_) async => throw panne);
      await tester.pumpWidget(page('change', ['n64']));
      await tester.pump();
      await tester.pump();
      expect(find.text('Metroid Fusion'), findsNothing);
      expect(find.text('Réessayer'), findsOneWidget);
    });

    testWidgets('SeerrNG muet : pas toutes les consoles une par une avant de le dire', (tester) async {
      final all = [for (var i = 0; i < 6; i++) GameSystem(slug: 'c$i', name: 'Console $i', group: 'retro')];
      when(() => seerr.systems()).thenAnswer((_) async => all);
      var asked = 0;
      for (final s in all) {
        when(() => seerr.popular(s, limit: any(named: 'limit'))).thenAnswer((_) async {
          asked++;
          throw panne;
        });
      }
      await ouvrir(tester, 'muet', [for (final s in all) s.slug]);
      expect(asked, 2);
      expect(find.text('Impossible de charger les jeux à demander. SeerrNG est injoignable.'), findsOneWidget);
    });

    testWidgets('SeerrNG pas relié : aucun message', (tester) async {
      when(() => seerr.isConfigured).thenReturn(false);
      await ouvrir(tester, 'pas-relie');
      expect(find.text('Réessayer'), findsNothing);
    });
  });

  test('on ne propose ni un jeu qu\'on a, ni deux fois le même', () {
    final list = vjodRequestable(
      [_g('Golden Sun', 1), _g('Metroid Fusion', 2), _g('Metroid Fusion', 3), _g('Advance Wars', 4)],
      {vjodRequestKey('Golden Sun (USA)')},
    );
    expect([for (final g in list) g.igdbId], [2, 4]);
  });
}
