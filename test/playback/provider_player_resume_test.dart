import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:moonfin/data/services/vjod/iptv_progress.dart';
import 'package:moonfin/data/services/vjod/ma_tv_ad_breaks.dart';
import 'package:moonfin/data/services/vjod/ma_tv_recordings.dart';
import 'package:moonfin/data/services/vjod/web_iptv.dart' show webSilentFileNote;
import 'package:moonfin/platform/pip_service.dart';
import 'package:moonfin/ui/screens/vjod/provider_player_screen.dart';
import 'package:moonfin/ui/screens/vjod/vod_engine.dart';
import 'package:moonfin/util/platform_detection.dart';

import '../util/provider_player_harness.dart';

const _two = Duration(hours: 2);
const _episode = Duration(minutes: 45);

Duration _m(int minutes, [int seconds = 0]) => Duration(minutes: minutes, seconds: seconds);

void main() {
  final h = ProviderPlayerHarness();
  setUp(h.setUp);
  tearDown(h.tearDown);

  FakeVodEngine engine() => FakeVodEngine.last;

  group('Reprise', () {
    testWidgets('l\'avance prise sur un autre appareil passe avant la place gardée ici', (tester) async {
      await h.start(tester);
      await h.open(tester, fakeFilmUrl, watch: fakeFilm);
      engine().show(_two);
      await tester.pump();
      await h.play(tester, _m(20), _m(20, 20));
      await h.leave(tester);
      expect(h.places.saved.last['pos'], _m(20, 20).inSeconds);

      h.places.remote(_m(70), when: DateTime.now().add(const Duration(minutes: 1)));
      await h.open(tester, fakeFilmUrl, watch: fakeFilm);
      expect(engine().opened.single.start, _m(69, 55));
      await h.leave(tester);
    });

    testWidgets('un film regardé jusqu\'au bout repart du début', (tester) async {
      await h.start(tester);
      await h.open(tester, fakeFilmUrl, watch: fakeFilm);
      engine().show(_two);
      await tester.pump();
      await h.play(tester, _m(117), _m(117, 10));
      await h.leave(tester);

      h.places.progress = null;
      await h.open(tester, fakeFilmUrl, watch: fakeFilm);
      expect(engine().opened.single.start, Duration.zero);
      await h.leave(tester);
    });

    testWidgets('sans réponse de Ma TV rien n\'est écrasé, et la place répondue en retard est proposée', (tester) async {
      h.places.remote(_m(70));
      h.places.delay = const Duration(seconds: 5);
      await h.start(tester);
      await h.open(tester, fakeFilmUrl, watch: fakeFilm);
      await tester.pump(const Duration(seconds: 3));
      await h.settle(tester);
      expect(engine().opened.single.start, Duration.zero);
      engine().show(_two);
      await tester.pump();
      await h.play(tester, Duration.zero, const Duration(seconds: 40));
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('Reprendre à 1:10:00'), findsOneWidget);
      // Au passage des trente secondes : la place d'ici n'efface pas l'autre.
      await tester.pump(const Duration(seconds: 30));
      expect(h.places.saved, isEmpty);

      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await h.settle(tester);
      await tester.tap(find.text('Reprendre à 1:10:00'));
      await tester.pump();
      expect(FakeVodEngine.log, contains('seek ${_m(70).inSeconds}'));
      await h.leave(tester);
    });

    testWidgets('tant que Ma TV ne dit pas où en était le film, rien n\'est envoyé', (tester) async {
      h.places.silent = true;
      await h.start(tester);
      await h.open(tester, fakeFilmUrl, watch: fakeFilm);
      engine().show(_two);
      await tester.pump();
      await h.play(tester, Duration.zero, _m(2));
      await tester.pump(const Duration(seconds: 31));
      expect(h.places.saved, isEmpty);
      // Elle répond enfin : plus rien à perdre, la place d'ici part.
      h.places.silent = false;
      await tester.pump(const Duration(seconds: 30));
      await tester.pump(const Duration(seconds: 30));
      expect(h.places.saved.single['pos'], 120);
      await h.leave(tester);
    });

    testWidgets('un envoi raté est refait', (tester) async {
      await h.start(tester);
      await h.open(tester, fakeFilmUrl, watch: fakeFilm);
      engine().show(_two);
      await tester.pump();
      h.places.silent = true;
      await h.play(tester, _m(20), _m(20, 20));
      await tester.pump(const Duration(seconds: 31));
      expect(h.places.saved, hasLength(1));
      h.places.silent = false;
      engine().setPlaying(false);
      await tester.pump(const Duration(seconds: 30));
      expect(h.places.saved, hasLength(2));
      await h.leave(tester);
      expect(h.places.saved, hasLength(2));
    });

    testWidgets('en pause, la même place n\'est pas renvoyée toutes les trente secondes', (tester) async {
      await h.start(tester);
      await h.open(tester, fakeFilmUrl, watch: fakeFilm);
      engine().show(_two);
      await tester.pump();
      await h.play(tester, _m(20), _m(20, 20));
      await tester.pump(const Duration(seconds: 31));
      expect(h.places.saved, hasLength(1));
      engine().setPlaying(false);
      await tester.pump(const Duration(minutes: 5));
      expect(h.places.saved, hasLength(1));
      await h.leave(tester);
      expect(h.places.saved, hasLength(1));
    });

    testWidgets('durée inconnue (version web) : ni « vu », ni épisode suivant', (tester) async {
      h.catalog.seasons = {1: [fakeEpisode(1), fakeEpisode(2)]};
      await h.start(tester);
      await h.open(tester, 'https://exemple.test/ep/1-1.mkv', watch: fakeEpisodeWatch(1));
      engine().durationKnown = false;
      engine().show(_m(10));
      await tester.pump();
      await h.play(tester, _m(9, 30), _m(9, 45));
      expect(find.textContaining('Épisode suivant'), findsNothing);
      await h.leave(tester);
      expect(h.places.saved.last['dur'], 0);
    });
  });

  group('Replay', () {
    final start = DateTime(2026, 12, 20, 20).millisecondsSinceEpoch ~/ 1000;
    final url = 'https://exemple.test/tv/replay/1.ts?start=$start&dur=90';
    const watch = IptvWatch(kind: 'replay', id: 'r1', name: 'Émission');
    int startOf(String u) => (int.parse(Uri.parse(u).queryParameters['start']!) - start) ~/ 60;

    testWidgets('la place gardée compte depuis le début de l\'émission', (tester) async {
      await h.start(tester);
      await h.open(tester, url, watch: watch);
      engine().show(Duration.zero);
      await tester.pump();
      h.places.remote(_m(30), kind: 'replay', id: 'r1');
      await h.leave(tester);

      await h.open(tester, url, watch: watch);
      expect(startOf(engine().opened.last.url), 30);
      engine().show(Duration.zero);
      await tester.pump();
      await h.play(tester, Duration.zero, _m(5));
      h.places.progress = null;
      await h.leave(tester);

      await h.open(tester, url, watch: watch);
      expect(startOf(engine().opened.last.url), 35);

      // « Depuis le début » y retourne vraiment.
      engine().show(Duration.zero);
      await h.settle(tester);
      await tester.tap(find.text('Depuis le début'));
      await h.settle(tester);
      expect(startOf(engine().opened.last.url), 0);
      await h.leave(tester);
    });

    testWidgets('+30 s avance, −10 s recule', (tester) async {
      await h.start(tester);
      await h.open(tester, url, watch: watch);
      engine().show(Duration.zero);
      await tester.pump();
      await h.play(tester, Duration.zero, _m(12, 10));
      await tester.sendKeyEvent(LogicalKeyboardKey.mediaFastForward);
      await h.settle(tester);
      expect(startOf(engine().opened.last.url), 13);
      engine().show(Duration.zero);
      await tester.pump();
      await h.play(tester, Duration.zero, const Duration(seconds: 5));
      await tester.sendKeyEvent(LogicalKeyboardKey.mediaRewind);
      await h.settle(tester);
      expect(startOf(engine().opened.last.url), 12);
      await h.leave(tester);
    });

    testWidgets('la langue choisie à la main reste après un saut', (tester) async {
      await h.start(tester);
      await h.open(tester, url, watch: watch);
      const tracks = [VodTrack('0', 'fre', ''), VodTrack('1', 'eng', '')];
      engine()
        ..audio = tracks
        ..audioId = '0'
        ..show(Duration.zero)
        ..tracks();
      await h.settle(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await h.settle(tester);
      await tester.tap(find.byIcon(Icons.audiotrack_outlined));
      await h.settle(tester);
      await tester.tap(find.text('Anglais'));
      await h.settle(tester);
      expect(engine().audioId, '1');

      engine().audioId = '0';
      await tester.sendKeyEvent(LogicalKeyboardKey.mediaFastForward);
      await h.settle(tester);
      engine().tracks();
      await tester.pump();
      expect(engine().audioId, '1');
      await h.leave(tester);
    });
  });

  group('Coupures', () {
    testWidgets('une coupure en plein film rouvre au même endroit, puis le dit', (tester) async {
      await h.start(tester);
      await h.open(tester, fakeFilmUrl, watch: fakeFilm);
      engine().show(_two);
      await tester.pump();
      await h.play(tester, _m(40), _m(40, 10));
      for (var i = 1; i <= 3; i++) {
        engine().fail();
        await tester.pump(const Duration(seconds: 8));
        await h.settle(tester);
        expect(engine().opened, hasLength(i + 1));
        expect(engine().opened.last.start, _m(40, 5));
        engine().show(_two);
        engine().at(_m(40, 10));
        await tester.pump();
      }
      engine().fail();
      await h.settle(tester);
      expect(find.textContaining('La lecture s\'est coupée'), findsOneWidget);

      await tester.tap(find.text('Réessayer'));
      await h.settle(tester);
      expect(find.textContaining('La lecture s\'est coupée'), findsNothing);
      expect(engine().opened.last.start, _m(40, 5));
      await h.leave(tester);
    });

    testWidgets('réseau encore coupé : les réouvertures échouent, puis le message, sans changer de version', (tester) async {
      h.catalog.copies = [fakeCopy('f1'), fakeCopy('f2')];
      await h.start(tester);
      await h.open(tester, fakeFilmUrl, watch: fakeFilm);
      engine().show(_two);
      await tester.pump();
      await h.play(tester, _m(40), _m(40, 10));
      for (var i = 0; i < 4; i++) {
        // mpv annonce le même échec plusieurs fois.
        engine().fail('tcp');
        engine().fail('ouverture');
        await tester.pump(const Duration(seconds: 9));
        await h.settle(tester);
      }
      expect(engine().opened.map((o) => o.url).toSet(), {fakeFilmUrl});
      expect(engine().opened, hasLength(4));
      expect(find.textContaining('La lecture s\'est coupée'), findsOneWidget);
      expect(h.screensaver.holders, isEmpty);
      await h.leave(tester);
    });

    testWidgets('la minuterie de sommeil pendant une coupure : le film revient, en pause', (tester) async {
      await h.start(tester);
      await h.open(tester, fakeFilmUrl, watch: fakeFilm);
      engine().show(_two);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await h.settle(tester);
      await tester.tap(find.byIcon(Icons.bedtime_outlined));
      await tester.pump(const Duration(minutes: 29, seconds: 58));
      await h.play(tester, _m(40), _m(40, 10));
      engine().fail();
      await h.settle(tester);
      engine().fail();
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 2));
      await h.settle(tester);
      expect(engine().opened, hasLength(3));
      engine().show(_two);
      await tester.pump();
      expect(FakeVodEngine.log.last, 'pause');
      expect(h.screensaver.holders, isEmpty);
      await h.leave(tester);
    });

    testWidgets('lu sans son dans le navigateur : rouvert au même endroit, en le disant', (tester) async {
      await h.start(tester);
      await h.open(tester, fakeFilmUrl, watch: fakeFilm);
      engine().show(_two);
      await tester.pump();
      await h.play(tester, _m(40), _m(40, 10));
      engine().playsSilently();
      await h.settle(tester);
      expect(engine().opened, hasLength(2));
      expect(engine().opened.last.url, fakeFilmUrl);
      expect(engine().opened.last.start, _m(40, 5));
      expect(find.text(webSilentFileNote), findsOneWidget);

      engine().show(_two);
      await h.settle(tester);
      expect(find.text(webSilentFileNote), findsNothing);
      await h.leave(tester);
    });

    testWidgets('en pause, le film rouvert reste en pause', (tester) async {
      await h.start(tester);
      await h.open(tester, fakeFilmUrl, watch: fakeFilm);
      engine().show(_two);
      await tester.pump();
      await h.play(tester, _m(40), _m(40, 10));
      await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlayPause);
      await tester.pump();
      FakeVodEngine.log.clear();
      engine().fail();
      await h.settle(tester);
      engine().show(_two);
      await tester.pump();
      expect(FakeVodEngine.log.last, 'pause');
      await h.leave(tester);
    });

    testWidgets('l\'image qui finit par arriver efface le message', (tester) async {
      await h.start(tester);
      await h.open(tester, fakeFilmUrl, watch: fakeFilm);
      engine().fail('pas de réponse');
      await h.settle(tester);
      expect(find.text('Réessayer'), findsOneWidget);
      engine().show(_two);
      await h.settle(tester);
      expect(find.text('Réessayer'), findsNothing);
      await h.leave(tester);
    });

    testWidgets('un flux arrêté loin de la fin est une coupure, pas la fin', (tester) async {
      await h.start(tester);
      await h.open(tester, fakeFilmUrl, watch: fakeFilm);
      engine().show(_two);
      await tester.pump();
      await h.play(tester, _m(40), _m(40, 10));
      engine().end();
      await h.settle(tester);
      expect(find.text('accueil'), findsNothing);
      expect(engine().opened, hasLength(2));
      await h.leave(tester);
    });
  });

  group('Fin et épisode suivant', () {
    testWidgets('un film fini se ferme et laisse la télé se mettre en veille', (tester) async {
      await h.start(tester);
      await h.open(tester, fakeFilmUrl, watch: fakeFilm);
      expect(h.screensaver.holders, hasLength(1));
      engine().show(_two);
      await tester.pump();
      await h.play(tester, _m(119, 40), _m(119, 59));
      engine().end();
      await h.settle(tester);
      expect(find.text('accueil'), findsOneWidget);
      expect(h.screensaver.holders, isEmpty);
      await tester.pump(const Duration(seconds: 30));
    });

    testWidgets('l\'ancien écran ne coupe pas le nouvel épisode et ne rend pas la veille', (tester) async {
      h.catalog.seasons = {1: [fakeEpisode(1), fakeEpisode(2)]};
      await h.start(tester);
      await h.open(tester, 'https://exemple.test/ep/1-1.mkv', watch: fakeEpisodeWatch(1));
      final first = engine();
      first.show(_episode);
      await tester.pump();
      await h.play(tester, _m(44, 20), _m(44, 30));
      await tester.tap(find.textContaining('Lire'));
      await h.settle(tester, 12);
      expect(engine(), isNot(same(first)));
      expect(first.disposed, isTrue);
      final log = FakeVodEngine.log;
      expect(log.indexOf('stop'), lessThan(log.indexOf('open https://exemple.test/ep/1-2.mkv @0')));
      expect(h.screensaver.holders, hasLength(1));
      // Ce que le nouvel épisode raconte n'est plus enregistré pour l'ancien.
      final saved = h.places.saved.length;
      first.at(_m(44, 50));
      await tester.pump(const Duration(seconds: 31));
      expect(h.places.saved, hasLength(saved));
      await h.leave(tester);
    });

    testWidgets('la minuterie de sommeil suit d\'un épisode à l\'autre', (tester) async {
      h.catalog.seasons = {1: [fakeEpisode(1), fakeEpisode(2)]};
      await h.start(tester);
      await h.open(tester, 'https://exemple.test/ep/1-1.mkv', watch: fakeEpisodeWatch(1));
      engine().show(_episode);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await h.settle(tester);
      await tester.tap(find.byIcon(Icons.bedtime_outlined));
      await tester.pump(const Duration(seconds: 7));
      await h.play(tester, _m(44, 20), _m(44, 30));
      await tester.tap(find.textContaining('Lire'));
      await h.settle(tester, 12);
      engine().show(_episode);
      await tester.pump();
      await h.play(tester, Duration.zero, const Duration(seconds: 10));
      expect(engine().isPlaying, isTrue);
      // L'heure vraie n'avance pas dans un essai : le compte entier est attendu.
      await tester.pump(const Duration(minutes: 30));
      expect(engine().isPlaying, isFalse);
      expect(h.screensaver.holders, isEmpty);
      await h.leave(tester);
    });

    testWidgets('« arrêt à la fin de l\'épisode » : rien ne s\'enchaîne', (tester) async {
      h.catalog.seasons = {1: [fakeEpisode(1), fakeEpisode(2)]};
      await h.start(tester);
      await h.open(tester, 'https://exemple.test/ep/1-1.mkv', watch: fakeEpisodeWatch(1));
      engine().show(_episode);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await h.settle(tester);
      for (var i = 0; i < 4; i++) {
        await tester.tap(find.byIcon(i == 0 ? Icons.bedtime_outlined : Icons.bedtime_rounded));
        await tester.pump();
      }
      // Une nouvelle en retard du moteur ne garde pas la télé allumée.
      engine().lateNews = true;
      await h.play(tester, _m(44, 20), _m(44, 50));
      expect(find.textContaining('Épisode suivant'), findsNothing);
      expect(engine().isPlaying, isTrue);
      await h.play(tester, _m(44, 50), _m(44, 59));
      expect(engine().isPlaying, isFalse);
      engine().at(_m(44, 59));
      engine().end();
      await tester.pump(const Duration(seconds: 20));
      expect(find.text('accueil'), findsNothing);
      expect(FakeVodEngine.made, hasLength(1));
      expect(h.screensaver.holders, isEmpty);
      await h.leave(tester);
    });

    group('enregistrement', () {
      const url = 'https://exemple.test/tv/rec/0a1b2c3d4e5f.ts';
      final watch = IptvWatch.recordingAt(url, name: 'Match')!;

      Future<void> leaveAt(WidgetTester tester, Duration at, {String status = 'done'}) async {
        final now = DateTime.now();
        ProviderPlayerScreen.recordingsForTest = () async => MaTvRecordings(items: [
          MaTvRecording(
            id: '0a1b2c3d4e5f', channelId: '1', channelName: 'Chaîne', title: 'Match',
            start: now.subtract(const Duration(hours: 3)), end: now, status: status,
          ),
        ]);
        await h.start(tester);
        await h.open(tester, url, watch: watch);
        engine().show(_m(120));
        await tester.pump();
        await h.play(tester, at - const Duration(seconds: 10), at);
        await h.leave(tester);
      }

      testWidgets('appli relancée ou autre appareil : il reprend à sa place', (tester) async {
        h.places.remote(_m(47), kind: 'replay', id: watch.id);
        await h.start(tester);
        await h.open(tester, url, watch: watch);
        // Cinq secondes plus tôt, comme pour un film.
        expect(engine().opened.last.start, _m(46, 55));
        await h.leave(tester);
      });

      testWidgets('au milieu : la place et la durée sont gardées', (tester) async {
        await leaveAt(tester, _m(47));
        expect(h.places.saved.last, containsPair('id', watch.id));
        expect(h.places.saved.last, containsPair('pos', _m(47).inSeconds));
        expect(h.places.saved.last, containsPair('dur', _m(120).inSeconds));
      });

      // 12 min avant la fin, Ma TV dirait « vu » et la place serait perdue.
      testWidgets('vers la fin : pas encore vu', (tester) async {
        await leaveAt(tester, _m(108));
        expect(h.places.saved.last, containsPair('pos', _m(108).inSeconds));
        expect(h.places.saved.last, containsPair('dur', 0));
      });

      // Ma TV enregistre trois minutes de plus que l'émission.
      testWidgets('au générique, avant la marge : vu', (tester) async {
        await leaveAt(tester, _m(117));
        expect(h.places.saved.last, containsPair('dur', _m(120).inSeconds));
      });

      testWidgets('on ne sait pas s\'il est fini : pas « vu »', (tester) async {
        await h.start(tester);
        await h.open(tester, url, watch: watch);
        engine().show(_m(120));
        await tester.pump();
        await h.play(tester, _m(119, 30), _m(119, 40));
        await h.leave(tester);
        expect(h.places.saved.last, containsPair('dur', 0));
      });

      testWidgets('encore en cours : jamais « vu »', (tester) async {
        await leaveAt(tester, _m(119, 40), status: 'recording');
        expect(h.places.saved.last, containsPair('dur', 0));
      });
    });

    testWidgets('au bout d\'un enregistrement en cours, la suite est rouverte', (tester) async {
      const url = 'https://exemple.test/tv/rec/abc.ts';
      final id = recordingIdOfUrl(url);
      expect(id, isNotNull);
      final now = DateTime.now();
      MaTvRecordings list(String status) => MaTvRecordings(items: [
        MaTvRecording(
          id: id!, channelId: '1', channelName: 'Chaîne', title: 'Match',
          start: now.subtract(const Duration(hours: 1)), end: now.add(const Duration(hours: 1)), status: status,
        ),
      ]);
      ProviderPlayerScreen.recordingsForTest = () async => list('recording');
      await h.start(tester);
      await h.open(tester, url);
      engine().show(_m(60));
      await tester.pump();
      await h.play(tester, _m(59, 30), _m(59, 59));
      engine().end();
      await h.settle(tester);
      expect(engine().opened, hasLength(2));
      expect(engine().opened.last.start, _m(59, 54));
      ProviderPlayerScreen.recordingsForTest = () async => list('done');
      engine().show(_m(60, 10));
      await tester.pump();
      await h.play(tester, _m(59, 54), _m(60, 9));
      engine().end();
      await h.settle(tester);
      expect(find.textContaining('Tu as rattrapé l\'enregistrement'), findsOneWidget);
      await tester.pump(const Duration(seconds: 30));
      await h.settle(tester);
      expect(engine().opened, hasLength(3));
      engine().show(_m(60, 20));
      await tester.pump();
      await h.play(tester, _m(60, 5), _m(60, 19));
      engine().end();
      await h.settle(tester);
      expect(find.text('accueil'), findsOneWidget);
      await tester.pump(const Duration(seconds: 30));
    });
  });

  testWidgets('télé : après la veille, le film rouvre au même endroit', (tester) async {
    PlatformDetection.setTvMode(true);
    addTearDown(() => PlatformDetection.setTvMode(false));
    await h.start(tester);
    await h.open(tester, fakeFilmUrl, watch: fakeFilm);
    engine().show(_two);
    await tester.pump();
    await h.play(tester, _m(40), _m(40, 10));
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pump();
    expect(FakeVodEngine.log.last, 'stop');
    engine().at(Duration.zero);
    for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await h.settle(tester);
    expect(engine().opened, hasLength(2));
    expect(engine().opened.last.start, _m(40, 5));
    await h.leave(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('téléphone : passer en petite fenêtre garde la même image', (tester) async {
    final pip = PipService();
    GetIt.instance.registerSingleton<PipService>(pip);
    await h.start(tester);
    await h.open(tester, fakeFilmUrl, watch: fakeFilm);
    engine().show(_two);
    await h.settle(tester);
    expect(FakeVodEngine.viewsCreated, 1);
    Future<void> small(bool on) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'org.moonfin.androidtv/pip',
        const StandardMethodCodec().encodeMethodCall(MethodCall('onPiPChanged', on)),
        (_) {},
      );
      await h.settle(tester);
    }

    await small(true);
    expect(find.byIcon(Icons.audiotrack_outlined), findsNothing);
    await small(false);
    expect(FakeVodEngine.viewsCreated, 1);
    await h.leave(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
