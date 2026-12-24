import 'dart:async';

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
        refused: true,
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('sauvegardée'), findsNothing);
      expect(
        GameExitNotice.take('g'),
        contains('ta sauvegarde d\'avant est gardée'),
      );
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

  group('sauvegarde pas reprise au lancement', () {
    final kept = contains('rien n\'est remplacé');

    test('jamais remplacée sans le dire', () async {
      final muette = await checkUnreadSave(() async => throw StateError('muet'));
      expect(muette, UnreadSave.silent);
      expect(muette.refusal, contains('VJOD ne la remplace pas'));

      final revenue = await checkUnreadSave(() async => [1, 2, 3]);
      expect(revenue, UnreadSave.back);
      expect(revenue.refusal, kept);

      for (final rien in <List<int>?>[null, const []]) {
        final absente = await checkUnreadSave(() async => rien);
        expect(absente, UnreadSave.absent);
        expect(absente.refusal, isNull);
      }
    });

    Future<String?> press(
      UnreadSaveGuard stored, {
      bool? told,
      bool romm = false,
    }) => stored.refusal(
      () async => [1, 2, 3],
      told: told ?? stored.announced,
      keepsOthers: romm,
    );

    test('deux « Sauvegarder » avant la phrase : aucun ne la remplace', () async {
      final stored = UnreadSaveGuard()..unreachable();
      // Le second appui part pendant que VJOD vérifie encore pour le premier.
      final told = stored.announced;
      expect(await press(stored, told: told), kept);
      expect(await press(stored, told: told), kept);
      // La phrase lue, le joueur insiste.
      expect(await press(stored), isNull);
      stored.settled();
      expect(stored.unread, isFalse);
    });

    test('lue mais pas reprise (trop tard, ou refusée par le jeu) : gardée, RomM '
        'compris', () async {
      for (final romm in [false, true]) {
        for (final stored in [
          // « Charger », puis « Reprendre » sans attendre : elle arrive ensuite.
          UnreadSaveGuard()
            ..unreachable()
            ..leftAside(),
          UnreadSaveGuard()..notResumed(),
        ]) {
          expect(stored.unread, isTrue);
          expect(await press(stored, romm: romm), kept);
          expect(await press(stored, romm: romm), isNull);
        }
      }
    });

    test('jamais lue : RomM la met lui-même de côté, le module non', () async {
      final stored = UnreadSaveGuard()..unreachable();
      expect(await press(stored, romm: true), isNull);
      expect(await press(stored), kept);
    });

    test('reprise au lancement : la recharger trop tard ne protège rien de '
        'plus', () async {
      final stored = UnreadSaveGuard()..leftAside();
      expect(await press(stored), isNull);
    });
  });

  group('une partie en route', () {
    testWidgets('arrivée ou ratée, et on sait pourquoi rien ne bouge', (
      tester,
    ) async {
      var slow = 0;
      Future<bool> wait(Future<bool>? sending) =>
          sendingArrived(sending, onSlow: () => slow++);

      expect(await wait(null), isTrue);
      expect(await wait(Future.value(true)), isTrue);
      expect(await wait(Future.value(false)), isFalse);
      expect(slow, 0);

      final sending = Completer<bool>();
      final arrived = wait(sending.future);
      await tester.pump(const Duration(seconds: 2));
      expect(slow, 1);
      sending.completeError(StateError('disque plein'));
      expect(await arrived, isFalse);
      await tester.pump(const Duration(seconds: 2));
      expect(slow, 1);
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

    // Un refus ne se lit pas après coup : il passe devant ceux qui attendent.
    showGamePlaybackMessage(context, 'La suivante.');
    showGamePlaybackMessage(context, 'Rien n\'est remplacé.', now: true);
    await tester.pumpAndSettle();
    expect(find.text('Rien n\'est remplacé.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('La suivante.'), findsNothing);
  });
}
