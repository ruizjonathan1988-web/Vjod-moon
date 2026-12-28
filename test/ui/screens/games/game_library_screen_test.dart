import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/data/services/games/local_games.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/preference_constants.dart' hide AppTheme;
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/navigation/route_lifecycle_observer.dart';
import 'package:moonfin/ui/screens/games/game_library_screen.dart';
import 'package:moonfin/ui/theme/app_theme.dart';
import 'package:moonfin/ui/widgets/bottom_nav/bottom_navbar.dart';
import 'package:moonfin/ui/widgets/game/game_system_card.dart';
import 'package:moonfin/ui/widgets/games/game_origin_filter_bar.dart';
import 'package:moonfin/ui/widgets/games/vjod_console_bar.dart';
import 'package:moonfin/ui/widgets/games/vjod_recent_games.dart';
import 'package:moonfin/ui/widgets/games/game_cartridge.dart';
import 'package:moonfin/ui/widgets/games/vjod_game_shelves.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_plank.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_widgets.dart';
import 'package:moonfin/util/games/merged_game_library.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../widgets/bottom_nav/bottom_nav_fakes.dart';

class _MockMediaServerClient extends Mock implements MediaServerClient {}

class _MockGamesApi extends Mock implements GamesApi {}

/// Les jeux de l'appareil, sans disque.
class _DeviceGames extends LocalGamesStore {
  List<LocalGame> _list = const [];

  @override
  List<LocalGame> get games => _list;

  @override
  bool get loaded => true;

  @override
  Future<void> load() async {}

  void found(LocalGame game) {
    _list = [..._list, game];
    notifyListeners();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _MockMediaServerClient client;
  late _MockGamesApi gamesApi;

  setUp(() async {
    await GetIt.instance.reset();
    SharedPreferences.setMockInitialValues(const {});
    final store = PreferenceStore();
    await store.init();
    GetIt.instance.registerSingleton<PreferenceStore>(store);
    GetIt.instance.registerSingleton<UserPreferences>(UserPreferences(store));

    client = _MockMediaServerClient();
    gamesApi = _MockGamesApi();
    when(() => client.gamesApi).thenReturn(gamesApi);
    GetIt.instance.registerSingleton<MediaServerClient>(client);
    ThemeRegistry.setActiveById(ThemeRegistry.moonfinId);
  });

  tearDown(() => GetIt.instance.reset());

  testWidgets('uses system metadata for cards, loads each shelf once', (
    tester,
  ) async {
    when(() => gamesApi.getSystems('retro')).thenAnswer(
      (_) async => const [
        GameSystem(
          id: 'nes',
          name: 'Nintendo Entertainment System',
          core: 'fceumm',
          gameCount: 12,
        ),
      ],
    );

    when(
      () => gamesApi.getGames(any(), system: any(named: 'system')),
    ).thenAnswer((_) async => const []);
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.buildTheme(ThemeRegistry.active),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const GameLibraryScreen(libraryId: 'retro'),
      ),
    );
    await tester.pump();
    await tester.pump();

    // La tuile de la console vit des métadonnées. VJOD 5.45 : la rangée de
    // jaquettes lit, elle, les jeux de la console, une seule fois, sans
    // relire les consoles.
    expect(find.text('12 items'), findsOneWidget);
    verify(() => gamesApi.getSystems('retro')).called(1);
    verify(() => gamesApi.getGames('retro', system: 'nes')).called(1);
  });

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(1280, 720),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.buildTheme(ThemeRegistry.active),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        navigatorObservers: [routeLifecycleObserver],
        home: const GameLibraryScreen(libraryId: 'retro'),
      ),
    );
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
  }

  /// Une console du serveur, avec un jeu, et une de l'appareil : le filtre
  /// Tous · Serveur · Appareil est là.
  void bothOrigins() {
    final device = _DeviceGames()
      ..found(
        LocalGame(
          id: 'local:1',
          path: '/jeux/snes/zelda.sfc',
          title: 'Zelda',
          fileName: 'zelda.sfc',
          system: 'snes',
          sizeBytes: 1,
          modified: DateTime(2026),
        ),
      );
    LocalGamesStore.instance = device;
    addTearDown(() {
      LocalGamesStore.instance = LocalGamesStore();
    });
    when(() => gamesApi.getSystems('retro')).thenAnswer(
      (_) async => const [
        GameSystem(id: 'nes', name: 'NES', core: 'fceumm', gameCount: 1),
      ],
    );
    when(
      () => gamesApi.getGames(any(), system: any(named: 'system')),
    ).thenAnswer(
      (_) async => const [
        GameSummary(
          id: 'mario',
          title: 'Mario',
          system: 'nes',
          core: 'fceumm',
          fileName: 'mario.nes',
        ),
      ],
    );
    when(
      () => gamesApi.thumbUrl(
        libraryId: any(named: 'libraryId'),
        gameId: any(named: 'gameId'),
        kind: any(named: 'kind'),
      ),
    ).thenReturn('');
  }

  testWidgets('« Appareil » : les rangées du serveur s\'en vont, « Tous » les '
      'ramène', (tester) async {
    bothOrigins();
    await open(tester);
    expect(find.byType(VjodGameShelfRow), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('game-origin-filter-device')));
    await tester.pump();
    expect(find.byType(VjodGameShelfRow), findsNothing);
    expect(find.text('Mario'), findsNothing);
    expect(find.byType(GameSystemCard), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('game-origin-filter-server')));
    await tester.pump();
    expect(find.byType(VjodGameShelfRow), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('game-origin-filter-all')));
    await tester.pump();
    expect(find.byType(VjodGameShelfRow), findsOneWidget);
  });

  testWidgets('filtre changé dans une console : l\'écran Jeux suit au retour', (
    tester,
  ) async {
    bothOrigins();
    await open(tester);
    GameOriginFilter selected() => tester
        .widget<GameOriginFilterBar>(find.byType(GameOriginFilterBar))
        .selected;
    expect(selected(), GameOriginFilter.all);

    final navigator = Navigator.of(
      tester.element(find.byType(GameLibraryScreen)),
    );
    navigator.push(
      MaterialPageRoute<void>(builder: (_) => const SizedBox()),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    saveGameOriginFilter(GameOriginFilter.device);
    navigator.pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(selected(), GameOriginFilter.device);

    // Et « Tous » est de nouveau pris du premier coup.
    await tester.tap(find.byKey(const ValueKey('game-origin-filter-all')));
    await tester.pump();
    expect(selected(), GameOriginFilter.all);
    expect(readGameOriginFilter(), GameOriginFilter.all);
  });

  testWidgets('serveur en panne : le reste s\'affiche, avec de quoi réessayer', (
    tester,
  ) async {
    await GetIt.instance<UserPreferences>().set(
      UserPreferences.vjodRecentGames,
      '[{"route":"/game/romm/1","title":"Zelda","system":"snes"}]',
    );
    var down = true;
    when(() => gamesApi.getSystems('retro')).thenAnswer((_) async {
      if (down) throw StateError('coupé');
      return const [
        GameSystem(id: 'nes', name: 'NES', core: 'fceumm', gameCount: 12),
      ];
    });
    when(
      () => gamesApi.getGames(any(), system: any(named: 'system')),
    ).thenAnswer((_) async => const []);

    await open(tester);
    expect(find.text('Les jeux du serveur ne répondent pas.'), findsOneWidget);
    expect(find.text('Zelda'), findsOneWidget);

    down = false;
    await tester.tap(find.text('Réessayer'));
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
    expect(find.text('Les jeux du serveur ne répondent pas.'), findsNothing);
    expect(find.text('12 items'), findsOneWidget);
  });

  testWidgets('trente consoles : seules les rangées proches se construisent', (
    tester,
  ) async {
    when(() => gamesApi.getSystems('retro')).thenAnswer(
      (_) async => [
        for (var i = 0; i < 30; i++)
          GameSystem(id: 's$i', name: 'Console $i', core: '', gameCount: 99 - i),
      ],
    );
    when(
      () => gamesApi.getGames(any(), system: any(named: 'system')),
    ).thenAnswer((call) async {
      final system = call.namedArguments[#system] as String;
      return [
        for (var i = 0; i < 12; i++)
          GameSummary(
            id: '$system-$i',
            title: 'Jeu $i',
            system: system,
            core: '',
            fileName: '$i.zip',
          ),
      ];
    });
    when(
      () => gamesApi.thumbUrl(
        libraryId: any(named: 'libraryId'),
        gameId: any(named: 'gameId'),
        kind: any(named: 'kind'),
      ),
    ).thenReturn('');

    await open(tester);
    final rows = tester.widgetList(
      find.byType(VjodGameShelfRow, skipOffstage: false),
    );
    expect(rows, isNotEmpty);
    expect(rows.length, lessThan(12));
    verify(
      () => gamesApi.getGames(any(), system: any(named: 'system')),
    ).called(30);
  });

  testWidgets('un jeu trouvé sur l\'appareil arrive sans rouvrir l\'écran', (
    tester,
  ) async {
    final device = _DeviceGames();
    LocalGamesStore.instance = device;
    addTearDown(() {
      LocalGamesStore.instance = LocalGamesStore();
    });
    when(() => gamesApi.getSystems('retro')).thenAnswer((_) async => const []);

    await open(tester);
    expect(find.byType(GameSystemCard), findsNothing);

    device.found(
      LocalGame(
        id: 'local:1',
        path: '/jeux/snes/zelda.sfc',
        title: 'Zelda',
        fileName: 'zelda.sfc',
        system: 'snes',
        sizeBytes: 1,
        modified: DateTime(2026),
      ),
    );
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
    expect(find.byType(GameSystemCard), findsOneWidget);
  });

  /// Deux familles sur le serveur, et une partie récente.
  Future<void> twoFamilies() async {
    await GetIt.instance<UserPreferences>().set(
      UserPreferences.vjodRecentGames,
      '[{"route":"/game/retro/zelda","title":"Zelda récent","system":"snes"}]',
    );
    when(() => gamesApi.getSystems('retro')).thenAnswer(
      (_) async => const [
        GameSystem(id: 'snes', name: 'Super Nintendo', core: 'snes9x', gameCount: 1),
        GameSystem(id: 'gb', name: 'Game Boy', core: 'gambatte', gameCount: 1),
      ],
    );
    when(
      () => gamesApi.getGames(any(), system: any(named: 'system')),
    ).thenAnswer((call) async {
      final system = call.namedArguments[#system] as String;
      return [
        GameSummary(
          id: 'jeu-$system',
          title: 'Jeu $system',
          system: system,
          core: '',
          fileName: '$system.zip',
        ),
      ];
    });
    when(
      () => gamesApi.thumbUrl(
        libraryId: any(named: 'libraryId'),
        gameId: any(named: 'gameId'),
        kind: any(named: 'kind'),
      ),
    ).thenReturn('');
  }

  testWidgets('« Portable » ne garde que ses consoles, « Toutes » ramène tout', (
    tester,
  ) async {
    await twoFamilies();
    await open(tester);
    expect(find.text('Reprendre'), findsOneWidget);
    expect(find.byType(VjodGameShelfRow), findsNWidgets(2));
    expect(find.text('8 bits'), findsNothing);

    await tester.tap(find.text('Portable'));
    await tester.pump();
    expect(find.byType(VjodGameShelfRow), findsOneWidget);
    expect(find.byType(GameSystemCard), findsOneWidget);
    expect(find.text('Reprendre'), findsNothing);
    expect(
      tester.widget<VjodGameShelfRow>(find.byType(VjodGameShelfRow)).shelf.system.id,
      'gb',
    );

    await tester.tap(find.text('Toutes'));
    await tester.pump();
    expect(find.byType(VjodGameShelfRow), findsNWidgets(2));
    expect(find.text('Reprendre'), findsOneWidget);
  });

  testWidgets('une famille absente de l\'appareil : jamais de page vide', (
    tester,
  ) async {
    bothOrigins();
    await open(tester);
    await tester.tap(find.text('8 bits'));
    await tester.pump();
    expect(find.byType(GameSystemCard), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('game-origin-filter-device')));
    await tester.pump();
    expect(find.byType(GameSystemCard), findsOneWidget);
    expect(find.text('8 bits'), findsNothing);
  });

  testWidgets('« Reprendre » dit la console du jeu', (tester) async {
    await twoFamilies();
    await open(tester);
    expect(
      find.descendant(
        of: find.byType(VjodRecentGames),
        matching: find.text('Super Nintendo'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('la deuxième ligne trie par console, et la même la rend', (
    tester,
  ) async {
    await twoFamilies();
    await open(tester);
    final gb = find.byKey(const ValueKey('console-gb'));
    await tester.tap(gb);
    await tester.pump();
    expect(find.byType(VjodGameShelfRow), findsOneWidget);
    expect(find.byType(GameSystemCard), findsOneWidget);
    expect(find.text('Reprendre'), findsNothing);
    // La ligne reste là, pour changer d'avis.
    expect(find.byKey(const ValueKey('console-snes')), findsOneWidget);

    await tester.tap(gb);
    await tester.pump();
    expect(find.byType(VjodGameShelfRow), findsNWidgets(2));
    expect(find.text('Reprendre'), findsOneWidget);

    // Changer de groupe oublie la console : jamais de page vide.
    await tester.tap(gb);
    await tester.pump();
    await tester.tap(find.text('16 bits'));
    await tester.pump();
    expect(
      tester.widget<VjodGameShelfRow>(find.byType(VjodGameShelfRow)).shelf.system.id,
      'snes',
    );
    expect(find.byType(VjodConsoleBar), findsNothing);
  });

  testWidgets('chaque jeu est dans la coque de sa console', (tester) async {
    await twoFamilies();
    await open(tester);
    final shells = [
      for (final c in tester.widgetList<GameCartridge>(find.byType(GameCartridge))) c.shell,
    ];
    expect(shells, containsAll([GameShell.snesPalSfc, GameShell.gb]));
  });

  testWidgets('à la télécommande : groupes, consoles, jeux, et retour', (
    tester,
  ) async {
    await twoFamilies();
    await open(tester);
    Focus.of(tester.element(find.text('Toutes'))).requestFocus();
    await tester.pump();
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pump(const Duration(milliseconds: 300));
    }

    bool chosen(Type type) {
      final focused = FocusManager.instance.primaryFocus!.context!;
      return focused.findAncestorWidgetOfExactType<VjodConsoleBar>() != null
          ? type == VjodConsoleBar
          : focused.findAncestorWidgetOfExactType<VjodRecentGames>() != null &&
                type == VjodRecentGames;
    }

    await press(LogicalKeyboardKey.arrowDown);
    expect(chosen(VjodConsoleBar), isTrue);
    await press(LogicalKeyboardKey.arrowDown);
    expect(chosen(VjodRecentGames), isTrue);
    // Une seule lumière, sous le jeu choisi.
    expect(find.byType(VjodPlankLight), findsOneWidget);
    await press(LogicalKeyboardKey.arrowUp);
    expect(chosen(VjodConsoleBar), isTrue);
    expect(find.byType(VjodPlankLight), findsNothing);
  });

  testWidgets('« Plus » propose de demander un jeu et de régler RomM', (
    tester,
  ) async {
    await twoFamilies();
    await open(tester);
    await tester.tap(find.byIcon(Icons.more_horiz_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Demander un jeu'), findsOneWidget);
    expect(find.text('Régler RomM'), findsOneWidget);
    // Personne d'administrateur ici.
    expect(find.text('Régler les jeux du serveur'), findsNothing);
  });

  for (final size in const [
    Size(960, 540),
    Size(1920, 1080),
    Size(344, 882),
    Size(673, 841),
    Size(841, 673),
  ]) {
    testWidgets('rien ne déborde à ${size.width.toInt()}×${size.height.toInt()}', (
      tester,
    ) async {
      await twoFamilies();
      await open(tester, size: size);
      expect(tester.takeException(), isNull);
      expect(find.text('Reprendre'), findsOneWidget);
    });
  }

  testWidgets('même en grandes lettres sur le Fold fermé', (tester) async {
    await twoFamilies();
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(tester, size: const Size(344, 882));
    expect(tester.takeException(), isNull);
  });

  // Web opens a library with go, so nothing is left to pop and the bar drops
  // the back button it infers. Pumping as home puts the screen in that state.
  testWidgets('offers a way back even with nothing to pop', (tester) async {
    when(() => gamesApi.getSystems('retro')).thenAnswer((_) async => const []);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.buildTheme(ThemeRegistry.active),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const GameLibraryScreen(libraryId: 'retro'),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(
      Navigator.of(tester.element(find.byType(GameLibraryScreen))).canPop(),
      isFalse,
    );
    expect(find.byType(BackButton), findsOneWidget);
  });

  group('avec le menu de VJOD', () {
    Future<void> openWithMenu(
      WidgetTester tester,
      NavbarPosition menu, {
      required Size size,
      bool tv = false,
    }) async {
      await GetIt.instance.reset();
      final fakes = await setUpBottomNav();
      addTearDown(tearDownBottomNav);
      GetIt.instance.registerSingleton<MediaServerClient>(client);
      await fakes.prefs.set(UserPreferences.navbarPosition, menu);
      if (tv) {
        PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
        PlatformDetection.setTvMode(true);
        addTearDown(() => PlatformDetection.setTvMode(false));
      }
      await twoFamilies();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.buildTheme(ThemeRegistry.active),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const GameLibraryScreen(libraryId: 'retro', withMenu: true),
        ),
      );
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 300));
      }
    }

    Future<void> close(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    }

    testWidgets('barre du bas : la dernière console passe au-dessus', (
      tester,
    ) async {
      await openWithMenu(tester, NavbarPosition.bottom, size: const Size(467, 737));
      await tester.drag(find.byType(ListView).first, const Offset(0, -4000));
      await tester.pump(const Duration(seconds: 1));
      final last = tester.getRect(find.byType(GameSystemCard).last);
      final bar = tester.getRect(find.byType(BottomNavbar));
      expect(last.bottom, lessThanOrEqualTo(bar.top));
      await close(tester);
    });

    testWidgets('menu à gauche sur la télé : Bas depuis une console va aux jeux', (
      tester,
    ) async {
      await openWithMenu(tester, NavbarPosition.left, size: const Size(960, 540), tv: true);
      for (final key in ['console-snes', 'console-gb']) {
        final chip = find.byKey(ValueKey(key));
        Focus.of(tester.element(find.descendant(of: chip, matching: find.byType(Text)))).requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          FocusManager.instance.primaryFocus!.context!.findAncestorWidgetOfExactType<VjodRecentGames>(),
          isNotNull,
          reason: key,
        );
      }
      await close(tester);
    });

    testWidgets('menu à gauche sur la télé : il ne couvre pas le titre', (
      tester,
    ) async {
      await openWithMenu(
        tester,
        NavbarPosition.left,
        size: const Size(1150, 647),
        tv: true,
      );
      expect(tester.getRect(find.text('JEUX')).left, greaterThan(100));
      await close(tester);
    });

    testWidgets('au doigt, chaque bouton du haut fait 48', (tester) async {
      await openWithMenu(tester, NavbarPosition.bottom, size: const Size(344, 882));
      for (final text in ['Toutes', 'Portable', 'Chercher']) {
        final target = find.ancestor(of: find.text(text), matching: find.byType(VjodFocusable));
        expect(tester.getSize(target.first).height, greaterThanOrEqualTo(48), reason: text);
      }
      await close(tester);
    });
  });
}
