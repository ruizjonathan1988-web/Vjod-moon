import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:moonfin/data/services/vjod/ma_tv.dart';
import 'package:moonfin/data/services/vjod/ma_tv_replay.dart';
import 'package:moonfin/ui/screens/vjod_tv/ma_tv_guide.dart';
import 'package:moonfin/ui/screens/vjod_tv/ma_tv_multiview_screen.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:moonfin/util/vjod_light.dart';

import '../../../util/ma_tv_player_harness.dart';

/// L'écran partagé, le guide et les replays de Ma TV.
void main() {
  final h = MaTvPlayerHarness();
  final engines = <FakeTvEngine>[];
  final chans = [for (var i = 1; i < 6; i++) MaTvPlayerHarness.channel(i)];

  setUp(() async {
    await h.setUp();
    engines.clear();
    MaTvMultiviewScreen.clientForTest = h.client;
    MaTvMultiviewScreen.engineForTest = () {
      final e = FakeTvEngine();
      engines.add(e);
      return e;
    };
    MaTvGuideScreen.clientForTest = h.client;
  });
  tearDown(() async {
    MaTvMultiviewScreen.clientForTest = null;
    MaTvMultiviewScreen.engineForTest = null;
    MaTvGuideScreen.clientForTest = null;
    PlatformDetection.setTvMode(false);
    await h.tearDown();
  });

  Object? result;
  Future<void> show(WidgetTester tester, Widget screen) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    result = null;
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(navigatorKey: nav, home: const Scaffold(body: Text('accueil'))));
    unawaited(nav.currentState!.push(MaterialPageRoute<Object?>(builder: (_) => screen)).then((r) => result = r));
    await h.settle(tester);
  }

  group('Écran partagé', () {
    Future<void> two(WidgetTester tester) async {
      await show(tester, MaTvMultiviewScreen(channels: chans, first: chans[0]));
      await tester.tap(find.text('OK pour choisir une chaîne'));
      await h.settle(tester);
      await tester.tap(find.text('2  Chaîne 2'));
      await h.settle(tester);
      for (final e in engines) {
        e.picture();
      }
      await h.settle(tester);
      expect(engines, hasLength(2));
    }

    testWidgets('au doigt, toucher une case donne son commentaire ; encore : son menu', (tester) async {
      await two(tester);
      expect(engines[0].muted, isFalse);
      expect(engines[1].muted, isTrue);
      await tester.tap(find.text('2  Chaîne 2'));
      await h.settle(tester);
      expect(engines[0].muted, isTrue);
      expect(engines[1].muted, isFalse);
      expect(find.text('Plein écran'), findsNothing);
      await tester.tap(find.text('2  Chaîne 2'));
      await h.settle(tester);
      expect(find.text('Plein écran'), findsOneWidget);
      await h.leave(tester);
      await tester.pump(const Duration(seconds: 30));
    });

    testWidgets('trop lourd pendant un choix : l\'écran se ferme, sans une chaîne de plus', (tester) async {
      await two(tester);
      await tester.tap(find.text('1  Chaîne 1'));
      await h.settle(tester);
      await tester.tap(find.text('Changer de chaîne'));
      await h.settle(tester);
      expect(find.text('Choisir une chaîne'), findsOneWidget);
      VjodLight.memoryPressure.add(null);
      await h.settle(tester);
      expect(find.text('accueil'), findsOneWidget);
      expect((result as MaTvChannel).id, 'c1');
      expect(engines, hasLength(2));
      await tester.pump(const Duration(seconds: 30));
    });

    testWidgets('après une veille, chaque case reprend sa chaîne ; l\'écran de veille attend', (tester) async {
      PlatformDetection.setTvMode(true);
      await two(tester);
      expect(h.screensaver.holders, hasLength(1));
      for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await tester.pump(const Duration(seconds: 1));
      expect(engines.map((e) => e.log.last), everyElement('dispose'));
      expect(h.screensaver.holders, isEmpty);
      for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await h.settle(tester);
      expect(engines, hasLength(4));
      expect([for (final e in engines.skip(2)) e.opened.single.path], ['/tv/play/c1.ts', '/tv/play/c2.ts']);
      expect(h.screensaver.holders, hasLength(1));
      await h.leave(tester);
      expect(h.screensaver.holders, isEmpty);
      await tester.pump(const Duration(seconds: 30));
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  });

  testWidgets('« Arrêter » écran éteint coupe aussi l\'écran partagé', (tester) async {
    await h.open(tester, chans);
    h.engine.picture();
    await tester.pump();
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    // Comme le menu du lecteur, sans dépendre de la puissance de l'appareil.
    unawaited(nav.push(MaterialPageRoute<MaTvChannel>(builder: (_) => MaTvMultiviewScreen(channels: chans, first: chans[0]))));
    await h.settle(tester);
    engines.single.picture();
    await tester.pump();
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    expect(engines.single.log.last, 'open');
    MaTvMultiviewScreen.goAway();
    await tester.pump();
    expect(engines.single.log.last, 'dispose');
    MaTvMultiviewScreen.comeBack();
    await h.settle(tester);
    expect(engines, hasLength(2));
    for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await h.leave(tester);
    await tester.pump(const Duration(seconds: 30));
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  group('Guide', () {
    Map<String, Object?> one(String id, String title, DateTime at) => {
      id: [
        {'t': title, 's': MaTvPlayerHarness.secs(at) - 600, 'e': MaTvPlayerHarness.secs(at) + 5400},
      ],
    };

    testWidgets('une demande sans réponse est refaite toute seule', (tester) async {
      h.guide.addAll([() async => null, () async => one('c1', 'Enfin là', DateTime.now())]);
      await show(tester, MaTvGuideScreen(channels: chans, startIndex: 0));
      expect(find.textContaining('Enfin là'), findsNothing);
      expect(find.textContaining('Ma TV ne répond pas'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
      await h.settle(tester);
      expect(find.textContaining('Enfin là'), findsWidgets);
      await h.leave(tester);
    });

    testWidgets('la réponse d\'une heure quittée ne remplace pas la bonne', (tester) async {
      final late = Completer<Map<String, Object?>?>();
      final later = DateTime.now().add(const Duration(hours: 9));
      h.guide.addAll([() => late.future, () async => one('c1', 'La bonne', later)]);
      await show(tester, MaTvGuideScreen(channels: chans, startIndex: 0));
      for (var i = 0; i < 18; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      }
      await h.settle(tester);
      expect(find.textContaining('La bonne'), findsWidgets);
      late.complete(one('c1', 'Vieille', DateTime.now()));
      await h.settle(tester);
      expect(find.textContaining('La bonne'), findsWidgets);
      await h.leave(tester);
    });

    testWidgets('12 000 chaînes : seules les lignes à l\'écran sont préparées', (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final asked = <int>{};
      final now = DateTime.now();
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: MaTvGuideView(
            channels: [for (var i = 1; i <= 12000; i++) MaTvPlayerHarness.channel(i)],
            programsOf: (i) {
              asked.add(i);
              return const [];
            },
            row: 0,
            cursor: now,
            windowStart: now,
            now: now,
          ),
        ),
      ));
      expect(asked.length, lessThan(40));
    });
  });

  testWidgets('lancer un replay ne charge pas toute la grille', (tester) async {
    final uri = await ReplaySources.iptv(
      ReplayItem.fromJson({
        'id': 'x',
        'kind': 'iptv',
        'chan': 'c3',
        'show': 'Ici tout commence',
        'aired': MaTvPlayerHarness.secs(DateTime.now()) - 7200,
        'dur': 1800,
      }),
      clientForTest: h.client,
    );
    expect(h.asked.map((u) => u.queryParameters['ids']), ['c3']);
    expect(uri?.path, '/tv/replay/c3.ts');
  });
}
