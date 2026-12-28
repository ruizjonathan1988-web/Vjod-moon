import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:moonfin/data/models/series_track_preference.dart';
import 'package:moonfin/data/services/vjod/iptv_progress.dart';
import 'package:moonfin/data/services/vjod/iptv_subtitles.dart';
import 'package:moonfin/data/services/vjod/ma_tv.dart';
import 'package:moonfin/data/services/vjod/series_choices.dart';
import 'package:moonfin/data/services/vjod/tv_sources.dart';
import 'package:moonfin/data/services/vjod/xtream_catalog.dart';
import 'package:moonfin/ui/screens/vjod/provider_player_screen.dart';
import 'package:moonfin/ui/screens/vjod/vod_engine.dart';
import 'package:moonfin/util/vjod_player_extras.dart';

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
    if (find.byIcon(icon).evaluate().isEmpty) {
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await h.settle(tester);
    }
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

  const french = VodTrack('1', 'fre', 'VF');
  const english = VodTrack('2', 'eng', 'VO');
  const forced = VodTrack('3', 'fre', 'Forcés');
  const full = VodTrack('4', 'fre', 'Complets');

  testWidgets('l\'épisode suivant garde le son, les sous-titres, la vitesse et le décalage', (tester) async {
    await episode(tester);
    engine()
      ..audio = [french, english]
      ..subtitles = [forced, full]
      ..tracks();
    await tester.pump();
    await openMenu(tester, Icons.audiotrack_outlined);
    await tester.tap(find.text('Anglais · VO'));
    await h.settle(tester);
    await openMenu(tester, Icons.subtitles_outlined);
    await tester.tap(find.text('Français · Complets'));
    await h.settle(tester);
    await openMenu(tester, Icons.subtitles_outlined);
    await tester.tap(find.text('Caler les sous-titres'));
    await h.settle(tester);
    await tester.tap(find.text('+1 s'));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await h.settle(tester);
    if (find.text('1x').evaluate().isEmpty) {
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await h.settle(tester);
    }
    await tester.tap(find.text('1x'));
    await h.settle(tester);
    await tester.tap(find.text(speedLabel(1.25)));
    await h.settle(tester);
    await h.play(tester, _m(44, 22), _m(44, 26));
    await tester.pump(const Duration(seconds: 7)); // Les boutons s'effacent.
    await tester.pump();
    await tester.tap(find.textContaining('Lire ('));
    await h.settle(tester, 12);
    expect(FakeVodEngine.made, hasLength(2));
    FakeVodEngine.log.clear();
    // L'épisode 2 range ses pistes dans un autre ordre.
    engine()
      ..audio = [const VodTrack('1', 'eng', 'VO'), const VodTrack('2', 'fre', 'VF')]
      ..audioId = '2'
      ..subtitles = [const VodTrack('3', 'fre', 'Complets'), const VodTrack('4', 'fre', 'Forcés')]
      ..show(_episode);
    await tester.pump();
    engine().tracks();
    await tester.pump();
    expect(engine().audioId, '1');
    expect(engine().subtitleId, '3');
    expect(FakeVodEngine.log, containsAll(['speed 1.25', 'delay 1.0']));
    await h.leave(tester);

    // Un film ouvert ensuite repart de zéro.
    FakeVodEngine.log.clear();
    await h.open(tester, fakeFilmUrl, watch: fakeFilm);
    engine().show(_two);
    await tester.pump();
    expect(FakeVodEngine.log, containsAll(['speed 1.0', 'delay 0.0']));
    await h.leave(tester);
  });

  testWidgets('un choix fait sur le serveur vaut pour l\'épisode lu par l\'IPTV', (tester) async {
    final keys = SeriesChoices.keys(name: 'Série');
    SeriesChoices.instance
      ..rememberAudio(keys, const SeriesTrackPreference(language: 'eng', title: 'English 5.1'))
      ..rememberSubtitles(keys, const SeriesTrackPreference(language: 'fra', title: 'fr', forced: false))
      ..rememberSpeed(keys, 1.5);
    await episode(tester);
    engine()
      ..audio = [french, english]
      ..subtitles = [forced, full]
      ..tracks();
    await tester.pump();
    expect(engine().audioId, '2');
    expect(engine().subtitleId, '4');
    expect(FakeVodEngine.log, contains('speed 1.5'));
    await h.leave(tester);
  });

  testWidgets('sous-titres coupés sur le serveur : l\'IPTV ne garde pas un vieux choix', (tester) async {
    await episode(tester);
    const unnamed = VodTrack('9', '', '');
    engine()
      ..audio = [english]
      ..subtitles = [unnamed]
      ..tracks();
    await tester.pump();
    await openMenu(tester, Icons.subtitles_outlined);
    await tester.tap(find.text('Sous-titres 1'));
    await h.settle(tester);
    expect(engine().subtitleId, '9');
    await h.leave(tester);
    SeriesChoices.instance.rememberSubtitlesFor('id', 'Série', SeriesTrackPreference.none);
    await h.open(tester, 'https://exemple.test/ep/1-2.mkv', watch: fakeEpisodeWatch(2));
    engine()
      ..audio = [english]
      ..subtitles = [unnamed]
      ..subtitleId = '9'
      ..show(_episode);
    engine().tracks();
    await tester.pump();
    expect(engine().subtitleId, isNull);
    await h.leave(tester);
  });

  testWidgets('sous-titres désactivés à la main : ils le restent à l\'épisode suivant', (tester) async {
    await episode(tester);
    engine()
      ..audio = [english]
      ..subtitles = [full]
      ..subtitleId = '4'
      ..tracks();
    await tester.pump();
    await openMenu(tester, Icons.subtitles_outlined);
    await tester.tap(find.text('Désactivés'));
    await h.settle(tester);
    await h.leave(tester);
    // Quitté, puis l'épisode suivant ouvert depuis la fiche.
    await h.open(tester, 'https://exemple.test/ep/1-2.mkv', watch: fakeEpisodeWatch(2));
    engine()
      ..audio = [english]
      ..subtitles = [full]
      ..subtitleId = '4'
      ..show(_episode);
    engine().tracks();
    await tester.pump();
    expect(engine().subtitleId, isNull);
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
    engine()
      ..subtitles = [const VodTrack('3', 'fre', 'Complets')]
      ..subtitleId = '3'
      ..tracks();
    await tester.pump();
    await openMenu(tester, Icons.subtitles_outlined);
    await tester.tap(find.text('Caler les sous-titres'));
    await h.settle(tester);
    // Rattraper une minute, sans que la barre se referme.
    for (var i = 0; i < 6; i++) {
      await tester.tap(find.text('+10 s'));
      await tester.pump();
    }
    FakeVodEngine.log.clear();
    engine().show(_two);
    await tester.pump();
    expect(FakeVodEngine.log, containsAll(['delay 60.0', 'speed 1.0']));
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

  testWidgets('changer de version avec la carte affichée ne casse pas l\'écran', (tester) async {
    h.catalog.copies = [fakeCopy('s1', kind: 'series'), fakeCopy('s2', kind: 'series', tag: 'EN')];
    h.catalog.seasonsOf = {
      's2': {1: [fakeEpisode(1, account: '2')]},
    };
    await episode(tester);
    await openMenu(tester, Icons.video_library_outlined);
    await tester.pump(const Duration(seconds: 2));
    await h.settle(tester);
    await h.play(tester, _m(44, 22), _m(44, 26));
    await tester.tap(find.textContaining('Anglais').last);
    await h.settle(tester);
    expect(tester.takeException(), isNull);
    expect(engine().opened.last.url, 'https://exemple.test/ep/2-1.mkv');
    expect(find.textContaining('Épisode suivant'), findsNothing);
    await h.leave(tester);
  });

  testWidgets('erreur pendant la carte « Épisode suivant » : OK réessaie', (tester) async {
    await episode(tester);
    await h.play(tester, _m(44, 22), _m(44, 26));
    await tester.pump();
    for (var i = 0; i < 4; i++) {
      engine().fail();
      await tester.pump(const Duration(seconds: 9));
      await h.settle(tester);
    }
    expect(find.text('Réessayer'), findsOneWidget);
    final before = engine().opened.length;
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await h.settle(tester);
    expect(engine().opened, hasLength(before + 1));
    engine().show(_episode);
    await tester.pump();
    await h.leave(tester);
  });

  testWidgets('échec avec un menu ouvert : le menu garde la télécommande, puis « Réessayer »', (tester) async {
    await h.start(tester);
    await h.open(tester, fakeFilmUrl, watch: fakeFilm);
    await openMenu(tester, Icons.info_outline_rounded);
    final menu = FocusManager.instance.primaryFocus;
    engine().fail();
    await h.settle(tester);
    expect(FocusManager.instance.primaryFocus, same(menu));
    await tester.tapAt(const Offset(5, 5));
    await h.settle(tester);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'ProviderPlayerRetry');
    await h.leave(tester);
  });

  testWidgets('version choisie sans l\'épisode, pendant un essai automatique : un message, pas une roue', (tester) async {
    h.catalog.copies = [
      for (final (id, tag) in [('s1', 'FR'), ('s2', 'FR'), ('s3', 'ES')]) fakeCopy(id, kind: 'series', tag: tag),
    ];
    h.catalog.seasonsOf = {'s3': {}};
    h.catalog.delays = {'s2': const Duration(seconds: 20)};
    await episode(tester, picture: false);
    engine().fail();
    await h.settle(tester);
    await openMenu(tester, Icons.video_library_outlined);
    await tester.pump(const Duration(seconds: 2));
    await h.settle(tester);
    await tester.tap(find.textContaining('Espagnol').last);
    await h.settle(tester);
    await tester.pump(const Duration(seconds: 25));
    await h.settle(tester);
    expect(find.text('Réessayer'), findsOneWidget);
    await h.leave(tester);
  });

  testWidgets('un même échec annoncé deux fois ne brûle qu\'une version', (tester) async {
    h.catalog.copies = [fakeCopy('f0'), fakeCopy('f1'), fakeCopy('f2')];
    await h.start(tester);
    await h.open(tester, 'https://exemple.test/film/f0.mkv', watch: const IptvWatch(kind: 'movie', id: 'f0', name: 'Film', tmdb: '42'));
    engine().fail('tcp');
    engine().fail('ouverture');
    await h.settle(tester);
    // La copie du départ, puis la suivante de la liste.
    expect(engine().opened.last.url, 'https://exemple.test/film/f1.mkv');
    expect(engine().opened, hasLength(2));
    await h.leave(tester);
  });

  testWidgets('doigt immobile sur la barre : elle reste, et le saut se fait', (tester) async {
    await film(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await h.settle(tester);
    final finger = await tester.startGesture(tester.getRect(find.byType(Slider)).center);
    await finger.moveBy(const Offset(40, 0));
    await tester.pump(const Duration(seconds: 7));
    expect(find.byType(Slider), findsOneWidget);
    await finger.up();
    await tester.pump();
    expect(asked('seek'), 1);
    await h.leave(tester);
  });

  testWidgets('image venue pendant un blocage : la suite est surveillée', (tester) async {
    await h.start(tester);
    await h.open(tester, fakeFilmUrl, watch: fakeFilm);
    engine().buffer(true);
    await tester.pump(const Duration(seconds: 40));
    engine().firstPicture();
    await tester.pump(const Duration(seconds: 36));
    expect(find.textContaining('trop lourde'), findsOneWidget);
    // La source repart : la télé reste allumée.
    engine().setPlaying(true);
    await h.play(tester, _m(1), _m(1, 3));
    expect(find.textContaining('trop lourde'), findsNothing);
    expect(h.screensaver.holders, hasLength(1));
    await h.leave(tester);
  });

  testWidgets('relancé depuis l\'écran verrouillé : la lecture compte de nouveau', (tester) async {
    await episode(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.mediaPause);
    await tester.pump();
    engine().setPlaying(true);
    await h.play(tester, _m(44, 22), _m(44, 26));
    expect(find.textContaining('Lire ('), findsOneWidget);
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

  testWidgets('un sous-titre téléchargé se cale sur la réplique, et le suivant repart de zéro', (tester) async {
    final asked = <String>[];
    ProviderPlayerScreen.subtitlesForTest = IptvSubtitles(
      maTv: MaTvClient(server: const TvSourcesServer(url: 'https://h.example', key: 'K')),
      httpClient: MockClient((r) async {
        asked.add(r.url.path.split('/').last);
        return http.Response(
          jsonEncode({'srt': '1\n00:19:00,000 --> 00:19:03,000\nBonjour\n', 'pick': asked.length, 'more': true}),
          200,
        );
      }),
    );
    await film(tester);
    await openMenu(tester, Icons.subtitles_outlined);
    expect(asked, ['subs_warm']);
    expect(find.text('Caler les sous-titres'), findsNothing);
    await tester.tap(find.text('Français'));
    await h.settle(tester);
    expect(asked, ['subs_warm', 'subs']);
    // Le message du bas s'en va.
    await tester.pump(const Duration(seconds: 5));
    await h.settle(tester);

    await openMenu(tester, Icons.subtitles_outlined);
    await tester.tap(find.text('Caler les sous-titres'));
    await h.settle(tester);
    engine().setPlaying(false);
    await tester.pump();
    await tester.tap(find.text('Caler sur une réplique'));
    await h.settle(tester);
    await tester.tap(find.text('Bonjour'));
    await h.settle(tester);
    expect(find.textContaining(RegExp(r'^\+6[1-3],\d s$')), findsOneWidget);
    // Le moteur n'en sait rien : il rouvrirait le film.
    expect(FakeVodEngine.log.where((l) => l.startsWith('delay') && l != 'delay 0.0'), isEmpty);
    // Calée, la réplique est à l'image.
    expect(find.text('Bonjour'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await h.settle(tester);

    await openMenu(tester, Icons.subtitles_outlined);
    await tester.tap(find.text('Essayer un autre sous-titre'));
    await h.settle(tester);
    await tester.pump(const Duration(seconds: 5));
    await h.settle(tester);
    await openMenu(tester, Icons.subtitles_outlined);
    expect(find.text('Décalage : Aucun'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await h.settle(tester);
    await h.leave(tester);
  });

  testWidgets('autre version : le sous-titre téléchargé reste, son décalage non', (tester) async {
    h.catalog.copies = [fakeCopy('f1'), fakeCopy('f2', tag: 'EN')];
    ProviderPlayerScreen.subtitlesForTest = IptvSubtitles(
      maTv: MaTvClient(server: const TvSourcesServer(url: 'https://h.example', key: 'K')),
      httpClient: MockClient((_) async => http.Response(
        jsonEncode({'srt': '1\n00:19:00,000 --> 00:19:03,000\nBonjour\n', 'pick': 0, 'more': false}),
        200,
      )),
    );
    await film(tester);
    await openMenu(tester, Icons.subtitles_outlined);
    await tester.tap(find.text('Français'));
    await h.settle(tester);
    await tester.pump(const Duration(seconds: 5));
    await h.settle(tester);
    await openMenu(tester, Icons.subtitles_outlined);
    await tester.tap(find.text('Caler les sous-titres'));
    await h.settle(tester);
    await tester.tap(find.text('+10 s'));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await h.settle(tester);

    await openMenu(tester, Icons.video_library_outlined);
    await tester.pump(const Duration(seconds: 2));
    await h.settle(tester);
    await tester.tap(find.textContaining('Anglais').last);
    await h.settle(tester);
    expect(find.textContaining('repart de zéro'), findsOneWidget);
    engine().show(_two);
    await tester.pump(const Duration(seconds: 5));
    await h.settle(tester);
    await openMenu(tester, Icons.subtitles_outlined);
    expect(find.text('Décalage : Aucun'), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await h.settle(tester);
    await h.leave(tester);
  });

  testWidgets('qualité baissée toute seule : la barre de calage se ferme et le décalage repart de zéro', (tester) async {
    h.catalog.copies = [
      XtreamTitle.fromMaTv({
        'kind': 'movie', 'id': 'f1', 'name': 'Film', 'tag': 'FR', 'tmdb': '42',
        'qualities': ['4K', '1080p', '720p', 'SD'],
      }),
    ];
    await film(tester);
    engine()
      ..subtitles = [const VodTrack('3', 'fre', 'Complets')]
      ..subtitleId = '3'
      ..tracks();
    await tester.pump();
    await openMenu(tester, Icons.subtitles_outlined);
    await tester.tap(find.text('Caler les sous-titres'));
    await h.settle(tester);
    await tester.tap(find.text('+10 s'));
    await tester.pump();
    final opened = engine().opened.length;
    engine().buffer(true);
    await tester.pump();
    await tester.pump(const Duration(seconds: 36));
    await h.settle(tester);
    expect(engine().opened, hasLength(opened + 1));
    expect(find.text('+10 s'), findsNothing);
    expect(find.textContaining('repart de zéro'), findsOneWidget);
    FakeVodEngine.log.clear();
    engine().show(_two);
    await tester.pump();
    expect(FakeVodEngine.log, contains('delay 0.0'));
    await h.leave(tester);
  });
}
