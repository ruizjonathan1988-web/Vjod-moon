import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:moonfin/data/services/vjod/iptv_progress.dart';
import 'package:moonfin/data/services/vjod/xtream_catalog.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/ui/navigation/destinations.dart';
import 'package:moonfin/ui/screens/vjod/provider_player_screen.dart';
import 'package:moonfin/ui/screens/vjod/vod_engine.dart';
import 'package:moonfin/ui/screensaver/screensaver_controller.dart';

/// Un moteur qui ne lit rien : l'essai raconte ce qu'il ferait.
class FakeVodEngine implements VodEngine, SilentFileEngine {
  /// Ce qui a été demandé : « open … », « seek … », « pause », « stop »…
  static final log = <String>[];
  static final made = <FakeVodEngine>[];
  static int viewsCreated = 0;
  static FakeVodEngine get last => made.last;

  FakeVodEngine() {
    made.add(this);
  }

  final _position = StreamController<Duration>.broadcast();
  final _duration = StreamController<Duration>.broadcast();
  final _playing = StreamController<bool>.broadcast();
  final _buffering = StreamController<bool>.broadcast();
  final _errors = StreamController<String>.broadcast();
  final _first = StreamController<void>.broadcast();
  final _completed = StreamController<bool>.broadcast();
  final _tracks = StreamController<void>.broadcast();
  final _silent = StreamController<void>.broadcast();

  final opened = <({String url, Duration start})>[];
  bool isPlaying = false;

  /// Comme ExoPlayer : une nouvelle « joue encore » arrive après la pause.
  bool lateNews = false;
  bool disposed = false;

  @override
  bool durationKnown = true;
  @override
  bool canZoom = true;
  @override
  int? videoHeight;
  @override
  List<VodTrack> audio = [];
  @override
  List<VodTrack> subtitles = [];
  @override
  String? audioId;
  @override
  String? subtitleId;

  /// L'image arrive : durée, lecture, première image.
  void show(Duration duration) {
    _duration.add(duration);
    setPlaying(true);
    _buffering.add(false);
    _first.add(null);
  }

  void setPlaying(bool on) {
    isPlaying = on;
    _playing.add(on);
  }

  void firstPicture() => _first.add(null);
  void at(Duration p) => _position.add(p);
  void buffer(bool on) => _buffering.add(on);
  void fail([String message = 'coupé']) {
    setPlaying(false);
    _errors.add(message);
  }

  void end() {
    setPlaying(false);
    _completed.add(true);
  }

  void tracks() => _tracks.add(null);

  /// Le navigateur : l'image joue, sans son.
  void playsSilently() => _silent.add(null);

  @override
  Stream<void> get silent => _silent.stream;

  @override
  String get name => 'essai';
  @override
  Stream<Duration> get position => _position.stream;
  @override
  Stream<Duration> get duration => _duration.stream;
  @override
  Stream<bool> get playing => _playing.stream;
  @override
  Stream<bool> get buffering => _buffering.stream;
  @override
  Stream<String> get errors => _errors.stream;
  @override
  Stream<void> get firstFrame => _first.stream;
  @override
  Stream<bool> get completed => _completed.stream;
  @override
  Stream<void> get tracksChanged => _tracks.stream;

  @override
  Future<void> open(String url, Map<String, String> headers, {Duration start = Duration.zero}) async {
    opened.add((url: url, start: start));
    log.add('open $url @${start.inSeconds}');
  }

  @override
  Future<void> seek(Duration position) async => log.add('seek ${position.inSeconds}');
  @override
  bool reopensFor(Duration position) => false;
  @override
  Future<void> playOrPause() async {
    log.add(isPlaying ? 'pause' : 'play');
    setPlaying(!isPlaying);
  }

  @override
  Future<void> play() async {
    log.add('play');
    setPlaying(true);
  }

  @override
  Future<void> pause() async {
    log.add('pause');
    if (lateNews) setPlaying(true);
    setPlaying(false);
  }

  @override
  Future<void> stop() async => log.add('stop');
  @override
  Future<void> setVolume(double volume) async {}
  @override
  Future<void> setSpeed(double speed) async => log.add('speed $speed');
  @override
  Future<void> setZoom(VodZoom zoom) async {}
  @override
  Future<void> setAudio(VodTrack track) async {
    audioId = track.id;
    log.add('audio ${track.id}');
  }

  @override
  Future<void> setSubtitle(VodTrack? track) async {
    subtitleId = track?.id;
    log.add('subs ${track?.id}');
  }

  @override
  Future<void> styleSubtitles({required double scale, required bool raised}) async {}
  @override
  Future<void> setSubtitleDelay(double seconds) async => log.add('delay $seconds');
  @override
  Widget view({required double scale, required bool raised}) => const _FakeView();
  @override
  Future<void> dispose() async {
    disposed = true;
    log.add('dispose');
  }
}

/// L'image : compte combien de fois elle est recréée.
class _FakeView extends StatefulWidget {
  const _FakeView();
  @override
  State<_FakeView> createState() => _FakeViewState();
}

class _FakeViewState extends State<_FakeView> {
  @override
  void initState() {
    super.initState();
    FakeVodEngine.viewsCreated++;
  }

  @override
  Widget build(BuildContext context) => const ColoredBox(color: Colors.black);
}

/// Le vrai compte des lecteurs ouverts, sans verrou d'écran.
class FakeScreensaver extends Fake implements ScreensaverController {
  final holders = <Object>{};
  bool flag = false;
  @override
  void setPlaybackActive(bool active) => flag = active;
  @override
  void holdPlayback(Object player) => holders.add(player);
  @override
  void releasePlayback(Object player) => holders.remove(player);
}

class FakeCatalog extends Fake implements XtreamCatalog {
  final seriesAsked = <String>[];
  Map<int, List<XtreamEpisode>> seasons = {};
  List<XtreamTitle> copies = [];

  /// Le temps de réponse par copie, et les épisodes propres à une copie.
  Map<String, Duration> delays = {};
  Map<String, Map<int, List<XtreamEpisode>>> seasonsOf = {};
  int sourcesAsked = 0;

  @override
  Future<List<MaTvVodSource>> sourcesOf(XtreamTitle copy, {bool measure = false}) async {
    sourcesAsked++;
    await Future<void>.delayed(const Duration(seconds: 2));
    return const [];
  }

  @override
  List<XtreamTitle> copiesNow(XtreamKind kind, String tmdbId) => copies;
  @override
  Future<XtreamSeriesInfo> seriesInfo(String id, {String quality = '', int? source}) async {
    seriesAsked.add('$id|$quality|${source ?? ''}');
    final delay = delays[id];
    if (delay != null) await Future<void>.delayed(delay);
    return XtreamSeriesInfo(plot: '', cover: '', seasons: seasonsOf[id] ?? seasons);
  }

  @override
  String movieUrl(XtreamTitle movie, {String quality = '', int? source}) => 'https://exemple.test/film/${movie.id}.mkv';

  @override
  String episodeUrl(XtreamEpisode episode) => 'https://exemple.test/ep/${episode.id}.mkv';
}

XtreamEpisode fakeEpisode(int number, {String account = '1'}) =>
    XtreamEpisode(id: '$account-$number', season: 1, number: number, title: 'Épisode $number', extension: 'mkv');

XtreamTitle fakeCopy(String id, {String kind = 'movie', String tag = 'FR'}) =>
    XtreamTitle.fromMaTv({'kind': kind, 'id': id, 'name': 'Titre $id', 'tag': tag, 'tmdb': '42'});

const fakeFilm = IptvWatch(kind: 'movie', id: 'f1', name: 'Film', tmdb: '42');
const fakeFilmUrl = 'https://exemple.test/film.mkv';

IptvWatch fakeEpisodeWatch(int number) => IptvWatch(
  kind: 'series',
  id: 's1',
  name: 'Série',
  tmdb: '7',
  ep: '1-$number',
  ext: 'mkv',
  season: 1,
  episode: number,
);

/// Ma TV, pour la place gardée : ce qu'elle sait, et ce qu'on lui envoie.
class FakePlaces {
  Map<String, Object?>? progress;
  bool silent = false;

  /// Le temps qu'elle met à répondre.
  Duration delay = Duration.zero;
  final saved = <Map<String, Object?>>[];

  void remote(Duration at, {DateTime? when, bool done = false, String kind = 'movie', String id = 'f1', int episode = 0}) {
    progress = {
      'kind': kind,
      'id': id,
      'pos': at.inSeconds,
      'dur': 7200,
      'done': done,
      'at': (when ?? DateTime.now()).millisecondsSinceEpoch / 1000,
      if (episode > 0) ...{'ep': '1-$episode', 'season': 1, 'episode': episode},
    };
  }

  http.Client get client => MockClient((r) async {
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    if (r.method == 'POST') saved.add((jsonDecode(r.body) as Map).cast<String, Object?>());
    if (silent) return http.Response('', 503);
    if (r.method == 'POST') return http.Response('{}', 200);
    return http.Response(jsonEncode({'progress': progress}), 200);
  });
}

class ProviderPlayerHarness {
  late FakeScreensaver screensaver;
  late FakePlaces places;
  late FakeCatalog catalog;
  late GoRouter router;

  Future<void> setUp() async {
    screensaver = FakeScreensaver();
    places = FakePlaces();
    catalog = FakeCatalog();
    SharedPreferences.setMockInitialValues({});
    await GetIt.instance.reset();
    GetIt.instance.registerSingleton<ScreensaverController>(screensaver);
    FakeVodEngine.log.clear();
    FakeVodEngine.made.clear();
    FakeVodEngine.viewsCreated = 0;
    resetProviderPlayerMemory();
    ProviderPlayerScreen.engineForTest = FakeVodEngine.new;
    ProviderPlayerScreen.catalogForTest = catalog;
    ProviderPlayerScreen.recordingsForTest = () async => null;
    IptvProgressStore.contextForTest = (
      endpoint: (path, [params = const {}]) => Uri.https('exemple.test', path, params),
      user: 'jon',
    );
    IptvProgressStore.clientForTest = places.client;
  }

  Future<void> tearDown() async {
    ProviderPlayerScreen.engineForTest = null;
    ProviderPlayerScreen.catalogForTest = null;
    ProviderPlayerScreen.recordingsForTest = null;
    ProviderPlayerScreen.subtitlesForTest = null;
    IptvProgressStore.contextForTest = null;
    IptvProgressStore.clientForTest = null;
    await GetIt.instance.reset();
  }

  /// Une page d'accueil d'essai, puis le lecteur par-dessus.
  Future<void> start(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const Scaffold(body: Text('accueil'))),
        GoRoute(
          path: Destinations.providerPlayerPath,
          builder: (_, state) => ProviderPlayerScreen(
            key: state.pageKey,
            url: state.uri.queryParameters['url'] ?? '',
            title: state.uri.queryParameters['title'] ?? '',
            watch: IptvWatch.fromQuery(state.uri.queryParameters),
          ),
        ),
      ],
    );
    await tester.pumpWidget(MaterialApp.router(
      routerConfig: router,
      locale: const Locale('fr'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
    ));
    await tester.pump();
  }

  Future<void> open(WidgetTester tester, String url, {IptvWatch? watch, String title = 'Film'}) async {
    unawaited(router.push(Destinations.providerPlayer(url: url, title: title, watch: watch)));
    await settle(tester);
  }

  /// Quitte le lecteur et laisse finir les animations et les minuteurs.
  Future<void> leave(WidgetTester tester) async {
    router.go('/');
    await settle(tester);
    await tester.pump(const Duration(seconds: 10));
  }

  /// La roue de chargement tourne sans fin : pas de pumpAndSettle.
  Future<void> settle(WidgetTester tester, [int frames = 8]) async {
    for (var i = 0; i < frames; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Fait avancer la lecture de [from] à [to], seconde par seconde.
  Future<void> play(WidgetTester tester, Duration from, Duration to) async {
    final e = FakeVodEngine.last;
    for (var p = from; p <= to; p += const Duration(seconds: 1)) {
      e.at(p);
    }
    await tester.pump();
    await tester.pump();
  }
}
