import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:moonfin/data/services/sport/match_catch_up.dart';
import 'package:moonfin/data/services/vjod/background_playback.dart';
import 'package:moonfin/data/services/vjod/ma_tv_health.dart';
import 'package:moonfin/playback/iptv_exo_policy.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/screens/vjod_tv/ma_tv_player_screen.dart';
import 'package:moonfin/ui/screens/vjod_tv/vjod_player_band.dart';
import 'package:moonfin/util/platform_detection.dart';

import '../../../util/ma_tv_player_harness.dart';

const _hour = Duration(hours: 1);
final _android = TargetPlatformVariant.only(TargetPlatform.android);

void main() {
  final h = MaTvPlayerHarness();
  setUp(() async {
    PlatformDetection.setTvMode(true);
    await h.setUp();
  });
  tearDown(() async {
    PlatformDetection.setTvMode(false);
    await h.tearDown();
  });

  final five = [for (var i = 1; i < 6; i++) MaTvPlayerHarness.channel(i)];
  String last() => h.engine.opened.last.path;

  Future<void> key(WidgetTester tester, LogicalKeyboardKey k) async {
    await tester.sendKeyEvent(k);
    await h.settle(tester);
  }

  Future<void> menu(WidgetTester tester, String entry) async {
    await key(tester, LogicalKeyboardKey.contextMenu);
    await tester.tap(find.textContaining(entry).last);
    await h.settle(tester);
  }

  group('En direct', () {
    testWidgets('une attente répétée par le moteur ne change pas de source, deux vraies oui', (tester) async {
      await h.open(tester, five);
      h.engine.picture();
      await tester.pump();
      for (var i = 0; i < 8; i++) {
        h.engine.buffer(true);
      }
      h.engine.buffer(false);
      await h.settle(tester);
      expect(h.preferred, isEmpty);
      h.engine.buffer(true);
      await h.settle(tester);
      expect(h.preferred, ['b']);
      h.engine.buffer(false);
      await h.leave(tester);
    });

    testWidgets('image bloquée partout : un tour des sources, puis on le dit', (tester) async {
      await h.open(tester, five);
      h.engine.picture();
      await tester.pump();
      h.engine.buffer(true);
      await tester.pump(const Duration(seconds: 6));
      expect(h.preferred, ['b']);
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(seconds: 10));
      }
      expect(h.preferred.length, lessThanOrEqualTo(3));
      expect(find.textContaining('Image bloquée sur toutes les sources'), findsWidgets);
      // L'image repart : le message et le bandeau s'en vont.
      h.engine.buffer(false);
      await tester.pump(const Duration(seconds: 3));
      await h.settle(tester);
      expect(find.text('Chaînes'), findsNothing);
      await h.leave(tester);
    });

    testWidgets('image bloquée partout, puis pause : le message de la pause reste', (tester) async {
      await h.open(tester, five);
      h.engine.picture();
      await tester.pump();
      h.engine.buffer(true);
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(seconds: 10));
      }
      expect(find.textContaining('Image bloquée sur toutes les sources'), findsWidgets);
      await key(tester, LogicalKeyboardKey.mediaPlayPause);
      expect(find.textContaining('Pause ·'), findsWidgets);
      h.engine.buffer(false);
      await tester.pump(const Duration(seconds: 3));
      expect(find.textContaining('Pause ·'), findsWidgets);
      await h.leave(tester);
    });

    testWidgets('en pause, reculer plus loin que le tampon n\'annonce pas de perte', (tester) async {
      h.kept = DateTime.now().subtract(const Duration(minutes: 3));
      await h.open(tester, five);
      h.engine.picture();
      await tester.pump();
      await key(tester, LogicalKeyboardKey.mediaPlayPause);
      for (var i = 0; i < 12; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.mediaRewind);
      }
      await tester.pump(const Duration(seconds: 1));
      await h.settle(tester);
      expect(last(), '/tv/shift/c1.ts');
      expect(find.textContaining('Différé'), findsWidgets);
      expect(find.textContaining('pas été gardée'), findsNothing);
      await h.leave(tester);
    });

    testWidgets('un message reste affiché quand le moteur redit que tout va bien', (tester) async {
      await h.open(tester, five);
      h.engine.picture();
      await tester.pump(const Duration(seconds: 5));
      await tester.sendKeyEvent(LogicalKeyboardKey.digit9);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit9);
      await tester.pump(const Duration(milliseconds: 1500));
      await h.settle(tester, 2);
      for (var i = 0; i < 10; i++) {
        h.engine.buffer(false);
      }
      await tester.pump();
      expect(find.textContaining('Pas de chaîne 99'), findsWidgets);
      // Puis il s'en va, bandeau rouvert compris.
      await tester.pump(const Duration(seconds: 8));
      await key(tester, LogicalKeyboardKey.enter);
      expect(find.text('Revenir au direct'), findsNothing);
      expect(find.text('Chaînes'), findsOneWidget);
      expect(find.textContaining('Pas de chaîne 99'), findsNothing);
      await h.leave(tester);
    });

    testWidgets('au bout de cinq minutes, la liste ouverte garde ses chaînes', (tester) async {
      await h.open(tester, five.sublist(0, 3), category: 'all');
      h.engine.picture();
      await tester.pump(const Duration(minutes: 5, seconds: 1));
      await h.settle(tester);
      expect(h.asked.where((u) => u.path == '/tv/api/chans').map((u) => u.queryParameters['cat']), everyElement(isNull));
      await key(tester, LogicalKeyboardKey.arrowUp);
      expect(last(), '/tv/play/c3.ts');
      expect(find.textContaining(RegExp('à jour c3', caseSensitive: false)), findsWidgets);
      await h.leave(tester);
    });

    testWidgets('Retour ramène à la chaîne regardée, pas à une chaîne survolée', (tester) async {
      await h.open(tester, five);
      h.engine.picture();
      await tester.pump();
      for (var i = 0; i < 3; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump(const Duration(milliseconds: 50));
      }
      await h.settle(tester);
      expect(h.engine.opened.map((u) => u.path), ['/tv/play/c1.ts', '/tv/play/c4.ts']);
      await key(tester, LogicalKeyboardKey.escape); // le bandeau
      await key(tester, LogicalKeyboardKey.escape);
      expect(last(), '/tv/play/c1.ts');
      await h.leave(tester);
    });

    testWidgets('« Depuis le début » prend l\'émission de la chaîne à l\'écran', (tester) async {
      final here = MaTvPlayerHarness.program('Ici', startedAgo: const Duration(minutes: 20), length: _hour);
      h.kept = DateTime.now().subtract(const Duration(hours: 3));
      h.programs = {
        'c1': [
          {
            't': 'Ailleurs',
            's': MaTvPlayerHarness.secs(DateTime.now()) - 5400,
            'e': MaTvPlayerHarness.secs(DateTime.now()) + 3600,
          },
        ],
      };
      await h.open(tester, [MaTvPlayerHarness.channel(1), MaTvPlayerHarness.channel(2, now: here)]);
      h.engine.picture();
      await key(tester, LogicalKeyboardKey.contextMenu);
      await tester.pump(const Duration(seconds: 1));
      await key(tester, LogicalKeyboardKey.arrowDown);
      await tester.tapAt(const Offset(5, 5));
      await h.settle(tester);
      await key(tester, LogicalKeyboardKey.channelUp);
      expect(last(), '/tv/play/c2.ts');
      h.engine.picture();
      await tester.pump();
      await tester.tap(find.text('Depuis le début'));
      await h.settle(tester);
      expect(last(), '/tv/shift/c2.ts');
      final at = int.parse(h.engine.opened.last.queryParameters['at']!);
      expect(at, closeTo(MaTvPlayerHarness.secs(here.start), 5));
      await h.leave(tester);
    });

    testWidgets('coupure derrière le panneau Sources : la chaîne repart à sa fermeture', (tester) async {
      await h.open(tester, five);
      h.engine.picture();
      // La police des essais est bien plus large : elle déborde du panneau.
      final report = FlutterError.onError;
      FlutterError.onError = (d) => '${d.exception}'.contains('overflowed') ? null : report?.call(d);
      await menu(tester, 'Source');
      h.engine.fail();
      await tester.pump(const Duration(seconds: 3));
      final behind = h.engine.opened.length;
      await key(tester, LogicalKeyboardKey.escape);
      FlutterError.onError = report;
      expect(behind, 1);
      expect(h.engine.opened, hasLength(2));
      expect(last(), '/tv/play/c1.ts');
      await h.leave(tester);
    });

    testWidgets('quitter pendant l\'ouverture ne laisse rien tourner', (tester) async {
      h.engine.slowOpen = Completer<void>();
      await h.open(tester, five);
      await h.leave(tester);
      h.engine.slowOpen!.complete();
      await tester.pump(const Duration(seconds: 1));
      // Flutter refuse la fin de l'essai s'il reste une minuterie.
    });

    testWidgets('Ma TV revient après une panne : la chaîne aussi', (tester) async {
      await h.open(tester, five);
      h.engine.picture();
      await tester.pump();
      h.engine.fail();
      await tester.pump(const Duration(seconds: 2));
      MaTvHealth.instance.failed(() async => false);
      await tester.pump(const Duration(seconds: 12));
      expect(MaTvHealth.instance.down.value, isTrue);
      final before = h.engine.opened.length;
      MaTvHealth.instance.answered();
      await h.settle(tester);
      expect(h.engine.opened, hasLength(before + 1));
      await h.leave(tester);
    });

    testWidgets('les matchs dont on veut le rappel sont demandés à Ma TV', (tester) async {
      await h.prefs.set(UserPreferences.vjodSportsReminders, 'm42');
      await h.open(tester, five);
      final sports = h.asked.firstWhere((u) => u.path == '/tv/api/sports');
      expect(sports.queryParameters['teams'], contains('rappel:m42'));
      await h.leave(tester);
    });
  });

  group('Différé et pause', () {
    test('en pause, « −30 s » part de l\'image, pas du direct', () {
      final now = DateTime(2026, 12, 24, 21);
      expect(seekBase(Duration.zero, now.subtract(const Duration(minutes: 10)), now), const Duration(minutes: 10));
      expect(seekBase(const Duration(minutes: 5), null, now), const Duration(minutes: 5));
    });

    testWidgets('changer la qualité en différé rouvre en différé', (tester) async {
      h.kept = DateTime.now().subtract(_hour);
      await h.open(tester, five);
      h.engine.picture();
      await key(tester, LogicalKeyboardKey.mediaRewind);
      expect(last(), '/tv/shift/c1.ts');
      h.engine.picture();
      await menu(tester, 'Qualité');
      await tester.pump(const Duration(seconds: 2));
      await h.settle(tester);
      expect(h.engine.opened, hasLength(3));
      expect(last(), '/tv/shift/c1.ts');
      await h.leave(tester);
    });

    testWidgets('« Revenir au direct » n\'est pas annulé par une réponse en retard', (tester) async {
      h.kept = DateTime.now().subtract(_hour);
      await h.open(tester, five);
      h.engine.picture();
      await key(tester, LogicalKeyboardKey.mediaRewind);
      expect(last(), '/tv/shift/c1.ts');
      h.engine.picture();
      h.slowShift = Completer<void>();
      await key(tester, LogicalKeyboardKey.mediaRewind);
      await tester.tap(find.text('Revenir au direct'));
      await h.settle(tester);
      expect(last(), '/tv/play/c1.ts');
      h.slowShift!.complete();
      await h.settle(tester);
      expect(last(), '/tv/play/c1.ts');
      await h.leave(tester);
    });

    testWidgets('différé perdu pendant une panne de Ma TV : le direct, pas un écran figé', (tester) async {
      h.kept = DateTime.now().subtract(_hour);
      await h.open(tester, five);
      h.engine.picture();
      await key(tester, LogicalKeyboardKey.mediaRewind);
      h.engine.picture();
      await tester.pump();
      h.kept = null;
      MaTvHealth.instance.failed(() async => false);
      h.engine.fail();
      await tester.pump(const Duration(seconds: 12));
      expect(MaTvHealth.instance.down.value, isTrue);
      MaTvHealth.instance.answered();
      await h.settle(tester);
      expect(last(), '/tv/play/c1.ts');
      await h.leave(tester);
    });

    testWidgets('une pause demande à Ma TV de garder la suite, et reprend en différé', (tester) async {
      h.kept = DateTime.now().subtract(_hour);
      await h.open(tester, five);
      h.engine.picture();
      await key(tester, LogicalKeyboardKey.mediaPause);
      await tester.pump(const Duration(minutes: 3));
      expect(h.asked.where((u) => u.queryParameters['hold'] == 'start'), hasLength(1));
      expect(h.asked.where((u) => u.queryParameters['hold'] == '1').length, greaterThanOrEqualTo(3));
      // Comme pour l'image, sinon Ma TV prendrait une connexion de plus.
      expect(h.asked.where((u) => u.queryParameters['hold'] == '1').map((u) => u.queryParameters['u']), everyElement('essai'));
      // « Pause » encore : toujours en pause.
      await key(tester, LogicalKeyboardKey.mediaPause);
      expect(h.engine.opened, hasLength(1));
      // Le temps des essais n'avance pas l'horloge : on laisse passer un vrai
      // instant pour que la pause ait une durée.
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await key(tester, LogicalKeyboardKey.mediaPlay);
      expect(last(), '/tv/shift/c1.ts');
      expect(h.asked.where((u) => u.queryParameters['hold'] == '0'), isEmpty);
      // Chaîne quittée : la connexion est rendue.
      await key(tester, LogicalKeyboardKey.channelUp);
      expect(h.asked.where((u) => u.queryParameters['hold'] == '0').map((u) => u.queryParameters['id']), ['c1']);
      await h.leave(tester);
    });

    testWidgets('une coupure pendant la pause ne relance pas l\'image', (tester) async {
      await h.open(tester, five);
      h.engine.picture();
      await key(tester, LogicalKeyboardKey.mediaPause);
      h.engine.fail();
      await tester.pump(const Duration(seconds: 5));
      expect(h.engine.opened, hasLength(1));
      expect(find.textContaining('En pause'), findsWidgets);
      await key(tester, LogicalKeyboardKey.mediaPlay);
      expect(h.engine.opened, hasLength(2));
      await h.leave(tester);
    });
  });

  group('Replay', () {
    int startOf(Uri u) => int.parse(u.queryParameters['start']!);

    testWidgets('une coupure rouvre au même endroit', (tester) async {
      final p = MaTvPlayerHarness.program('Hier', startedAgo: const Duration(hours: 20), length: const Duration(hours: 2));
      await h.open(tester, five, replay: p);
      final start = startOf(h.engine.opened.single);
      h.engine.picture();
      h.engine.position = const Duration(minutes: 50);
      await tester.pump(const Duration(seconds: 3));
      h.engine.fail();
      h.engine.fail();
      await tester.pump(const Duration(seconds: 2));
      expect(h.engine.opened, hasLength(2));
      expect(startOf(h.engine.opened.last) - start, 50 * 60);
      await h.leave(tester);
    });

    testWidgets('ExoPlayer ne sait pas lire le replay : mpv, à la même adresse', (tester) async {
      final exo = FakeExoTvEngine()..lastTrouble = ExoTrouble.exo;
      h.engine = exo;
      final p = MaTvPlayerHarness.program('Hier', startedAgo: const Duration(hours: 20), length: _hour);
      await h.open(tester, five, replay: p);
      exo.fail();
      await h.settle(tester);
      expect(exo.opened, hasLength(2));
      expect(exo.opened.last, exo.opened.first);
      await h.leave(tester);
    });

    testWidgets('une erreur sans suite de mpv ne rouvre rien', (tester) async {
      final p = MaTvPlayerHarness.program('Hier', startedAgo: const Duration(hours: 20), length: _hour);
      await h.open(tester, five, replay: p);
      h.engine.picture();
      h.engine.position = const Duration(minutes: 10);
      await tester.pump();
      h.engine.fail();
      await tester.pump(const Duration(milliseconds: 500));
      h.engine.position = const Duration(minutes: 10, seconds: 1);
      await tester.pump(const Duration(seconds: 2));
      h.engine.position = const Duration(minutes: 10, seconds: 9);
      await tester.pump(const Duration(seconds: 8));
      expect(h.engine.opened, hasLength(1));
      await h.leave(tester);
    });

    testWidgets('reculer juste après une erreur sans suite n\'est pas une coupure', (tester) async {
      final p = MaTvPlayerHarness.program('Hier', startedAgo: const Duration(hours: 20), length: _hour);
      await h.open(tester, five, replay: p);
      h.engine.picture();
      h.engine.position = const Duration(minutes: 10);
      await tester.pump();
      h.engine.fail();
      await tester.pump(const Duration(milliseconds: 500));
      h.engine.position = const Duration(minutes: 10, seconds: 1);
      await tester.pump(const Duration(seconds: 2));
      await key(tester, LogicalKeyboardKey.mediaRewind);
      h.engine.position = const Duration(minutes: 9, seconds: 31);
      await tester.pump(const Duration(seconds: 4));
      h.engine.position = const Duration(minutes: 9, seconds: 35);
      await tester.pump(const Duration(seconds: 10));
      expect(h.engine.opened, hasLength(1));
      await h.leave(tester);
    });

    testWidgets('reculer pendant une vraie coupure : le replay est quand même rouvert', (tester) async {
      final p = MaTvPlayerHarness.program('Hier', startedAgo: const Duration(hours: 20), length: _hour);
      await h.open(tester, five, replay: p);
      h.engine.picture();
      h.engine.position = const Duration(minutes: 10);
      await tester.pump();
      h.engine.fail();
      await tester.pump(const Duration(milliseconds: 500));
      h.engine.position = const Duration(minutes: 10, seconds: 1);
      await tester.pump(const Duration(seconds: 2));
      await key(tester, LogicalKeyboardKey.mediaRewind);
      h.engine.position = const Duration(minutes: 9, seconds: 31);
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(seconds: 10));
      expect(h.engine.opened, hasLength(2));
      await h.leave(tester);
    });

    testWidgets('mpv finit sa réserve après une vraie coupure : le replay est rouvert', (tester) async {
      final p = MaTvPlayerHarness.program('Hier', startedAgo: const Duration(hours: 20), length: _hour);
      await h.open(tester, five, replay: p);
      h.engine.picture();
      h.engine.position = const Duration(minutes: 10);
      await tester.pump();
      h.engine.fail();
      await tester.pump(const Duration(milliseconds: 500));
      h.engine.position = const Duration(minutes: 10, seconds: 1);
      await tester.pump(const Duration(seconds: 2));
      expect(h.engine.opened, hasLength(1));
      await tester.pump(const Duration(seconds: 10));
      expect(h.engine.opened, hasLength(2));
      await h.leave(tester);
    });

    testWidgets('un numéro inconnu n\'empêche pas la reprise après une coupure', (tester) async {
      final p = MaTvPlayerHarness.program('Hier', startedAgo: const Duration(hours: 20), length: _hour);
      await h.open(tester, five, replay: p);
      h.engine.picture();
      await tester.pump();
      h.engine.fail();
      await tester.sendKeyEvent(LogicalKeyboardKey.digit9);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump(const Duration(seconds: 2));
      expect(h.engine.opened, hasLength(2));
      await h.leave(tester);
    });

    testWidgets('coupé en pause : reculer déplace l\'endroit où la lecture reprend', (tester) async {
      final p = MaTvPlayerHarness.program('Hier', startedAgo: const Duration(hours: 20), length: _hour);
      await h.open(tester, five, replay: p);
      final start = startOf(h.engine.opened.single);
      h.engine.picture();
      h.engine.position = const Duration(minutes: 20);
      await tester.pump(const Duration(seconds: 3));
      await key(tester, LogicalKeyboardKey.mediaPause);
      h.engine.fail();
      await h.settle(tester);
      await key(tester, LogicalKeyboardKey.mediaRewind);
      expect(h.engine.opened, hasLength(1));
      await key(tester, LogicalKeyboardKey.mediaPlay);
      expect(startOf(h.engine.opened.last) - start, 20 * 60 - 30);
      await h.leave(tester);
    });

    testWidgets('« Depuis le début » d\'une émission en cours continue au bout', (tester) async {
      final p = MaTvPlayerHarness.program('En cours', startedAgo: const Duration(minutes: 30), length: const Duration(minutes: 80));
      await h.open(tester, five, replay: p);
      final start = startOf(h.engine.opened.single);
      h.engine.picture();
      h.engine.position = const Duration(minutes: 30);
      await tester.pump(const Duration(seconds: 3));
      h.engine.end();
      await h.settle(tester);
      expect(h.engine.opened, hasLength(2));
      expect(startOf(h.engine.opened.last) - start, 30 * 60);
      await h.leave(tester);
    });

    testWidgets('un replay fini le dit, puis OK : le direct, puis le bandeau', (tester) async {
      final p = MaTvPlayerHarness.program('Fini', startedAgo: const Duration(hours: 5), length: _hour);
      await h.open(tester, five, replay: p);
      h.engine.picture();
      h.engine.position = const Duration(minutes: 63);
      await tester.pump(const Duration(seconds: 3));
      h.engine.end();
      await h.settle(tester);
      expect(find.textContaining('Replay terminé'), findsWidgets);
      expect(h.screensaver.holders, isEmpty);
      // Une panne de Ma TV pendant la nuit ne le relance pas.
      MaTvHealth.instance.failed(() async => false);
      await tester.pump(const Duration(seconds: 12));
      expect(MaTvHealth.instance.down.value, isTrue);
      MaTvHealth.instance.answered();
      await h.settle(tester);
      expect(h.engine.opened, hasLength(1));
      await key(tester, LogicalKeyboardKey.enter);
      expect(last(), '/tv/play/c1.ts');
      expect(h.screensaver.holders, hasLength(1));
      h.engine.picture();
      await tester.pump();
      final before = h.engine.opened.length;
      await key(tester, LogicalKeyboardKey.enter);
      expect(h.engine.opened, hasLength(before));
      expect(h.preferred, isEmpty);
      await h.leave(tester);
    });
  });

  group('Veille et notification', () {
    const channel = MethodChannel('vjod/background');
    Future<void> command(WidgetTester tester, String name) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall('command', name)),
        (_) {},
      );
      await h.settle(tester);
    }

    void life(WidgetTester tester, List<AppLifecycleState> states) {
      for (final s in states) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
    }

    const away = [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused];
    const back = [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed];

    var stopped = 0;
    final sent = <Map<Object?, Object?>>[];
    setUp(() {
      stopped = 0;
      sent.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (c) async {
        if (c.method == 'stop') stopped++;
        if (c.method == 'start') sent.add(c.arguments as Map<Object?, Object?>);
        return c.method == 'headphones' ? false : true;
      });
    });

    testWidgets('après la veille de la télé, la chaîne revient', (tester) async {
      await h.open(tester, five);
      h.engine.picture();
      await tester.pump();
      for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await tester.pump(const Duration(seconds: 1));
      expect(h.engine.log.last, 'stop');
      for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await h.settle(tester);
      expect(h.engine.opened, hasLength(2));
      expect(last(), '/tv/play/c1.ts');
      await h.leave(tester);
    }, variant: _android);

    testWidgets('« Arrêter » pendant un replay ferme le lecteur, sans lancer le direct', (tester) async {
      PlatformDetection.setTvMode(false);
      final p = MaTvPlayerHarness.program('Hier', startedAgo: const Duration(hours: 20), length: _hour);
      await h.open(tester, five, replay: p);
      h.engine.picture();
      await command(tester, 'stop');
      expect(find.byType(MaTvPlayerScreen), findsNothing);
      expect(find.text('accueil'), findsOneWidget);
      expect(h.engine.opened, hasLength(1));
      await tester.pump(const Duration(seconds: 15));
    }, variant: _android);

    testWidgets('« Arrêter » écran éteint rend le téléphone tout de suite', (tester) async {
      PlatformDetection.setTvMode(false);
      await h.open(tester, five);
      h.engine.picture();
      await tester.pump();
      life(tester, away);
      stopped = 0;
      await command(tester, 'stop');
      expect(h.engine.log.last, 'stop');
      expect(stopped, 1);
      life(tester, back);
      await h.settle(tester);
      expect(find.byType(MaTvPlayerScreen), findsNothing);
      await tester.pump(const Duration(seconds: 15));
    }, variant: _android);

    testWidgets('« Replay terminé », veille, puis OK : le direct, comme promis', (tester) async {
      final p = MaTvPlayerHarness.program('Fini', startedAgo: const Duration(hours: 5), length: _hour);
      await h.open(tester, five, replay: p);
      h.engine.picture();
      h.engine.position = const Duration(minutes: 63);
      await tester.pump(const Duration(seconds: 3));
      h.engine.end();
      await h.settle(tester);
      life(tester, away);
      await tester.pump();
      life(tester, back);
      await h.settle(tester);
      expect(h.engine.opened, hasLength(1));
      await key(tester, LogicalKeyboardKey.enter);
      expect(last(), '/tv/play/c1.ts');
      await h.leave(tester);
    }, variant: _android);

    testWidgets('« Avec écouteurs », sans écouteurs : la 2e chaîne ouverte revient aussi', (tester) async {
      PlatformDetection.setTvMode(false);
      await VjodBackgroundPlayback.setMode(VjodBackgroundMode.headphones);
      await h.open(tester, five);
      await h.leave(tester);
      await h.open(tester, five);
      h.engine.picture();
      await tester.pump();
      final before = h.engine.opened.length;
      life(tester, away);
      await tester.pump();
      // « Lecture », sans le droit au son : ce sera au retour.
      await command(tester, 'playPause');
      expect(h.engine.opened, hasLength(before));
      life(tester, back);
      await h.settle(tester);
      expect(h.engine.opened, hasLength(before + 1));
      await h.leave(tester);
    }, variant: _android);

    testWidgets('pause depuis la notification : « Lecture » s\'y affiche, et la suite est gardée', (tester) async {
      PlatformDetection.setTvMode(false);
      h.kept = DateTime.now().subtract(_hour);
      await h.open(tester, five);
      h.engine.picture();
      await command(tester, 'playPause');
      expect(h.engine.log.last, 'pause');
      expect(sent.last['playing'], isFalse);
      // Le téléphone reste éveillé pour demander la suite à Ma TV.
      expect(sent.last['text'], endsWith('\u200B'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await command(tester, 'playPause');
      expect(last(), '/tv/shift/c1.ts');
      expect(sent.last['playing'], isTrue);
      await h.leave(tester);
    }, variant: _android);
  });

  test('le cadre du bandeau suit le bouton, pas sa place', () {
    VjodPlayerAction a(String id) => VjodPlayerAction(Icons.abc, id, () {}, id: id);
    expect(vjodBandIndex([a('list'), a('start'), a('back')], 'back'), 2);
    expect(vjodBandIndex([a('live'), a('list'), a('start'), a('back')], 'back'), 3);
    expect(vjodBandIndex([a('live'), a('list')], 'match'), 1);
  });
}
