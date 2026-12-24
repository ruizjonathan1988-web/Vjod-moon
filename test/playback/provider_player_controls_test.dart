import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:moonfin/ui/screens/vjod/provider_player_screen.dart';

import '../util/provider_player_harness.dart';

const _two = Duration(hours: 2);
const _episode = Duration(minutes: 45);

Duration _m(int minutes, [int seconds = 0]) => Duration(minutes: minutes, seconds: seconds);

void main() {
  final h = ProviderPlayerHarness();
  setUp(h.setUp);
  tearDown(h.tearDown);

  FakeVodEngine engine() => FakeVodEngine.last;
  int asked(String what) => FakeVodEngine.log.where((l) => l.startsWith(what)).length;

  Future<void> film(WidgetTester tester) async {
    await h.start(tester);
    await h.open(tester, fakeFilmUrl, watch: fakeFilm);
    engine().show(_two);
    await tester.pump();
    await h.play(tester, _m(20), _m(20, 2));
  }

  Future<void> openMenu(WidgetTester tester, IconData icon) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await h.settle(tester);
    await tester.tap(find.byIcon(icon));
    await h.settle(tester);
  }

  Future<void> episode(WidgetTester tester, {bool picture = true}) async {
    h.catalog.seasons = {1: [fakeEpisode(1), fakeEpisode(2), fakeEpisode(3)]};
    await h.start(tester);
    await h.open(tester, 'https://exemple.test/ep/1-1.mkv', watch: fakeEpisodeWatch(1));
    if (!picture) return;
    engine().show(_episode);
    await tester.pump();
  }

  testWidgets('un menu ouvert garde la télécommande', (tester) async {
    await film(tester);
    await openMenu(tester, Icons.info_outline_rounded);
    final menu = FocusManager.instance.primaryFocus;
    await tester.pump(const Duration(seconds: 7));
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, same(menu));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await h.settle(tester);
    await h.leave(tester);
  });

  testWidgets('carte « Épisode suivant » : les flèches y restent, et le décompte attend en pause', (tester) async {
    await episode(tester);
    await h.play(tester, _m(44, 22), _m(44, 26));
    await tester.pump();
    expect(find.textContaining('Lire ('), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(asked('seek'), 0);
    engine().setPlaying(false);
    await tester.pump(const Duration(seconds: 20));
    expect(FakeVodEngine.made, hasLength(1));
    // Sur « Annuler » : OK ferme la carte.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(find.textContaining('Épisode suivant'), findsNothing);
    await h.leave(tester);
  });

  testWidgets('un menu ouvert suspend le décompte', (tester) async {
    await episode(tester);
    await openMenu(tester, Icons.info_outline_rounded);
    await h.play(tester, _m(44, 22), _m(44, 26));
    await tester.pump(const Duration(seconds: 20));
    expect(FakeVodEngine.made, hasLength(1));
    await tester.tapAt(const Offset(5, 5));
    await h.settle(tester);
    await h.leave(tester);
  });

  testWidgets('l\'épisode suivant garde la version choisie', (tester) async {
    h.catalog.copies = [fakeCopy('s1', kind: 'series'), fakeCopy('s2', kind: 'series')];
    h.catalog.seasonsOf = {
      's2': {1: [for (var i = 1; i < 4; i++) fakeEpisode(i, account: '9')]},
    };
    await episode(tester, picture: false);
    engine().fail();
    await h.settle(tester);
    expect(engine().opened.last.url, 'https://exemple.test/ep/9-1.mkv');
    engine().show(_episode);
    await tester.pump();
    await h.play(tester, _m(44, 22), _m(44, 26));
    await tester.tap(find.textContaining('Lire'));
    await h.settle(tester, 12);
    expect(engine().opened.single.url, 'https://exemple.test/ep/9-2.mkv');
    expect(tester.widget<ProviderPlayerScreen>(find.byType(ProviderPlayerScreen)).watch?.id, 's2');
    await h.leave(tester);
  });

  testWidgets('deux changements de version : la réponse la plus lente ne gagne pas', (tester) async {
    h.catalog.copies = [
      for (final (id, tag) in [('s1', 'FR'), ('s2', 'EN'), ('s3', 'ES')]) fakeCopy(id, kind: 'series', tag: tag),
    ];
    h.catalog.seasonsOf = {
      's2': {1: [fakeEpisode(1, account: '2')]},
      's3': {1: [fakeEpisode(1, account: '3')]},
    };
    h.catalog.delays = {'s2': const Duration(seconds: 12), 's3': const Duration(seconds: 1)};
    await episode(tester);
    Future<void> pick(String name) async {
      await openMenu(tester, Icons.video_library_outlined);
      await tester.pump(const Duration(seconds: 2));
      await h.settle(tester);
      await tester.tap(find.textContaining(name).last);
      await h.settle(tester);
    }

    await pick('Anglais');
    await pick('Espagnol');
    await tester.pump(const Duration(seconds: 15));
    await h.settle(tester);
    expect(engine().opened.last.url, 'https://exemple.test/ep/3-1.mkv');
    await h.leave(tester);
  });

  testWidgets('« Version » : deux appuis, un seul menu, et l\'attente se voit', (tester) async {
    h.catalog.copies = [fakeCopy('f1'), fakeCopy('f2')];
    await film(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await h.settle(tester);
    await tester.tap(find.byIcon(Icons.video_library_outlined));
    await tester.tap(find.byIcon(Icons.video_library_outlined));
    await h.settle(tester);
    expect(find.text('Recherche des versions…'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await h.settle(tester);
    expect(h.catalog.sourcesAsked, 2);
    expect(find.textContaining('Langue, qualité et fichier'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await h.settle(tester);
    await h.leave(tester);
  });

  testWidgets('glisser la barre : un seul saut', (tester) async {
    await film(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await h.settle(tester);
    final bar = tester.getRect(find.byType(Slider));
    final finger = await tester.startGesture(bar.center);
    for (var i = 0; i < 10; i++) {
      await finger.moveBy(const Offset(20, 0));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(asked('seek'), 0);
    await finger.up();
    await tester.pump();
    expect(asked('seek'), 1);
    await h.leave(tester);
  });

  testWidgets('l\'écran n\'est pas redessiné pour rien', (tester) async {
    await film(tester);
    await tester.pump(const Duration(seconds: 7));
    var builds = 0;
    debugOnRebuildDirtyWidget = (e, _) {
      if (e.widget is ProviderPlayerScreen) builds++;
    };
    for (var i = 0; i < 20; i++) {
      engine().setPlaying(true);
      engine().buffer(false);
      engine().at(_m(20, 10) + Duration(milliseconds: 250 * i));
      await tester.pump(const Duration(milliseconds: 10));
    }
    debugOnRebuildDirtyWidget = null;
    expect(builds, 0);
    await h.leave(tester);
  });

  testWidgets('vitesse et décalage des sous-titres : remis à chaque ouverture', (tester) async {
    await film(tester);
    await openMenu(tester, Icons.subtitles_outlined);
    await tester.scrollUntilVisible(find.textContaining('Décalage'), 100, scrollable: find.byType(Scrollable).last);
    await tester.tap(find.textContaining('Décalage'));
    await h.settle(tester);
    FakeVodEngine.log.clear();
    engine().show(_two);
    await tester.pump();
    expect(FakeVodEngine.log, containsAll(['delay 0.5', 'speed 1.0']));
    await tester.tapAt(const Offset(5, 5));
    await h.settle(tester);
    await h.leave(tester);
  });

  testWidgets('une source qui ne s\'ouvre pas : une phrase simple', (tester) async {
    await h.start(tester);
    await h.open(tester, fakeFilmUrl, watch: fakeFilm);
    engine().fail('Failed to open https://exemple.test/movie/nom/passe/1.mkv');
    await h.settle(tester);
    expect(find.textContaining('Cette source ne s\'ouvre pas'), findsOneWidget);
    expect(find.textContaining('passe'), findsNothing);
    await h.leave(tester);
  });

  testWidgets('« Lecture » ne met pas en pause, « Pause » ne relance pas', (tester) async {
    await film(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlay);
    expect(engine().isPlaying, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.mediaPause);
    expect(engine().isPlaying, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.mediaPause);
    expect(engine().isPlaying, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlay);
    expect(engine().isPlaying, isTrue);
    await h.leave(tester);
  });

  testWidgets('sans image, la patience appartient à Ma TV', (tester) async {
    await h.start(tester);
    await h.open(tester, fakeFilmUrl, watch: fakeFilm);
    engine().buffer(true);
    await tester.pump(const Duration(seconds: 40));
    expect(find.textContaining('trop lourde'), findsNothing);
    engine().show(_two);
    await tester.pump();
    await h.leave(tester);
  });

  group('Notification du téléphone', () {
    final sent = <bool>[];
    const channel = MethodChannel('vjod/background');

    Future<void> command(WidgetTester tester, String name) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall('command', name)),
        (_) {},
      );
      await h.settle(tester);
    }

    setUp(() {
      sent.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (c) async {
        if (c.method == 'start') sent.add((c.arguments as Map)['playing'] == true);
        return c.method == 'headphones' ? false : true;
      });
    });

    testWidgets('la pause laisse dormir le téléphone, une attente du réseau non', (tester) async {
      await film(tester);
      sent.clear();
      engine().setPlaying(false);
      engine().buffer(true);
      await tester.pump(const Duration(seconds: 10));
      expect(sent, isEmpty);
      engine().buffer(false);
      engine().setPlaying(true);
      await tester.pump();
      await command(tester, 'playPause');
      await tester.pump(const Duration(seconds: 4));
      expect(sent, [false]);
      await command(tester, 'playPause');
      expect(sent, [false, true]);
      await h.leave(tester);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('« Arrêter » ferme le lecteur même avec un menu ouvert', (tester) async {
      await film(tester);
      await openMenu(tester, Icons.info_outline_rounded);
      await command(tester, 'stop');
      await h.settle(tester);
      expect(find.text('accueil'), findsOneWidget);
      expect(find.byType(ProviderPlayerScreen), findsNothing);
      await tester.pump(const Duration(seconds: 10));
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  });
}
