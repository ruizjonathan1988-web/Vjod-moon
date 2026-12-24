import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:moonfin/data/services/vjod/ma_tv.dart';
import 'package:moonfin/data/services/vjod/tv_sources.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/playback/iptv_exo_policy.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/screens/vjod_tv/ma_tv_player_screen.dart';
import 'package:moonfin/ui/screens/vjod_tv/tv_engine.dart';
import 'package:moonfin/ui/screensaver/screensaver_controller.dart';

import 'provider_player_harness.dart' show FakeScreensaver;

/// Un moteur de chaînes qui ne lit rien : l'essai raconte ce qu'il ferait.
class FakeTvEngine implements TvEngine {
  final log = <String>[];
  final opened = <Uri>[];
  Completer<void>? slowOpen;
  bool? muted;

  final _first = StreamController<void>.broadcast();
  final _buffering = StreamController<bool>.broadcast();
  final _errors = StreamController<String>.broadcast();
  final _completed = StreamController<bool>.broadcast();

  void picture() => _first.add(null);
  void buffer(bool on) => _buffering.add(on);
  void fail([String message = 'coupé']) => _errors.add(message);
  void end() => _completed.add(true);

  @override
  Duration position = Duration.zero;
  @override
  String get name => 'essai';
  @override
  Stream<void> get firstFrame => _first.stream;
  @override
  Stream<bool> get buffering => _buffering.stream;
  @override
  Stream<String> get errors => _errors.stream;
  @override
  Stream<bool> get completed => _completed.stream;

  @override
  Future<void> open(String url, {bool live = true}) async {
    opened.add(Uri.parse(url));
    log.add('open');
    position = Duration.zero;
    await slowOpen?.future;
  }

  @override
  Future<void> play() async => log.add('play');
  @override
  Future<void> pause() async => log.add('pause');
  @override
  Future<void> playOrPause() async => log.add('playOrPause');
  @override
  Future<void> seek(Duration position) async => log.add('seek ${position.inSeconds}');
  @override
  Future<void> stop() async => log.add('stop');
  @override
  Future<void> setMuted(bool muted) async => this.muted = muted;
  @override
  Future<void> setVolume(double volume) async {}
  @override
  Future<void> setSpeed(double speed) async => log.add('speed $speed');
  @override
  Widget view() => const ColoredBox(color: Colors.black);
  @override
  Future<void> dispose() async => log.add('dispose');
}

/// Le même, pris pour ExoPlayer : [lastTrouble] dit ce qui a raté.
class FakeExoTvEngine extends FakeTvEngine implements ExoTvEngine {
  @override
  ExoTrouble lastTrouble = ExoTrouble.unknown;
  @override
  bool get isPlaying => false;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeMaTv extends MaTvClient {
  _FakeMaTv(this._client) : super(httpClient: _client, server: _server);
  final http.Client _client;
  static const _server = TvSourcesServer(url: 'https://exemple.test', key: 'essai');

  @override
  String? get user => 'essai';
  @override
  TvSourcesClient sourcesClient() => TvSourcesClient(httpClient: _client, server: _server);
}

class MaTvPlayerHarness {
  late FakeTvEngine engine;
  late FakeScreensaver screensaver;
  late UserPreferences prefs;

  /// Toutes les demandes reçues par Ma TV.
  final asked = <Uri>[];
  final preferred = <String>[];

  /// Depuis quand Ma TV garde la chaîne ; null : rien de gardé.
  DateTime? kept;

  /// Fait attendre la réponse au retour en arrière.
  Completer<void>? slowShift;
  Map<String, List<Map<String, Object?>>> programs = {};

  /// Ce que répond le guide à chaque demande, dans l'ordre ; null : rien.
  final List<Future<Map<String, Object?>?> Function()> guide = [];

  late MaTvClient client;

  int count(String path) => asked.where((u) => u.path == path).length;

  static int secs(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

  static MaTvChannel channel(int n, {MaTvProgram? now, int replayDays = 7}) =>
      MaTvChannel(id: 'c$n', number: n, name: 'Chaîne $n', replayDays: replayDays, now: now);

  static MaTvProgram program(String title, {required Duration startedAgo, required Duration length}) {
    final start = DateTime.now().subtract(startedAgo);
    return MaTvProgram(title: title, start: start, end: start.add(length));
  }

  Future<http.Response> _answer(http.Request r) async {
    asked.add(r.url);
    http.Response json(Object? o) =>
        http.Response.bytes(utf8.encode(jsonEncode(o)), 200, headers: {'content-type': 'application/json'});
    switch (r.url.path) {
      case '/tv/api/shift':
        if (r.url.queryParameters['hold'] == null) await slowShift?.future;
        final from = kept;
        return json(from == null ? {'off': true} : {'from': secs(from), 'max_min': 180});
      case '/tv/api/channel':
        return json({
          'id': 'c${r.url.queryParameters['num']}',
          'num': int.parse(r.url.queryParameters['num']!),
          'sources': [
            {'k': 'a', 'n': 1, 'playing': true, 'h': 1080},
            {'k': 'b', 'n': 2, 'h': 720},
          ],
        });
      case '/tv/api/prefer':
        preferred.add('${(jsonDecode(r.body) as Map)['src']}');
        return json({'sources': []});
      case '/tv/api/epg':
        if (guide.isNotEmpty) {
          final got = await guide.removeAt(0)();
          return got == null ? http.Response('', 503) : json({'progs': got});
        }
        return json({'progs': programs});
      case '/tv/api/chans':
        final ids = r.url.queryParameters['ids'];
        return json({
          'chans': [
            for (final id in (ids ?? 'c1,c2,c3,c4,c5,c6,c7,c8').split(','))
              {
                'id': id,
                'num': int.parse(id.substring(1)),
                'name': 'Chaîne ${id.substring(1)}',
                'arc': 7,
                'now': {
                  't': 'À jour $id',
                  's': secs(DateTime.now()) - 60,
                  'e': secs(DateTime.now()) + 3600,
                },
              },
          ],
        });
      case '/tv/api/sports':
        return json({'events': []});
    }
    return http.Response('', 404);
  }

  Future<void> setUp() async {
    engine = FakeTvEngine();
    screensaver = FakeScreensaver();
    asked.clear();
    preferred.clear();
    programs = {};
    kept = null;
    slowShift = null;
    SharedPreferences.setMockInitialValues({});
    await GetIt.instance.reset();
    final store = PreferenceStore();
    await store.init();
    prefs = UserPreferences(store);
    GetIt.instance.registerSingleton<PreferenceStore>(store);
    GetIt.instance.registerSingleton<UserPreferences>(prefs);
    GetIt.instance.registerSingleton<ScreensaverController>(screensaver);
    MaTvPlayerScreen.engineForTest = () => engine;
    guide.clear();
    MaTvPlayerScreen.clientForTest = client = _FakeMaTv(MockClient(_answer));
  }

  Future<void> tearDown() async {
    MaTvPlayerScreen.engineForTest = null;
    MaTvPlayerScreen.clientForTest = null;
    await GetIt.instance.reset();
  }

  Future<void> open(
    WidgetTester tester,
    List<MaTvChannel> channels, {
    int at = 0,
    MaTvProgram? replay,
    String category = 'fav',
  }) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: nav,
      locale: const Locale('fr'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const Scaffold(body: Text('accueil')),
    ));
    unawaited(nav.currentState!.push(MaterialPageRoute<void>(
      builder: (_) => MaTvPlayerScreen(
        channels: channels,
        startIndex: at,
        categoryId: category,
        categoryLabel: 'Mes chaînes',
        startReplay: replay,
      ),
    )));
    await settle(tester);
  }

  Future<void> settle(WidgetTester tester, [int frames = 8]) async {
    for (var i = 0; i < frames; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> leave(WidgetTester tester) async {
    tester.state<NavigatorState>(find.byType(Navigator).first).popUntil((r) => r.isFirst);
    await settle(tester);
    await tester.pump(const Duration(seconds: 15));
  }
}
