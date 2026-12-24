import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/preference/preference_constants.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/navigation/app_router.dart';
import 'package:moonfin/ui/screens/playback/game_playback_ui.dart';
import 'package:moonfin/util/games/game_exit_notice.dart';
import 'package:moonfin/util/games/romm.dart';
import 'package:moonfin/util/games/romm_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('game orientation', () {
    test('maps each choice to the device orientations it allows', () {
      expect(deviceOrientationsFor(GamePlaybackOrientation.landscape), [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      expect(deviceOrientationsFor(GamePlaybackOrientation.portrait), [
        DeviceOrientation.portraitUp,
      ]);
      expect(
        deviceOrientationsFor(GamePlaybackOrientation.auto),
        DeviceOrientation.values,
      );
    });

    test('is landscape without preferences and stored otherwise', () async {
      expect(
        currentGamePlaybackOrientation(),
        GamePlaybackOrientation.landscape,
      );
      SharedPreferences.setMockInitialValues({
        'pref_game_playback_orientation': 'portrait',
      });
      final store = PreferenceStore();
      await store.init();
      GetIt.instance.registerSingleton<PreferenceStore>(store);
      GetIt.instance.registerSingleton<UserPreferences>(UserPreferences(store));
      addTearDown(GetIt.instance.reset);
      expect(
        currentGamePlaybackOrientation(),
        GamePlaybackOrientation.portrait,
      );
      await saveGamePlaybackOrientation(GamePlaybackOrientation.auto);
      expect(currentGamePlaybackOrientation(), GamePlaybackOrientation.auto);
    });
  });

  group('wrapGamePlaybackMenuSelection', () {
    test('wraps forward and backward through index-driven menus', () {
      expect(wrapGamePlaybackMenuSelection(2, 1, 3), 0);
      expect(wrapGamePlaybackMenuSelection(0, -1, 3), 2);
      expect(wrapGamePlaybackMenuSelection(1, 7, 3), 2);
    });

    test('keeps an empty menu on its safe default index', () {
      expect(wrapGamePlaybackMenuSelection(4, -1, 0), 0);
    });
  });

  group('la fin d\'une sauvegarde laissée en route', () {
    // Comme dans l'appli : la page, sous le calque des notifications.
    Future<void> montrer(WidgetTester tester) => tester.pumpWidget(
      MaterialApp(
        navigatorKey: appRouter.routerDelegate.navigatorKey,
        builder: (_, child) =>
            Overlay(initialEntries: [OverlayEntry(builder: (_) => child!)]),
        home: const Text('accueil'),
      ),
    );

    testWidgets('écran encore là : la fiche du jeu la dira', (tester) async {
      await montrer(tester);
      sayLateSaveEnd(gameId: 'g', saved: true, romm: false, gone: false);
      expect(GameExitNotice.take('g'), isNull);
      sayLateSaveEnd(
        gameId: 'g',
        saved: false,
        romm: false,
        gone: false,
        failure: 'Raté.',
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('sauvegardée'), findsNothing);
      expect(GameExitNotice.take('g'), 'Raté.');
    });

    testWidgets('écran parti : dite par-dessus la page, sauf si tout va bien', (
      tester,
    ) async {
      await montrer(tester);
      sayLateSaveEnd(gameId: 'g', saved: true, romm: false, gone: true);
      await tester.pumpAndSettle();
      expect(find.text('Jeux'), findsNothing);

      sayLateSaveEnd(gameId: 'g', saved: false, romm: false, gone: true);
      await tester.pumpAndSettle();
      expect(
        find.text('Ta partie n\'a pas pu être sauvegardée.'),
        findsOneWidget,
      );
      expect(GameExitNotice.take('g'), isNull);
      await tester.pump(const Duration(seconds: 8));
      await tester.pumpAndSettle();
    });

    testWidgets('écran parti, partie gardée ici faute de RomM : dite une fois', (
      tester,
    ) async {
      addTearDown(() => RommGamesApi.lastSaveKeptHere = false);
      await montrer(tester);
      RommGamesApi.lastSaveKeptHere = true;
      sayLateSaveEnd(gameId: '7', saved: true, romm: true, gone: true);
      await tester.pumpAndSettle();
      expect(find.text(rommSaveKeptMessage), findsOneWidget);
      expect(RommGamesApi.takeKeptNotice(), isNull);
      await tester.pump(const Duration(seconds: 8));
      await tester.pumpAndSettle();
    });
  });

  testWidgets('scroll helper reveals a selected row', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 100,
            child: ListView.builder(
              controller: controller,
              itemExtent: 20,
              itemCount: 20,
              itemBuilder: (_, index) => Text('Row $index'),
            ),
          ),
        ),
      ),
    );

    ensureGamePlaybackMenuSelectionVisible(controller, 8, rowExtent: 20);
    await tester.pumpAndSettle();

    expect(controller.offset, greaterThan(0));
  });

  testWidgets('message helper uses the surrounding scaffold messenger', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (buildContext) {
              context = buildContext;
              return const SizedBox();
            },
          ),
        ),
      ),
    );

    showGamePlaybackMessage(context, 'Could not save state.');
    await tester.pump();

    expect(find.text('Could not save state.'), findsOneWidget);
  });
}
