import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:gamepads/gamepads.dart';
import 'package:playback_core/playback_core.dart';
import 'package:go_router/go_router.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/auth/models/user.dart';
import 'package:moonfin/auth/repositories/user_repository.dart';
import 'package:moonfin/data/services/retro_artwork/retro_artwork_activity_gate.dart';
import 'package:moonfin/data/services/vjod/ma_tv_reports.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/playback/game_failure.dart';
import 'package:moonfin/playback/game_netplay.dart';
import 'package:moonfin/playback/game_pile_mark.dart';
import 'package:moonfin/playback/native_game_player.dart';
import 'package:moonfin/playback/phone_pad/phone_pad_hub.dart';
import 'package:moonfin/playback/phone_pad/phone_pad_server.dart';
import 'package:moonfin/ui/navigation/app_router.dart';
import 'package:moonfin/ui/screens/playback/native_controller_mapping_screen.dart';
import 'package:moonfin/ui/screens/playback/native_game_player_screen.dart';
import 'package:moonfin/util/core_input_descriptors.dart';
import 'package:moonfin/util/focus/gamepad/gamepad_suppressor.dart';
import 'package:moonfin/util/game_cores.dart';
import 'package:moonfin/util/game_storage.dart';
import 'package:moonfin/util/games/game_exit_notice.dart';
import 'package:moonfin/util/games/romm.dart';
import 'package:moonfin/util/games/romm_service.dart';
import 'package:moonfin/util/native_controller_mapping.dart';
import 'package:moonfin/util/platform_detection.dart';
// Transitive via path_provider; not worth promoting to a direct pubspec.yaml
// dependency just for this test-only fake.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';

class _MockMediaServerClient extends Mock implements MediaServerClient {}

/// Real wakelock plugins talk to a native platform channel that has no
/// handler in the widget-test harness. See the identical stub in
/// game_emulator_screen_test.dart for why this is needed rather than a
/// channel mock.
class _FakeWakelockPlatform extends WakelockPlusPlatformInterface {
  @override
  Future<void> toggle({required bool enable}) async {}

  @override
  Future<bool> get enabled async => false;
}

/// GameStorage resolves its directories through path_provider, which has no
/// real platform implementation in a widget test. Routes everything into a
/// throwaway temp directory instead of throwing MissingPluginException.
class _FakePathProviderPlatform extends PathProviderPlatform {
  _FakePathProviderPlatform(this._root);

  final Directory _root;

  @override
  Future<String?> getApplicationSupportPath() async => '${_root.path}/support';

  @override
  Future<String?> getApplicationCachePath() async => '${_root.path}/cache';
}

/// Minimal GamesApi: only the calls _prepare() makes on the way to a live
/// texture are implemented meaningfully. downloadRom actually writes the ROM
/// bytes to disk so the "already downloaded" check that follows it succeeds.
class _FakeGamesApi extends GamesApi {
  @override
  Future<List<GameLibrary>> getLibraries() async => const [];

  @override
  Future<List<GameSystem>> getSystems(String libraryId) async => const [];

  @override
  Future<List<GameSummary>> getGames(
    String libraryId, {
    String? system,
  }) async => const [];

  @override
  Future<GameDetail?> getGame(String libraryId, String gameId) async =>
      const GameDetail(
        id: 'game1',
        title: 'Test Game',
        system: 'snes',
        core: 'snes',
        fileName: 'game.sfc',
        sizeBytes: 3,
        bios: [],
      );

  @override
  Future<GameDetail?> setGameCoreOverride(
    String libraryId,
    String gameId, {
    String? core,
  }) async => null;

  @override
  Future<GameDetail?> setGameBackendOverride(
    String libraryId,
    String gameId, {
    String? backend,
  }) async => null;

  @override
  String thumbUrl({
    required String libraryId,
    required String gameId,
    String kind = 'boxart',
  }) => '';

  @override
  String playerUrl({
    required String libraryId,
    required String gameId,
    required String core,
    String? romFileName,
    String? biosId,
    String? gameName,
    bool includeSaveUrl = false,
    String? saveId,
  }) => '';

  @override
  Future<void> downloadRom(
    String libraryId,
    String gameId,
    String destPath, {
    void Function(int received, int total)? onProgress,
  }) async {
    romDownloads++;
    final error = downloadError;
    if (error != null) throw error;
    await File(destPath).writeAsBytes([1, 2, 3]);
  }

  int romDownloads = 0;

  /// La connexion coupe pendant le téléchargement du jeu.
  Object? downloadError;

  @override
  Future<void> downloadBios(
    String libraryId,
    String biosId,
    String destPath,
  ) async {}

  /// Server-side saves, so a test can seed what a previous session stored and
  /// then read back what this session wrote.
  final Map<String, List<int>> saves = <String, List<int>>{};

  /// Serveur muet : lire la partie échoue (les réglages, eux, répondent).
  bool statesUnreachable = false;

  /// Serveur figé : enregistrer un réglage ne finit jamais.
  bool settingsStall = false;

  @override
  Future<List<int>?> getSave(String gameId, {String kind = 'state'}) async {
    if (kind == 'state') await pendingGet?.future;
    if (statesUnreachable && kind == 'state') {
      throw const SocketException('injoignable');
    }
    return saves[gameId];
  }

  @override
  Future<void> putSave(
    String gameId,
    List<int> data, {
    String kind = 'state',
  }) async {
    if (settingsStall && kind == 'settings') await Completer<void>().future;
    if (kind == 'state') {
      statePuts++;
      await pendingPut?.future;
    }
    saves[gameId] = data;
  }

  /// Serveur lent : la sauvegarde reste en route.
  Completer<void>? pendingPut;
  int statePuts = 0;

  /// Serveur lent : la sauvegarde demandée n'arrive pas encore.
  Completer<void>? pendingGet;
}

/// RomM coupé : il ne rend pas la partie, mais sait garder la nouvelle sur
/// l'appareil (voir romm_saves_test.dart).
class _SilentRomm extends RommGamesApi {
  _SilentRomm() : super('https://romm.exemple', 'rmm_jeton');

  final List<List<int>> kept = [];

  /// RomM revenu : la partie qu'il rend, une fois [pendingGet] passé.
  List<int>? back;
  Completer<void>? pendingGet;
  int stateReads = 0;

  /// Les parties que le jeu n'a pas prises, pas même lues ou non.
  final List<({bool unread})> untaken = [];

  @override
  Future<void> notTaken(String gameId, {bool unread = false}) async =>
      untaken.add((unread: unread));

  @override
  Future<GameDetail?> getGame(String libraryId, String gameId) =>
      _FakeGamesApi().getGame(libraryId, gameId);

  @override
  Future<void> downloadRom(
    String libraryId,
    String gameId,
    String destPath, {
    void Function(int received, int total)? onProgress,
  }) => _FakeGamesApi().downloadRom(libraryId, gameId, destPath);

  @override
  Future<List<int>?> getSave(String gameId, {String kind = 'state'}) async {
    if (kind != 'state') return null;
    stateReads++;
    await pendingGet?.future;
    return back ?? (throw RommException('RomM ne répond pas.'));
  }

  @override
  Future<void> putSave(
    String gameId,
    List<int> data, {
    String kind = 'state',
  }) async {
    if (kind == 'state') kept.add(data);
  }
}

/// Fake native player: lets the test drive _prepare() to a live texture and
/// then simulate a mid-game core crash by pushing an 'error' event, without a
/// native runner behind a method/event channel.
class _FakeNativeGamePlayer implements NativeGamePlayer {
  final _eventsController = StreamController<Map<String, dynamic>>.broadcast();
  int stopCount = 0;
  int pauseCount = 0;
  int resumeCount = 0;

  @override
  Stream<Map<String, dynamic>> get events => _eventsController.stream;

  @override
  Future<void> setPadState(
    int port,
    int lx,
    int ly,
    int rx,
    int ry, {
    int l2 = 0,
    int r2 = 0,
  }) async {}

  @override
  Future<int> analogStickPorts() async => 0;

  @override
  Future<void> setPointer(int port, bool pressed, int x, int y) async {}

  void emitError(String message) {
    _eventsController.add({'event': 'error', 'message': message});
  }

  void emitMenuPressed() {
    _eventsController.add({'event': 'menuPressed'});
  }

  void emitControllersChanged(int count, {bool navigationOnly = false}) {
    _eventsController.add({
      'event': 'controllersChanged',
      'count': count,
      'navigationOnly': navigationOnly,
    });
  }

  void emitCoreMessage(String message) {
    _eventsController.add({'event': 'coreMessage', 'message': message});
  }

  void emitButton(int index, bool pressed) {
    _eventsController.add({
      'event': 'button',
      'index': index,
      'pressed': pressed,
    });
  }

  void dispose() => _eventsController.close();

  /// The settings the screen resolved for this game and handed to the core.
  Map<String, String>? loadOptions;
  bool? hardwareRenderingEnabled;
  List<GameCoreOption> options = const [];

  /// Le moteur refuse de démarrer, avec cette erreur.
  Object? loadError;

  /// Retient le moteur pendant qu'il charge le jeu.
  Completer<void>? pendingLoad;

  /// Le moteur meurt dès ses premières images.
  String? diesOnStart;

  /// load, start et stop, dans l'ordre.
  final List<String> calls = [];
  String? loadSaveDir;
  String? loadGameId;

  int get loadCount => calls.where((call) => call == 'load').length;

  /// Les réglages lus sans lancer de jeu, pour l'écran d'erreur.
  List<GameCoreOption> probed = const [];

  @override
  Future<GameLoadInfo> load({
    required String core,
    String? corePath,
    required String romPath,
    required String systemDir,
    required String saveDir,
    required String gameId,
    Map<String, String>? options,
    bool hardwareRenderingEnabled = true,
  }) async {
    loadOptions = options;
    loadSaveDir = saveDir;
    loadGameId = gameId;
    calls.add('load');
    await pendingLoad?.future;
    final error = loadError;
    if (error != null) throw error;
    this.hardwareRenderingEnabled = hardwareRenderingEnabled;
    return const GameLoadInfo(
      textureId: 7,
      width: 256,
      height: 224,
      aspect: 4 / 3,
      fps: 60,
      sampleRate: 44100,
    );
  }

  @override
  Future<void> start() async {
    calls.add('start');
    final message = diesOnStart;
    if (message != null) emitError(message);
  }

  @override
  Future<void> pause() async {
    pauseCount++;
  }

  @override
  Future<void> resume() async {
    resumeCount++;
  }

  int restartCount = 0;

  @override
  Future<void> restart() async {
    restartCount++;
  }

  @override
  Future<void> stop() async {
    calls.add('stop');
    stopCount++;
  }

  /// Null captures nothing; a completer lets a test hold the save in flight.
  Completer<Uint8List?>? pendingSaveState;
  Uint8List? capturedState;
  int saveStateCount = 0;

  @override
  Future<Uint8List?> saveState() {
    saveStateCount++;
    return pendingSaveState?.future ?? Future.value(capturedState);
  }

  /// Les sauvegardes données au moteur, dans l'ordre.
  final List<List<int>> loadedStates = [];
  bool loadStateResult = true;
  Object? loadStateError;

  @override
  Future<bool> loadState(Uint8List data) async {
    final error = loadStateError;
    if (error != null) throw error;
    loadedStates.add(data);
    return loadStateResult;
  }
  @override
  Future<void> setFastForward(int factor) async {}
  @override
  Future<void> pulseButton(int index, {int durationMs = 150}) async {}
  /// Les boutons envoyés au jeu par le clavier.
  final List<int> masks = [];

  @override
  Future<void> setInput(int port, int mask) async => masks.add(mask);
  @override
  Future<List<GameCoreOption>> getOptions() async => options;
  @override
  Future<List<GameCoreOption>> probeOptions(
    String corePath,
    String systemDir,
  ) async => probed;
  /// Les réglages envoyés au moteur, le dernier de chacun.
  final Map<String, String> optionsSet = {};

  @override
  Future<void> setOption(String id, String value) async =>
      optionsSet[id] = value;

  /// What the loaded game currently has set. Cores publish per-game options
  /// (FBNeo's dipswitches are per driver), so this is deliberately NOT every
  /// option stored for the core.
  Map<String, String> currentOptions = const {};

  @override
  Future<Map<String, String>> getCurrentOptions() async => currentOptions;
  @override
  Future<int> controllerCount() async => 1;
  @override
  Future<List<CoreControllerType>> getControllerTypes() async => const [
    // Keep this non-empty: real cores expose capability lists, and the player
    // must preserve their nested generic type when publishing its snapshot.
    CoreControllerType(port: 0, id: 5, label: 'Classic'),
  ];
  @override
  Future<void> setControllerType(int port, int deviceType) async {}
  @override
  Future<CoreInputDescriptors> getInputDescriptors() async =>
      CoreInputDescriptors.empty;
}

/// Counts actual Navigator pops, distinct from pop *attempts* -- the bug
/// under test is a stranded route, not merely a call that never reaches it.
class _PopCountingObserver extends NavigatorObserver {
  int pops = 0;

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pops++;
    super.didPop(route, previousRoute);
  }
}

String? _highlightedOverlayRowLabel(WidgetTester tester) {
  for (final container in tester.widgetList<Container>(find.byType(Container))) {
    final decoration = container.decoration;
    if (decoration is BoxDecoration && decoration.color == Colors.white) {
      final labels = find.descendant(
        of: find.byWidget(container),
        matching: find.byType(Text),
      );
      if (labels.evaluate().isNotEmpty) {
        return (labels.first.evaluate().single.widget as Text).data;
      }
    }
  }
  return null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempRoot;
  late _MockMediaServerClient client;
  late _FakeNativeGamePlayer player;
  late _FakeGamesApi gamesApi;

  /// Les pannes parties vers Ma TV.
  late List<MaTvReport> reports;

  const nativeControl = MethodChannel('moonfin/native_game_control');

  /// Fait répondre le moteur en réseau : la partie s'ouvre, puis [status] dit
  /// où elle en est à chaque relève.
  void mockNetplay(Map<String, Object?> Function() status) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          nativeControl,
          (call) async => switch (call.method) {
            'netplayHost' || 'netplayJoin' => true,
            'netplayStatus' => status(),
            _ => null,
          },
        );
  }

  /// L'état de la partie vu par un invité ([phase] : LH_NP_*).
  Map<String, Object?> guestStatus({
    required int phase,
    int end = 0,
    int frame = 0,
    int myPorts = 0,
  }) => {
    'active': phase != 3,
    'state': phase,
    'endReason': end,
    'isHost': false,
    'delay': 3,
    'pingMs': 20,
    'resyncs': 0,
    'waitingMs': 0,
    'frame': frame,
    'devices': 2,
    'myPorts': myPorts,
    'usedPorts': 3,
  };

  /// Du vrai temps pour les accès disque, un par tour, jusqu'à [done].
  Future<void> letDiskWork(
    WidgetTester tester, {
    bool Function()? done,
  }) async {
    for (var i = 0; i < (done == null ? 15 : 120); i++) {
      if (done != null && done()) return;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    if (done != null) expect(done(), isTrue);
  }

  /// Ouvre le jeu depuis l'accueil et attend son image, ou [until].
  Future<void> openGame(
    WidgetTester tester, {
    NetplaySetup? netplay,
    bool startFresh = false,
    String core = 'snes',
    void Function(PhonePadServer server)? onPhonePads,
    Finder? until,
    GlobalKey<NavigatorState>? navigatorKey,
  }) async {
    final router = GoRouter(
      navigatorKey: navigatorKey,
      initialLocation: '/home',
      routes: [
        GoRoute(
          path: '/home',
          builder: (context, state) => const Scaffold(body: Text('home')),
        ),
        GoRoute(
          path: '/game',
          builder: (context, state) => NativeGamePlayerScreen(
            libraryId: 'lib1',
            gameId: 'game1',
            core: core,
            startFresh: startFresh,
            netplay: netplay,
            player: player,
            onPhonePads: onPhonePads,
          ),
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router,
        // The app wraps its navigator in an overlay the same way.
        builder: navigatorKey == null
            ? null
            : (_, child) =>
                  Overlay(initialEntries: [OverlayEntry(builder: (_) => child!)]),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
      ),
    );
    await tester.pumpAndSettle();
    router.push('/game');
    await tester.pump();
    // Un accès disque par tour : la pile du jeu, quand il y en a une, en
    // ajoute une dizaine.
    final wanted = until ?? find.byType(Texture);
    await letDiskWork(tester, done: () => wanted.evaluate().isNotEmpty);
    expect(wanted, findsOneWidget);
  }

  /// La pile de « game1 » sur cet appareil : [changed] quand le joueur a
  /// sauvegardé dans le jeu depuis sa sauvegarde VJOD.
  Future<GamePileMark> seedPile(
    WidgetTester tester, {
    required bool changed,
  }) async {
    final mark = await tester.runAsync(() async {
      final dir = (await GameStorage.saveDir()).path;
      final pile = File('$dir/game1.srm');
      final mark = GamePileMark(dir, 'game1');
      await pile.writeAsBytes([1, 2, 3]);
      await mark.remember();
      if (changed) await pile.writeAsBytes([4, 5, 6]);
      return mark;
    });
    return mark!;
  }

  /// Le joueur sauvegarde dans le jeu, sans passer par VJOD.
  Future<void> saveInGame(WidgetTester tester, List<int> pile) =>
      tester.runAsync(() async {
        final dir = (await GameStorage.saveDir()).path;
        await File('$dir/game1.srm').writeAsBytes(pile);
      });

  /// Menu › Quitter : les choix de sortie sont à l'écran.
  Future<void> openExitChoices(WidgetTester tester) async {
    player.emitMenuPressed();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Quitter'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Quitter'));
    await tester.pumpAndSettle();
  }

  /// Android et Linux jouent avec un moteur téléchargé : le voilà installé.
  Future<void> installSnesCore(WidgetTester tester) => tester.runAsync(() async {
    final coreId = libretroCoreId('snes')!;
    final dir = await coresDirectory();
    await dir.create(recursive: true);
    await File('${dir.path}/${coreFileName(coreId)}').writeAsBytes([0]);
    SharedPreferences.setMockInitialValues({
      installedCoresPreferenceKey: [coreId],
    });
    final store = PreferenceStore();
    await store.init();
    GetIt.instance.registerSingleton<PreferenceStore>(store);
  });

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('native_game_player_test');
    PathProviderPlatform.instance = _FakePathProviderPlatform(tempRoot);
    WakelockPlusPlatformInterface.instance = _FakeWakelockPlatform();
    // _backOut() awaits _restoreSystemUi()'s SystemChrome calls before
    // popping; without a handler these unmocked platform-channel calls would
    // throw and block the pop this test checks for.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async => null,
        );

    await GetIt.instance.reset();
    client = _MockMediaServerClient();
    gamesApi = _FakeGamesApi();
    when(() => client.gamesApi).thenReturn(gamesApi);
    // Emulator settings are keyed per device, so the screen reads this.
    when(() => client.deviceInfo).thenReturn(
      const DeviceInfo(
        id: 'device-1',
        name: 'Test Device',
        appName: 'Moonfin',
        appVersion: '0.0.0',
      ),
    );
    // Both game screens mix in GameAudioOwner, which resolves this.
    GetIt.instance.registerSingleton<PlaybackArbiter>(PlaybackArbiter());
    GetIt.instance.registerSingleton<MediaServerClient>(client);
    GetIt.instance.registerSingleton<RetroArtworkActivityGate>(
      RetroArtworkActivityGate(),
    );
    player = _FakeNativeGamePlayer();
    reports = [];
    sendGameFailure = (report, key) => reports.add(report);
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(nativeControl, null);
    await GetIt.instance.reset();
    player.dispose();
    await tempRoot.delete(recursive: true);
    // A couple of tests flip this to reach the TV-only notice gate; reset
    // unconditionally so it never leaks into a later test in this file.
    PlatformDetection.setTvMode(false);
  });

  // The warning exists to point at a BETTER option going unused, not at an
  // empty slot: a remote really does feed port 0, so with no gamepad connected
  // there is nothing to suggest and nothing worth interrupting for.
  group('Player 1 exit warning', () {
    const remote = NativeControllerDevice(
      id: 'remote',
      name: 'Remote',
      supported: false,
      assignable: false,
      deviceClass: NativeControllerDeviceClass.remote,
    );
    const keyboardOnPlayerOne = NativeControllerDevice(
      id: 'keyboard',
      name: 'Keyboard',
      port: 0,
      deviceClass: NativeControllerDeviceClass.keyboard,
    );
    const playerOneGamepad = NativeControllerDevice(
      id: 'pad',
      name: 'Gamepad',
      port: 0,
    );
    const playerTwoGamepad = NativeControllerDevice(
      id: 'pad2',
      name: 'Gamepad 2',
      port: 1,
    );

    test('a gamepad on Player 1 is silent', () {
      expect(playerOneWarningFor([playerOneGamepad]), isNull);
      expect(playerOneWarningFor([playerOneGamepad, remote]), isNull);
    });

    test('a keyboard deliberately pinned to Player 1 is silent', () {
      expect(playerOneWarningFor([keyboardOnPlayerOne]), isNull);
      expect(
        playerOneWarningFor([keyboardOnPlayerOne, playerTwoGamepad]),
        isNull,
      );
    });

    test('a remote with no gamepad to suggest is silent', () {
      expect(playerOneWarningFor([remote]), isNull);
      expect(playerOneWarningFor(const []), isNull);
    });

    test(
      'gamepads pinned past Player 1 warn, even with a remote connected',
      () {
        // The reported bug: pinning pads to Players 2-4 left port 0 without a
        // gamepad, and the connected remote silently satisfied the old check.
        expect(
          playerOneWarningFor([playerTwoGamepad, remote]),
          PlayerOneWarning.gamepadNotAssigned,
        );
        expect(
          playerOneWarningFor([playerTwoGamepad]),
          PlayerOneWarning.gamepadNotAssigned,
        );
      },
    );

    test("Player 1's pinned pad missing while another is connected warns", () {
      expect(
        playerOneWarningFor([
          playerTwoGamepad,
          remote,
        ], pinnedPlayerOneProfileId: 'gone'),
        PlayerOneWarning.assignedControllerMissing,
      );
    });

    test("Player 1's pinned pad missing with nothing to suggest is silent", () {
      expect(
        playerOneWarningFor([remote], pinnedPlayerOneProfileId: 'gone'),
        isNull,
      );
    });
  });

  // Windows and Linux read gamepads in Dart, and their triggers arrive as AXES
  // while the mapping stores them as BUTTONS (codes 1006/1007). These cover the
  // resolution both paths share, which is what stopped an analog trigger on
  // desktop from ever honouring its binding.
  test(
    'an unbound trigger resolves to no binding, so the caller keeps L2/R2',
    () {
      const empty = NativeControllerMapping.empty;
      expect(desktopBoundBit(empty, GamepadButton.leftTrigger), isNull);
      expect(desktopBoundBit(empty, GamepadButton.rightTrigger), isNull);
      expect(desktopBoundBit(null, GamepadButton.leftTrigger), isNull);
    },
  );

  group('the table handed to the native side', () {
    // This payload IS what the core plays with. The mapping menu resolves the
    // same way, so a regression here is invisible in the UI -- the menu would
    // still show the right buttons while the game used the wrong ones.
    const pad = 'android-p1';
    const gameId = 'hydro-thunder';
    final mapping = NativeControllerMapping.empty
        .withBinding(96, RetroPadButton.a)
        .withBindingForGame(gameId, 190, RetroPadButton.a)
        .withControllerType('fbneo', 5)
        .withSnap(gameId, StickSnapMode.fourWay);

    test('sends the current game own table, not the default', () {
      final sent =
          jsonDecode(controllerMappingsPayload({pad: mapping}, gameId))
              as Map<String, dynamic>;

      expect(sent[pad], {'190': RetroPadButton.a.retroPadIndex});
    });

    test('sends the default for a game that has not diverged', () {
      final sent =
          jsonDecode(controllerMappingsPayload({pad: mapping}, 'burgertime'))
              as Map<String, dynamic>;

      expect(sent[pad], {'96': RetroPadButton.a.retroPadIndex});
    });

    test('sends a table for every connected profile', () {
      final sent =
          jsonDecode(
                controllerMappingsPayload({
                  pad: mapping,
                  'android-p2': NativeControllerMapping.empty
                      .withBindingForGame(gameId, 191, RetroPadButton.b),
                }, gameId),
              )
              as Map<String, dynamic>;

      expect(sent.keys, containsAll(<String>[pad, 'android-p2']));
      expect(sent['android-p2'], {'191': RetroPadButton.b.retroPadIndex});
    });

    test('emits keycodes only, no metadata the parser would skip', () {
      final sent =
          jsonDecode(controllerMappingsPayload({pad: mapping}, gameId))
              as Map<String, dynamic>;

      final keys = (sent[pad] as Map<String, dynamic>).keys;
      expect(keys.every((key) => int.tryParse(key) != null), isTrue);
      expect(keys, isNot(contains('controllerTypes')));
      expect(keys, isNot(contains('snapByGame')));
    });
  });

  test('a rebound trigger resolves to the button it was bound to', () {
    final mapping = NativeControllerMapping(const {
      1006: RetroPadButton.a,
      1007: RetroPadButton.b,
    });

    expect(
      desktopBoundBit(mapping, GamepadButton.leftTrigger),
      1 << RetroPadButton.a.retroPadIndex,
    );
    expect(
      desktopBoundBit(mapping, GamepadButton.rightTrigger),
      1 << RetroPadButton.b.retroPadIndex,
    );
    // Not the hardwired L2/R2 bits the axis path used to send regardless.
    expect(desktopBoundBit(mapping, GamepadButton.leftTrigger), isNot(1 << 12));
    expect(
      desktopBoundBit(mapping, GamepadButton.rightTrigger),
      isNot(1 << 13),
    );
  });

  test('a default stops firing once another key is bound to its button', () {
    // Bindings are 1:1: binding the left trigger to RetroPad A must stop the
    // physical A from firing A as well.
    final mapping = NativeControllerMapping(const {1006: RetroPadButton.a});
    const aBit = 1 << 0;
    expect(
      desktopBitForButton(mapping, GamepadButton.leftTrigger, 1 << 12),
      aBit,
    );
    expect(desktopBitForButton(mapping, GamepadButton.a, aBit), isNull);
    // An unrelated button keeps its default.
    expect(desktopBitForButton(mapping, GamepadButton.b, 1 << 8), 1 << 8);
  });

  test('with no bindings every default is left alone', () {
    expect(desktopBitForButton(null, GamepadButton.a, 1 << 0), 1 << 0);
    expect(
      desktopBitForButton(
        NativeControllerMapping.empty,
        GamepadButton.a,
        1 << 0,
      ),
      1 << 0,
    );
  });

  test(
    'a rebound face button still resolves, and one binding does not move another',
    () {
      final mapping = NativeControllerMapping(const {1000: RetroPadButton.y});

      expect(
        desktopBoundBit(mapping, GamepadButton.a),
        1 << RetroPadButton.y.retroPadIndex,
      );
      expect(desktopBoundBit(mapping, GamepadButton.b), isNull);
      expect(desktopBoundBit(mapping, GamepadButton.leftTrigger), isNull);
    },
  );

  testWidgets(
    'back button escapes the error screen after a mid-game fatal error',
    (tester) async {
      // macOS bundles its cores, so _prepare() skips the download-manager/ABI
      // path entirely and goes straight from a resolved GamesApi through to
      // _player.load() -- the shortest real route to a live texture. Reset in
      // a finally block rather than addTearDown/tearDown: the binding's
      // "foundation debug var" invariant check runs directly after this test
      // body returns, before any package:test tearDown hook fires.
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        final observer = _PopCountingObserver();
        final router = GoRouter(
          initialLocation: '/home',
          observers: [observer],
          routes: [
            GoRoute(
              path: '/home',
              builder: (context, state) => const Scaffold(body: Text('home')),
            ),
            GoRoute(
              path: '/game',
              builder: (context, state) => NativeGamePlayerScreen(
                libraryId: 'lib1',
                gameId: 'game1',
                core: 'snes',
                startFresh: true,
                hardwareRenderingEnabled: false,
                player: player,
              ),
            ),
          ],
        );

        await tester.pumpWidget(
          MaterialApp.router(
            routerConfig: router,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
          ),
        );
        await tester.pumpAndSettle();

        router.push('/game');
        await tester.pump();
        // Not pumpAndSettle(): the loading screen's CircularProgressIndicator
        // animates indefinitely, so it never "settles" on its own. _prepare()
        // also does real (temp-dir-backed) file IO, which completes on the
        // real event loop rather than flutter_test's fake clock -- runAsync()
        // lets it actually progress between pumps that pick up the resulting
        // setState calls, and the explicit duration on pump() lets the
        // Cupertino-style route transition (macOS) finish too.
        for (
          var i = 0;
          i < 60 && find.byType(Texture).evaluate().isEmpty;
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(find.byType(NativeGamePlayerScreen), findsOneWidget);

        // Reached a live-texture state through the real _prepare() flow
        // (backed by the fake GamesApi/player above). Now fail the session
        // the way a core crash does.
        expect(find.byType(Texture), findsOneWidget);
        expect(player.hardwareRenderingEnabled, isFalse);

        player.emitError('core crashed');
        await tester.pump();

        expect(find.text('core crashed'), findsOneWidget);
        expect(find.byType(Texture), findsNothing);

        await tester.tap(find.byIcon(Icons.arrow_back));
        await tester.pumpAndSettle();

        expect(
          observer.pops,
          1,
          reason: 'a fatal error must not strand the user on the error screen',
        );
        expect(find.byType(NativeGamePlayerScreen), findsNothing);
        expect(find.text('home'), findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets('Save & exit keeps the game running when the save fails', (
    tester,
  ) async {
    // macOS bundles its cores, so _prepare() skips the download-manager/ABI
    // path entirely and goes straight from a resolved GamesApi through to
    // _player.load() -- the shortest real route to a live texture. Reset in
    // a finally block rather than addTearDown/tearDown: the binding's
    // "foundation debug var" invariant check runs directly after this test
    // body returns, before any package:test tearDown hook fires.
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final observer = _PopCountingObserver();
      final router = GoRouter(
        initialLocation: '/home',
        observers: [observer],
        routes: [
          GoRoute(
            path: '/home',
            builder: (context, state) => const Scaffold(body: Text('home')),
          ),
          GoRoute(
            path: '/game',
            builder: (context, state) => NativeGamePlayerScreen(
              libraryId: 'lib1',
              gameId: 'game1',
              core: 'snes',
              startFresh: true,
              player: player,
            ),
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      );
      await tester.pumpAndSettle();

      router.push('/game');
      await tester.pump();
      // Not pumpAndSettle(): the loading screen's CircularProgressIndicator
      // animates indefinitely, so it never "settles" on its own. _prepare()
      // also does real (temp-dir-backed) file IO, which completes on the
      // real event loop rather than flutter_test's fake clock -- runAsync()
      // lets it actually progress between pumps that pick up the resulting
      // setState calls, and the explicit duration on pump() lets the
      // Cupertino-style route transition (macOS) finish too.
      for (var i = 0; i < 60 && find.byType(Texture).evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(find.byType(NativeGamePlayerScreen), findsOneWidget);

      // Reached a live-texture state through the real _prepare() flow
      // (backed by the fake GamesApi/player above). Now fail the session
      // the way a core crash does.
      expect(find.byType(Texture), findsOneWidget);

      // Open the in-game overlay the way the Menu button does.
      player.emitMenuPressed();
      await tester.pumpAndSettle();

      // Exit sits below the fold in the action list at the test window size.
      await tester.scrollUntilVisible(
        find.text('Quitter'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      expect(find.text('Quitter'), findsOneWidget);

      await tester.tap(find.text('Quitter'));
      await tester.pumpAndSettle();
      expect(find.text('Continuer à jouer'), findsOneWidget);
      expect(find.text('Sauvegarder et quitter'), findsOneWidget);

      // The fake player's saveState() returns null, i.e. nothing was
      // captured, so the save cannot have landed.
      await tester.tap(find.text('Sauvegarder et quitter'));
      await tester.pumpAndSettle();

      expect(
        observer.pops,
        0,
        reason:
            'a failed save must not exit and discard the progress the '
            'warning is about',
      );
      expect(find.byType(NativeGamePlayerScreen), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('Save & exit shows a saving indicator and saves the state once', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final router = GoRouter(
        initialLocation: '/home',
        routes: [
          GoRoute(
            path: '/home',
            builder: (context, state) => const Scaffold(body: Text('home')),
          ),
          GoRoute(
            path: '/game',
            builder: (context, state) => NativeGamePlayerScreen(
              libraryId: 'lib1',
              gameId: 'game1',
              core: 'snes',
              startFresh: true,
              player: player,
            ),
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      );
      await tester.pumpAndSettle();

      router.push('/game');
      await tester.pump();
      for (var i = 0; i < 60 && find.byType(Texture).evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(find.byType(Texture), findsOneWidget);

      player.emitMenuPressed();
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Quitter'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Quitter'));
      await tester.pumpAndSettle();

      final pending = Completer<Uint8List?>();
      player.pendingSaveState = pending;
      await tester.tap(find.text('Sauvegarder et quitter'));
      await tester.pump();

      expect(find.text('Sauvegarde…'), findsOneWidget);
      expect(find.byType(NativeGamePlayerScreen), findsOneWidget);

      pending.complete(Uint8List.fromList([1, 2, 3]));
      // The indicator's spinner never settles, so pump in steps.
      for (var i = 0; i < 20 && find.text('home').evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(find.text('home'), findsOneWidget);
      expect(player.saveStateCount, 1);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('invité en ligne : le menu ne touche jamais à sa sauvegarde', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final key = gameStateKey('game1', 'snes');
      gamesApi.saves[key] = [9, 9, 9];
      player.capturedState = Uint8List.fromList([1, 2, 3]);
      mockNetplay(() => guestStatus(phase: 2, frame: 120, myPorts: 2));
      await openGame(tester, netplay: const NetplaySetup.join('100.64.0.2'));
      expect(player.loadedStates, isEmpty);

      player.emitMenuPressed();
      await tester.pumpAndSettle();
      expect(find.text('Sauvegarder la partie'), findsNothing);
      expect(find.text('Charger la sauvegarde'), findsNothing);
      expect(find.textContaining('Avance rapide'), findsNothing);
      expect(find.text('Recommencer'), findsNothing);
      // Les lignes retirées ne sont pas seulement plus bas dans la liste.
      expect(find.text('Réglages de l\'émulateur'), findsOneWidget);

      player.emitMenuPressed();
      await tester.pumpAndSettle();
      await openExitChoices(tester);
      expect(find.text('Sauvegarder et quitter'), findsNothing);
      expect(
        find.textContaining('ta sauvegarde à toi ne change pas'),
        findsOneWidget,
      );
      await tester.tap(find.text('Quitter le jeu'));
      await tester.pumpAndSettle();

      expect(find.text('home'), findsOneWidget);
      expect(gamesApi.saves[key], [9, 9, 9]);
      expect(player.saveStateCount, 0);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('invité resté dehors : il retrouve sa partie et peut sauvegarder', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      gamesApi.saves[gameStateKey('game1', 'snes')] = [9, 9, 9];
      // L'ami est injoignable : la partie finit sans avoir commencé.
      mockNetplay(() => guestStatus(phase: 3, end: 2));
      await openGame(tester, netplay: const NetplaySetup.join('100.64.0.2'));
      expect(player.loadedStates, [
        [9, 9, 9],
      ]);

      player.emitMenuPressed();
      await tester.pumpAndSettle();
      expect(find.text('Sauvegarder la partie'), findsOneWidget);
      expect(find.text('Charger la sauvegarde'), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('ami parti : rien de sa partie n\'est gardé, recommencer rend la '
      'sienne à l\'invité', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      gamesApi.saves[gameStateKey('game1', 'snes')] = [9, 9, 9];
      var phase = 2;
      mockNetplay(
        () => guestStatus(
          phase: phase,
          end: phase == 3 ? 1 : 0,
          frame: 120,
          myPorts: 2,
        ),
      );
      await openGame(tester, netplay: const NetplaySetup.join('100.64.0.2'));

      phase = 3;
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(player.loadedStates, isEmpty);
      player.emitMenuPressed();
      await tester.pumpAndSettle();
      expect(find.text('Sauvegarder la partie'), findsNothing);

      await tester.tap(find.text('Recommencer'));
      await tester.pumpAndSettle();
      player.emitMenuPressed();
      await tester.pumpAndSettle();
      expect(find.text('Sauvegarder la partie'), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('« Quitter sans sauvegarder » laisse la sauvegarde intacte', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final key = gameStateKey('game1', 'snes');
      gamesApi.saves[key] = [9, 9, 9];
      player.capturedState = Uint8List.fromList([1, 2, 3]);
      await openGame(tester);
      expect(player.loadedStates, [
        [9, 9, 9],
      ]);

      await openExitChoices(tester);
      await tester.tap(find.text('Quitter sans sauvegarder'));
      await tester.pumpAndSettle();

      expect(find.text('home'), findsOneWidget);
      expect(gamesApi.saves[key], [9, 9, 9]);
      expect(player.saveStateCount, 0);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('serveur figé : quitter n\'attend pas plus de quelques secondes', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      player.currentOptions = const {'option': 'valeur'};
      gamesApi.settingsStall = true;
      await openGame(tester);
      await openExitChoices(tester);
      await tester.tap(find.text('Quitter sans sauvegarder'));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Fermeture du jeu…'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);
      // Aucun réglage changé : rien à dire.
      expect(GameExitNotice.take('game1'), isNull);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('serveur figé : un réglage changé juste avant de quitter n\'est pas '
      'perdu en silence', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      player.options = const [
        GameCoreOption(
          id: 'option',
          label: 'Option',
          current: 'Default',
          choices: ['Default', 'Alternate'],
        ),
      ];
      player.currentOptions = const {'option': 'Alternate'};
      gamesApi.settingsStall = true;
      await openGame(tester);
      player.emitMenuPressed();
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Réglages de l\'émulateur'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Réglages de l\'émulateur'));
      await tester.pumpAndSettle();
      player.emitButton(7, true); // Droite : la valeur suivante.
      await tester.pumpAndSettle();
      expect(find.textContaining('Alternate'), findsOneWidget);
      // Retour deux fois : le menu, puis le jeu.
      player.emitButton(8, true);
      await tester.pumpAndSettle();
      player.emitButton(8, true);
      await tester.pumpAndSettle();
      await openExitChoices(tester);
      await tester.tap(find.text('Quitter sans sauvegarder'));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);
      expect(
        GameExitNotice.take('game1'),
        contains('n\'a pas été enregistré : le serveur ne répond pas'),
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('rejoindre un ami sans Ma TV : la phrase n\'accuse pas que le code', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      await openGame(tester, netplay: const NetplaySetup.joinViaMaTv('1234'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.textContaining('ou Ma TV ne répond pas. Tu joues seul.'),
        findsWidgets,
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('sauvegarder garde la sauvegarde d\'avant, qu\'on peut reprendre', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final key = gameStateKey('game1', 'snes');
      gamesApi.saves[key] = [9, 9, 9];
      player.capturedState = Uint8List.fromList([1, 2, 3]);
      await openGame(tester);
      await openExitChoices(tester);
      await tester.tap(find.text('Sauvegarder et quitter'));
      // La copie de côté est un vrai fichier : il faut du vrai temps.
      Future<void> untilTrue(bool Function() done) async {
        for (var i = 0; i < 60 && !done(); i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(done(), isTrue);
      }

      await untilTrue(() => find.text('home').evaluate().isNotEmpty);
      expect(gamesApi.saves[key], [1, 2, 3]);
      // Le ménage du fichier du jeu finit avant qu'on le relance.
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }

      await openGame(tester);
      expect(player.loadedStates.last, [1, 2, 3]);
      // Chercher la sauvegarde d'avant prend plusieurs accès disque.
      await letDiskWork(tester);
      player.emitMenuPressed();
      await tester.pumpAndSettle();
      final loadPrevious = find.text('Charger la sauvegarde d\'avant');
      await tester.scrollUntilVisible(
        loadPrevious,
        100,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      await tester.tap(loadPrevious);
      await untilTrue(() => player.loadedStates.length == 3);
      expect(player.loadedStates.last, [9, 9, 9]);
      // Reprendre l'ancienne ne range rien tout seul.
      expect(gamesApi.saves[key], [1, 2, 3]);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('une sauvegarde illisible au lancement est dite, et jamais '
      'remplacée à l\'aveugle', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final key = gameStateKey('game1', 'snes');
      gamesApi.saves[key] = [9, 9, 9];
      gamesApi.statesUnreachable = true;
      player.capturedState = Uint8List.fromList([1, 2, 3]);
      await openGame(tester);
      expect(player.loadedStates, isEmpty);
      expect(find.textContaining('le jeu part du début'), findsWidgets);

      await openExitChoices(tester);
      expect(find.textContaining('n\'a pas été reprise'), findsOneWidget);
      await tester.tap(find.text('Sauvegarder et quitter'));
      await tester.pumpAndSettle();
      expect(find.byType(NativeGamePlayerScreen), findsOneWidget);
      expect(gamesApi.saves[key], [9, 9, 9]);

      await tester.tap(find.text('Quitter sans sauvegarder'));
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);
      expect(gamesApi.saves[key], [9, 9, 9]);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('sauvegarde du jeu dont VJOD ne sait rien : il demande aussi', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      // Une sauvegarde VJOD faite sur un autre appareil : pas de marque ici.
      gamesApi.saves[gameStateKey('game1', 'snes')] = [9, 9, 9];
      await saveInGame(tester, [4, 5, 6]);
      await openGame(tester);
      await tester.pumpAndSettle();
      expect(player.loadedStates, isEmpty);
      expect(find.textContaining('ne sait pas si elle est plus'), findsOneWidget);
      expect(_highlightedOverlayRowLabel(tester), 'Celle du jeu');
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  /// Le profil Jellyfin qui joue.
  void playAs(String id) {
    if (!GetIt.instance.isRegistered<UserRepository>()) {
      GetIt.instance.registerSingleton<UserRepository>(UserRepository());
    }
    GetIt.instance<UserRepository>().setCurrentUser(
      PublicUser(id: id, name: id, serverId: 's', hasPassword: false),
    );
  }

  Future<void> quitWithoutSaving(WidgetTester tester) async {
    await letDiskWork(tester);
    await openExitChoices(tester);
    await tester.tap(find.text('Quitter sans sauvegarder'));
    await tester.pumpAndSettle();
    await letDiskWork(tester);
    expect(find.text('home'), findsOneWidget);
  }

  testWidgets('deux profils : la sauvegarde VJOD de l\'un n\'efface pas la '
      'partie de l\'autre', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      // La pile d'avant, commune aux deux.
      await saveInGame(tester, [4, 5, 6]);
      final piles = <String>[];
      for (final who in ['Alice-1', 'Bob-2']) {
        playAs(who);
        await openGame(tester);
        final pile = File('${player.loadSaveDir}/${player.loadGameId}.srm');
        piles.add(pile.path);
        // Chacun retrouve celle d'avant, et la suivante reste à lui.
        expect(await tester.runAsync(pile.readAsBytes), [4, 5, 6]);
        await tester.runAsync(() => pile.writeAsBytes([who.length, 1, 2]));
        await quitWithoutSaving(tester);
      }
      expect(piles.toSet(), hasLength(2));
      playAs('Alice-1');
      await openGame(tester);
      expect('${player.loadSaveDir}/${player.loadGameId}.srm', piles.first);
      expect(await tester.runAsync(File(piles.first).readAsBytes), [7, 1, 2]);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('« Charger la sauvegarde » après avoir sauvegardé dans le jeu : '
      'VJOD prévient avant d\'effacer', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      gamesApi.saves[gameStateKey('game1', 'snes')] = [9, 9, 9];
      await seedPile(tester, changed: false);
      // VJOD retient la pile un peu après avoir repris la partie, sans que rien
      // ne le montre : sa marque, vieillie exprès, redevient récente.
      final dir = (await tester.runAsync(GameStorage.saveDir))!.path;
      final mark = File('$dir/game1.srm.vu');
      final old = DateTime(2000);
      void ageMark() => mark.setLastModifiedSync(old);
      bool remembered() =>
          mark.lastModifiedSync().isAfter(old) && mark.lengthSync() == 40;

      ageMark();
      await openGame(tester);
      await letDiskWork(tester, done: remembered);
      expect(player.loadedStates, hasLength(1));
      await saveInGame(tester, [7, 8, 9]);

      // La suite elle-même, pas une durée fixe : elle ne suffit pas toujours
      // sur une machine chargée.
      Future<void> askToLoad(bool Function() done) async {
        player.emitMenuPressed();
        await tester.pumpAndSettle();
        await tester.tap(find.text('Charger la sauvegarde'));
        await letDiskWork(tester, done: done);
        await tester.pumpAndSettle();
      }

      final warning = find.textContaining('peut-être plus récente');
      bool warned() => warning.evaluate().isNotEmpty;

      await askToLoad(warned);
      expect(player.loadedStates, hasLength(1));
      expect(warning, findsOneWidget);
      expect(_highlightedOverlayRowLabel(tester), 'Garder ma partie');
      await tester.tap(find.text('Garder ma partie'));
      await letDiskWork(tester);
      expect(find.text('Charger quand même'), findsNothing);
      expect(player.loadedStates, hasLength(1));

      await askToLoad(warned);
      ageMark();
      await tester.tap(find.text('Charger quand même'));
      await letDiskWork(tester, done: remembered);
      await tester.pumpAndSettle();
      expect(player.loadedStates, hasLength(2));
      expect(find.text('Charger quand même'), findsNothing);

      // La pile vient d'être remplacée : plus rien à perdre, plus de question.
      await askToLoad(() => player.loadedStates.length == 3);
      expect(warning, findsNothing);
      expect(player.loadedStates, hasLength(3));
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('DS : la sauvegarde que l\'émulateur range lui-même compte aussi', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      playAs('Alice-1');
      gamesApi.saves[gameStateKey('game1', 'nds')] = [9, 9, 9];
      // melonDS écrit « <nom du jeu>.sav », jamais de .srm.
      await tester.runAsync(() async {
        final dir = (await GameStorage.saveDir()).path;
        await File('$dir/game.sav').writeAsBytes([4, 5, 6]);
      });
      await openGame(tester, core: 'nds');
      await tester.pumpAndSettle();
      expect(player.loadedStates, isEmpty);
      expect(find.text('Celle du jeu'), findsOneWidget);
      final sav = File('${player.loadSaveDir}/game.sav');
      expect(await tester.runAsync(sav.readAsBytes), [4, 5, 6]);

      await tester.tap(find.text('Celle de VJOD'));
      await letDiskWork(tester);
      expect(player.loadedStates, hasLength(1));
      // L'émulateur range la pile reprise un peu après : ce n'est pas le joueur
      // qui a sauvegardé, la question ne revient pas.
      await tester.runAsync(() => sav.writeAsBytes([1, 1, 2]));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(seconds: 1));
        await letDiskWork(tester);
      }
      await quitWithoutSaving(tester);
      await openGame(tester, core: 'nds');
      await letDiskWork(tester);
      expect(find.text('Celle du jeu'), findsNothing);
      expect(player.loadedStates, hasLength(2));

      // Une sauvegarde faite à l'instant n'est pas encore sur le disque : le
      // menu prévient toujours.
      player.emitMenuPressed();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Charger la sauvegarde'));
      final keep = find.text('Garder ma partie');
      await letDiskWork(tester, done: () => keep.evaluate().isNotEmpty);
      expect(keep, findsOneWidget);
      expect(player.loadedStates, hasLength(2));
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('Dreamcast : chaque profil a sa carte mémoire, et reprendre une '
      'partie VJOD ne l\'efface pas sans demander', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      late File shared;
      await tester.runAsync(() async {
        final system = (await GameStorage.systemDir()).path;
        shared = File('$system/dc/vmu_save_A1.bin');
        await shared.parent.create(recursive: true);
        await shared.writeAsBytes([1, 2]);
      });
      final dirs = <String>{};
      for (final who in ['Alice-1', 'Bob-22']) {
        playAs(who);
        await openGame(tester, core: 'dc');
        dirs.add(player.loadSaveDir!);
        expect(player.loadOptions?[dreamcastCardOption], 'All VMUs');
        final card = File('${player.loadSaveDir}/game.A1.bin');
        expect(await tester.runAsync(card.readAsBytes), [1, 2]);
        await tester.runAsync(() => card.writeAsBytes([who.length, 3]));
        await quitWithoutSaving(tester);
      }
      expect(dirs, hasLength(2));
      expect(await tester.runAsync(shared.readAsBytes), [1, 2]);

      gamesApi.saves[gameStateKey('game1', 'dc')] = [9, 9, 9];
      await openGame(tester, core: 'dc');
      await tester.pumpAndSettle();
      expect(player.loadedStates, isEmpty);
      expect(find.text('Celle du jeu'), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('DS : partir avant que l\'émulateur ait rangé la pile ne fait pas '
      'oublier la question', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      playAs('Alice-1');
      gamesApi.saves[gameStateKey('game1', 'nds')] = [9, 9, 9];
      await tester.runAsync(() async {
        final dir = (await GameStorage.saveDir()).path;
        await File('$dir/game.sav').writeAsBytes([4, 5, 6]);
      });
      await openGame(tester, core: 'nds');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Celle de VJOD'));
      await letDiskWork(tester);
      expect(player.loadedStates, hasLength(1));
      await quitWithoutSaving(tester);

      await openGame(tester, core: 'nds');
      await tester.pumpAndSettle();
      expect(find.text('Celle du jeu'), findsOneWidget);
      expect(player.loadedStates, hasLength(1));
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('RomM : la partie laissée pour « Celle du jeu » n\'est pas comptée '
      'comme vue', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final romm = _SilentRomm()..back = [9, 9, 9];
      when(() => client.gamesApi).thenReturn(romm);
      await seedPile(tester, changed: true);

      await openGame(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Celle du jeu'));
      await letDiskWork(tester);
      expect(romm.untaken, [(unread: false)]);
      await quitWithoutSaving(tester);

      // La réponse est retenue : pas de question, mais pas vue non plus.
      await openGame(tester);
      await letDiskWork(tester);
      expect(find.text('Celle du jeu'), findsNothing);
      expect(romm.untaken, hasLength(2));
      expect(player.loadedStates, isEmpty);
      await quitWithoutSaving(tester);

      // Celle de VJOD, elle, est bien prise.
      romm.back = [5, 5, 5];
      await openGame(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Celle de VJOD'));
      await letDiskWork(tester);
      expect(player.loadedStates, [
        [5, 5, 5],
      ]);
      expect(romm.untaken, hasLength(2));
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('« Celle de VJOD » que l\'émulateur refuse n\'est pas remplacée sans '
      'prévenir', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final key = gameStateKey('game1', 'snes');
      gamesApi.saves[key] = [9, 9, 9];
      player
        ..loadStateResult = false
        ..capturedState = Uint8List.fromList([1, 2, 3]);
      await seedPile(tester, changed: true);
      await openGame(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Celle de VJOD'));
      await letDiskWork(tester);

      player.emitMenuPressed();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sauvegarder la partie'));
      await letDiskWork(tester);
      expect(gamesApi.saves[key], [9, 9, 9]);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('sauvegarde faite dans le jeu depuis : VJOD demande, et ne remplace '
      'rien sans accord', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      gamesApi.saves[gameStateKey('game1', 'snes')] = [9, 9, 9];
      await seedPile(tester, changed: true);
      await openGame(tester);
      await tester.pumpAndSettle();
      expect(player.loadedStates, isEmpty);
      expect(find.textContaining('elle a changé depuis'), findsOneWidget);
      expect(_highlightedOverlayRowLabel(tester), 'Celle du jeu');

      await tester.tap(find.text('Celle du jeu'));
      await tester.pumpAndSettle();
      expect(find.text('Celle du jeu'), findsNothing);
      expect(player.loadedStates, isEmpty);

      // Celle de VJOD reste à portée dans le menu.
      player.emitMenuPressed();
      await tester.pumpAndSettle();
      expect(find.text('Charger la sauvegarde'), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('« Celle de VJOD » la reprend, et la question ne revient pas', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      gamesApi.saves[gameStateKey('game1', 'snes')] = [9, 9, 9];
      final pile = await seedPile(tester, changed: true);
      await openGame(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Celle de VJOD'));
      await tester.pumpAndSettle();
      expect(find.text('Celle de VJOD'), findsNothing);
      expect(player.loadedStates, [
        [9, 9, 9],
      ]);

      // La marque est un vrai fichier : il faut du vrai temps.
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(await tester.runAsync(pile.news), GamePileNews.none);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('« Celle du jeu » : la question ne revient que pour une autre '
      'sauvegarde VJOD', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final key = gameStateKey('game1', 'snes');
      gamesApi.saves[key] = [9, 9, 9];
      await seedPile(tester, changed: true);

      Future<void> open() async {
        await openGame(tester);
        await tester.pumpAndSettle();
      }

      Future<void> quit() async {
        await letDiskWork(tester);
        await openExitChoices(tester);
        await tester.tap(find.text('Quitter sans sauvegarder'));
        await tester.pumpAndSettle();
        await letDiskWork(tester);
        expect(find.text('home'), findsOneWidget);
      }

      await open();
      await tester.tap(find.text('Celle du jeu'));
      await tester.pumpAndSettle();
      await quit();

      for (var i = 0; i < 2; i++) {
        await open();
        expect(find.text('Celle du jeu'), findsNothing);
        await quit();
      }

      // Il continue de sauvegarder dans son jeu : même réponse.
      await saveInGame(tester, [7, 8, 9]);
      await open();
      expect(find.text('Celle du jeu'), findsNothing);
      await quit();
      expect(player.loadedStates, isEmpty);
      expect(gamesApi.saves[key], [9, 9, 9]);

      // Une sauvegarde VJOD faite ailleurs depuis : à lui de choisir.
      gamesApi.saves[key] = [5, 5, 5];
      await open();
      expect(find.text('Celle du jeu'), findsOneWidget);
      expect(player.loadedStates, isEmpty);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('sauvegarde faite dans le jeu pendant un envoi qui traîne : elle '
      'compte comme nouvelle', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final key = gameStateKey('game1', 'snes');
      gamesApi.saves[key] = [9, 9, 9];
      player.capturedState = Uint8List.fromList([1, 2, 3]);
      final pile = await seedPile(tester, changed: false);
      await openGame(tester);
      await letDiskWork(tester);

      final sending = gamesApi.pendingPut = Completer<void>();
      player.emitMenuPressed();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sauvegarder la partie'));
      await letDiskWork(tester);
      await saveInGame(tester, [7, 8, 9]);
      sending.complete();
      await letDiskWork(tester, done: () => gamesApi.saves[key]!.first == 1);
      await letDiskWork(tester);
      expect(await tester.runAsync(pile.news), GamePileNews.changed);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  /// Une ligne du menu, plus bas dans la liste s'il le faut.
  Future<void> tapRow(WidgetTester tester, String label) async {
    final row = find.text(label);
    await tester.scrollUntilVisible(
      row,
      100,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pump();
  }

  testWidgets('« Sauvegarder » deux fois puis « Quitter » : un seul envoi, et sa '
      'fin laisse la question à l\'écran', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final key = gameStateKey('game1', 'snes');
      player.capturedState = Uint8List.fromList([1, 2, 3]);
      await openGame(tester, startFresh: true);
      await letDiskWork(tester);

      final sending = gamesApi.pendingPut = Completer<void>();
      player.emitMenuPressed();
      await tester.pumpAndSettle();
      await tapRow(tester, 'Sauvegarder la partie');
      await letDiskWork(tester);
      await tapRow(tester, 'Sauvegarder la partie');
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.textContaining('déjà en train'), findsWidgets);
      // Un appui de plus ne la fait pas durer après la sauvegarde.
      await tapRow(tester, 'Sauvegarder la partie');
      expect(player.saveStateCount, 1);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(find.textContaining('déjà en train'), findsNothing);

      await tapRow(tester, 'Quitter');
      expect(find.text('Continuer à jouer'), findsOneWidget);
      final resumed = player.resumeCount;
      sending.complete();
      await letDiskWork(tester, done: () => gamesApi.saves[key] != null);
      await letDiskWork(tester);
      expect(gamesApi.saves[key], [1, 2, 3]);
      expect(find.text('Continuer à jouer'), findsOneWidget);
      expect(player.resumeCount, resumed);
      expect(find.text('Partie sauvegardée.'), findsWidgets);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('« Sauvegarder », puis quitter sans attendre : un envoi raté se dit '
      'même une fois le jeu fermé', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      player.capturedState = Uint8List.fromList([1, 2, 3]);
      await openGame(
        tester,
        startFresh: true,
        navigatorKey: appRouter.routerDelegate.navigatorKey,
      );
      await letDiskWork(tester);

      final sending = gamesApi.pendingPut = Completer<void>();
      player.emitMenuPressed();
      await tester.pumpAndSettle();
      await tapRow(tester, 'Sauvegarder la partie');
      await letDiskWork(tester);
      await tapRow(tester, 'Quitter');
      await tapRow(tester, 'Quitter sans sauvegarder');
      await letDiskWork(
        tester,
        done: () => find.text('home').evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();
      // Rien à dire quand la fiche demande : l'envoi est encore en route.
      expect(GameExitNotice.take('game1'), isNull);

      sending.completeError(const SocketException('injoignable'));
      await letDiskWork(tester);
      expect(
        find.text('Ta partie n\'a pas pu être sauvegardée.'),
        findsOneWidget,
      );
      expect(GameExitNotice.take('game1'), isNull);
      await tester.pump(const Duration(seconds: 8));
      await tester.pumpAndSettle();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('« Sauvegarder » puis « Sauvegarder et quitter » : la partie en '
      'route suffit', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      player.capturedState = Uint8List.fromList([1, 2, 3]);
      await openGame(tester, startFresh: true);
      await letDiskWork(tester);

      final sending = gamesApi.pendingPut = Completer<void>();
      player.emitMenuPressed();
      await tester.pumpAndSettle();
      await tapRow(tester, 'Sauvegarder la partie');
      await letDiskWork(tester);
      await tapRow(tester, 'Quitter');
      await tapRow(tester, 'Sauvegarder et quitter');
      await tester.pump();
      expect(find.text('Sauvegarde…'), findsOneWidget);

      sending.complete();
      await letDiskWork(
        tester,
        done: () => find.text('home').evaluate().isNotEmpty,
      );
      expect(player.saveStateCount, 1);
      expect(gamesApi.saves[gameStateKey('game1', 'snes')], [1, 2, 3]);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('partie reprise avant que la sauvegarde arrive : elle ne remplace '
      'pas ce qu\'on joue, et ça se dit', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      gamesApi.saves[gameStateKey('game1', 'snes')] = [9, 9, 9];
      await openGame(tester, startFresh: true);
      await letDiskWork(tester);

      final coming = gamesApi.pendingGet = Completer<void>();
      player.emitMenuPressed();
      await tester.pumpAndSettle();
      await tapRow(tester, 'Charger la sauvegarde');
      // Retour : le jeu reprend.
      player.emitMenuPressed();
      await tester.pumpAndSettle();
      expect(find.text('Reprendre'), findsNothing);
      final resumed = player.resumeCount;

      coming.complete();
      await letDiskWork(tester);
      expect(player.loadedStates, isEmpty);
      expect(player.resumeCount, resumed);
      expect(find.textContaining('arrivée trop tard'), findsWidgets);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('« Recommencer » et « Réinitialiser » qui traînent : rien ne '
      'repart une fois qu\'on est ailleurs', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      player.options = const [
        GameCoreOption(
          id: 'option',
          label: 'Option',
          current: 'a',
          choices: ['a', 'b'],
        ),
      ];
      await openGame(tester, startFresh: true);
      await letDiskWork(tester);
      player.emitMenuPressed();
      await tester.pumpAndSettle();
      await tapRow(tester, 'Réglages de l\'émulateur');
      await tester.pumpAndSettle();
      expect(find.text('Option:  a'), findsOneWidget);
      player.emitButton(8, true);
      await tester.pumpAndSettle();

      // Le serveur ne répond pas : l'attente dure quatre secondes.
      gamesApi.settingsStall = true;
      player.emitMenuPressed();
      await tester.pumpAndSettle();
      player.emitMenuPressed();
      await tester.pumpAndSettle();
      await tapRow(tester, 'Recommencer');
      await tapRow(tester, 'Quitter');
      var resumed = player.resumeCount;
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(milliseconds: 500));
      expect(player.restartCount, 0);
      expect(player.resumeCount, resumed);
      expect(find.text('Continuer à jouer'), findsOneWidget);
      expect(find.textContaining('n\'a pas recommencé'), findsWidgets);

      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();
      await tapRow(tester, 'Continuer à jouer');
      await tester.pumpAndSettle();
      player.emitMenuPressed();
      await tester.pumpAndSettle();
      await tapRow(tester, 'Réinitialiser les réglages de l\'émulateur');
      player.emitMenuPressed();
      await tester.pumpAndSettle();
      expect(find.text('Reprendre'), findsNothing);
      resumed = player.resumeCount;
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(milliseconds: 500));
      expect(player.restartCount, 0);
      expect(player.resumeCount, resumed);
      expect(find.textContaining('Réglages réinitialisés'), findsWidgets);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  /// « Sauvegarder la partie », menu ouvert puis refermé par la réponse.
  Future<void> saveFromMenu(WidgetTester tester) async {
    player.emitMenuPressed();
    await tester.pumpAndSettle();
    final row = find.text('Sauvegarder la partie');
    await tester.tap(row);
    await letDiskWork(tester, done: () => row.evaluate().isEmpty);
    await tester.pumpAndSettle();
  }

  /// La ligne n'apparaît qu'une fois une sauvegarde remplacée.
  Future<void> expectPreviousSave(WidgetTester tester) async {
    player.emitMenuPressed();
    await tester.pumpAndSettle();
    expect(
      find.text('Charger la sauvegarde d\'avant', skipOffstage: false),
      findsOneWidget,
    );
  }

  testWidgets('module muet au lancement : l\'ancienne sauvegarde n\'est jamais '
      'remplacée sans le dire', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final key = gameStateKey('game1', 'snes');
      gamesApi.saves[key] = [9, 9, 9];
      gamesApi.statesUnreachable = true;
      player.capturedState = Uint8List.fromList([1, 2, 3]);
      await openGame(tester);
      await letDiskWork(tester);

      await saveFromMenu(tester);
      expect(player.saveStateCount, 1);
      expect(gamesApi.saves[key], [9, 9, 9]);
      expect(find.textContaining('VJOD ne la remplace pas'), findsWidgets);

      // Il répond de nouveau : elle est toujours là, et le joueur l'apprend.
      gamesApi.statesUnreachable = false;
      await saveFromMenu(tester);
      expect(gamesApi.saves[key], [9, 9, 9]);
      expect(find.textContaining('rien n\'est remplacé'), findsWidgets);

      // Prévenu, il insiste : l'ancienne passe sous « d'avant ».
      await saveFromMenu(tester);
      expect(gamesApi.saves[key], [1, 2, 3]);
      await expectPreviousSave(tester);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('deux « Sauvegarder » pendant que VJOD vérifie l\'ancienne : aucun '
      'ne la remplace', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final key = gameStateKey('game1', 'snes');
      gamesApi.saves[key] = [9, 9, 9];
      gamesApi.statesUnreachable = true;
      player.capturedState = Uint8List.fromList([1, 2, 3]);
      await openGame(tester);
      await letDiskWork(tester);

      gamesApi.statesUnreachable = false;
      final checking = gamesApi.pendingGet = Completer<void>();
      for (var press = 0; press < 2; press++) {
        player.emitMenuPressed();
        await tester.pumpAndSettle();
        await tapRow(tester, 'Sauvegarder la partie');
        await letDiskWork(tester);
        // Retour : le jeu reprend.
        player.emitMenuPressed();
        await tester.pumpAndSettle();
      }
      checking.complete();
      await letDiskWork(tester);
      await tester.pumpAndSettle();
      expect(player.saveStateCount, 2);
      expect(gamesApi.saves[key], [9, 9, 9]);
      expect(find.textContaining('rien n\'est remplacé'), findsWidgets);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('sauvegarde refusée par l\'émulateur au lancement : pas perdue, '
      'donc pas remplacée sans le dire', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final key = gameStateKey('game1', 'snes');
      gamesApi.saves[key] = [9, 9, 9];
      player
        ..loadStateResult = false
        ..capturedState = Uint8List.fromList([1, 2, 3]);
      await openGame(tester);
      expect(find.textContaining('Elle n\'est pas perdue'), findsWidgets);
      await letDiskWork(tester);

      await saveFromMenu(tester);
      expect(gamesApi.saves[key], [9, 9, 9]);
      expect(find.textContaining('rien n\'est remplacé'), findsWidgets);
      await saveFromMenu(tester);
      expect(gamesApi.saves[key], [1, 2, 3]);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  /// « Sauvegarder », puis [label] pendant l'envoi, qui rate juste après.
  Future<void> failSaveBehind(WidgetTester tester, String label) async {
    final sending = gamesApi.pendingPut = Completer<void>();
    final sent = gamesApi.statePuts;
    player.emitMenuPressed();
    await tester.pumpAndSettle();
    await tapRow(tester, 'Sauvegarder la partie');
    await letDiskWork(tester, done: () => gamesApi.statePuts > sent);
    await tapRow(tester, label);
    await tester.pump(const Duration(milliseconds: 1500));
    expect(find.textContaining('finit de se sauvegarder'), findsWidgets);
    sending.completeError(const SocketException('disque plein'));
    await letDiskWork(tester);
    gamesApi.pendingPut = null;
    // Les phrases attendent leur tour.
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  }

  testWidgets('« Sauvegarder » raté : ni « Recommencer » ni « Charger » '
      'n\'effacent la partie', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final key = gameStateKey('game1', 'snes');
      gamesApi.saves[key] = [9, 9, 9];
      player.capturedState = Uint8List.fromList([1, 2, 3]);
      await openGame(tester);
      await letDiskWork(tester);
      final loaded = player.loadedStates.length;

      await failSaveBehind(tester, 'Recommencer');
      expect(player.restartCount, 0);
      expect(find.textContaining('n\'a pas recommencé'), findsWidgets);
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();

      await failSaveBehind(tester, 'Charger la sauvegarde');
      expect(player.loadedStates, hasLength(loaded));
      expect(find.textContaining('n\'a pas été chargée'), findsWidgets);
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();

      // Prévenu, le joueur insiste.
      player.emitMenuPressed();
      await tester.pumpAndSettle();
      await tapRow(tester, 'Recommencer');
      await tester.pumpAndSettle();
      expect(player.restartCount, 1);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('« Sauvegarder » raté pendant que les réglages s\'enregistrent : '
      'le jeu ne repart pas non plus', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      player
        ..capturedState = Uint8List.fromList([1, 2, 3])
        ..options = const [
          GameCoreOption(
            id: 'option',
            label: 'Option',
            current: 'a',
            choices: ['a', 'b'],
          ),
        ];
      await openGame(tester, startFresh: true);
      await letDiskWork(tester);
      // Ouverts une fois : « Recommencer » les enregistre d'abord, et le serveur
      // muet le retient quatre secondes.
      player.emitMenuPressed();
      await tester.pumpAndSettle();
      await tapRow(tester, 'Réglages de l\'émulateur');
      await tester.pumpAndSettle();
      expect(find.text('Option:  a'), findsOneWidget);
      player.emitButton(8, true);
      await tester.pumpAndSettle();
      player.emitMenuPressed();
      await tester.pumpAndSettle();
      expect(find.text('Reprendre'), findsNothing);
      gamesApi.settingsStall = true;

      await failSaveBehind(tester, 'Recommencer');
      expect(player.restartCount, 0);
      expect(find.textContaining('n\'a pas recommencé'), findsWidgets);
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();

      await failSaveBehind(
        tester,
        'Réinitialiser les réglages de l\'émulateur',
      );
      expect(player.restartCount, 0);
      expect(find.textContaining('sans relancer ta partie'), findsWidgets);
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('RomM muet au lancement, revenu ensuite : la partie d\'avant n\'est '
      'pas lue en sauvegardant, il la met de côté', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final romm = _SilentRomm();
      when(() => client.gamesApi).thenReturn(romm);
      player.capturedState = Uint8List.fromList([1, 2, 3]);
      await openGame(tester);
      await letDiskWork(tester);

      romm.back = [9, 9, 9];
      final reads = romm.stateReads;
      await saveFromMenu(tester);
      expect(romm.kept, [
        [1, 2, 3],
      ]);
      expect(romm.stateReads, reads);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('RomM : une partie que le jeu n\'a pas prise ne compte pas comme vue '
      'ici', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final romm = _SilentRomm();
      when(() => client.gamesApi).thenReturn(romm);
      // Muet au lancement, même si la fiche du jeu l'avait lue.
      await openGame(tester);
      await letDiskWork(tester);
      expect(romm.untaken, [(unread: true)]);
      romm.untaken.clear();

      Future<void> openMenu() async {
        ScaffoldMessenger.of(
          tester.element(find.byType(NativeGamePlayerScreen)),
        ).clearSnackBars();
        await tester.pumpAndSettle();
        player.emitMenuPressed();
        await tester.pumpAndSettle();
      }

      // Arrivée une fois le menu refermé.
      romm.back = [9, 9, 9];
      final coming = romm.pendingGet = Completer<void>();
      await openMenu();
      await tapRow(tester, 'Charger la sauvegarde');
      player.emitMenuPressed();
      await tester.pumpAndSettle();
      coming.complete();
      await letDiskWork(tester);
      expect(player.loadedStates, isEmpty);
      expect(romm.untaken, [(unread: false)]);

      Future<void> load() async {
        await openMenu();
        final row = find.text('Charger la sauvegarde');
        await tapRow(tester, 'Charger la sauvegarde');
        await letDiskWork(tester, done: () => row.evaluate().isEmpty);
        await tester.pumpAndSettle();
      }

      // Refusée par l'émulateur, puis l'émulateur lâche.
      player.loadStateResult = false;
      await load();
      expect(romm.untaken, hasLength(2));
      player.loadStateError = PlatformException(code: 'casse');
      await load();
      expect(romm.untaken, hasLength(3));

      // Prise : elle est vue ici.
      player
        ..loadStateError = null
        ..loadStateResult = true;
      await load();
      expect(player.loadedStates.last, [9, 9, 9]);
      expect(romm.untaken, hasLength(3));
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('RomM muet au lancement : « Sauvegarder » lui confie quand même la '
      'partie', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final romm = _SilentRomm();
      when(() => client.gamesApi).thenReturn(romm);
      player.capturedState = Uint8List.fromList([1, 2, 3]);
      await openGame(tester);
      expect(find.textContaining('le jeu part du début'), findsWidgets);

      await openExitChoices(tester);
      await tester.tap(find.text('Sauvegarder et quitter'));
      await letDiskWork(
        tester,
        done: () => find.text('home').evaluate().isNotEmpty,
      );
      expect(romm.kept, [
        [1, 2, 3],
      ]);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('RomM n\'a pas reçu la partie : « Sauvegarder » le dit tout de '
      'suite', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final romm = _SilentRomm();
      when(() => client.gamesApi).thenReturn(romm);
      player.capturedState = Uint8List.fromList([1, 2, 3]);
      await openGame(tester);
      await letDiskWork(tester);
      ScaffoldMessenger.of(
        tester.element(find.byType(NativeGamePlayerScreen)),
      ).clearSnackBars();
      await tester.pumpAndSettle();

      // Ce que fait putSave quand RomM se tait (voir romm_saves_test.dart).
      RommGamesApi.lastSaveKeptHere = true;
      player.emitMenuPressed();
      await tester.pumpAndSettle();
      final row = find.text('Sauvegarder la partie');
      await tester.tap(row);
      await letDiskWork(tester, done: () => row.evaluate().isEmpty);
      await tester.pump(const Duration(milliseconds: 500));
      expect(romm.kept, hasLength(1));
      expect(find.text(rommSaveKeptMessage), findsWidgets);
    } finally {
      RommGamesApi.lastSaveKeptHere = false;
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('sauvegarde du jeu impossible à écrire : l\'avis se lit par-dessus '
      'le menu, et attend le retour dans l\'appli', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    const avis = 'La sauvegarde faite dans le jeu n\'a pas pu être enregistrée';
    try {
      await openGame(tester);
      player.emitMenuPressed();
      await tester.pumpAndSettle();
      player.emitCoreMessage(avis);
      await tester.pumpAndSettle();
      // Dessiné après le menu dans la même pile, donc devant son voile.
      final ordre = tester.allElements.toList();
      expect(
        ordre.indexOf(tester.element(find.text(avis))),
        greaterThan(ordre.indexOf(tester.element(find.text('Reprendre')))),
      );
      await tester.pump(const Duration(seconds: 7));
      expect(find.text(avis), findsNothing);

      // Accueil : la pause d'arrière-plan fait la même découverte.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      player.emitCoreMessage(avis);
      await tester.pump(const Duration(seconds: 60));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text(avis), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
      expect(find.text(avis), findsNothing);
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('pile inchangée : la sauvegarde VJOD est reprise sans question', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      gamesApi.saves[gameStateKey('game1', 'snes')] = [9, 9, 9];
      await seedPile(tester, changed: false);
      await openGame(tester);
      await tester.pumpAndSettle();
      expect(player.loadedStates, [
        [9, 9, 9],
      ]);
      expect(find.text('Celle du jeu'), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('partie d\'un ami quittée : le jeu reste sur l\'appareil pour la '
      'suivante', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final dir = (await tester.runAsync(
        () => GameStorage.romDir('lib1', 'game1'),
      ))!;
      final rom = File('${dir.path}/game.sfc');

      mockNetplay(() => guestStatus(phase: 2, frame: 120, myPorts: 2));
      await openGame(tester, netplay: const NetplaySetup.join('100.64.0.2'));
      await openExitChoices(tester);
      await tester.tap(find.text('Quitter le jeu'));
      await tester.pumpAndSettle();
      await letDiskWork(tester);
      expect(find.text('home'), findsOneWidget);
      expect(rom.existsSync(), isTrue);

      // Seul, comme avant : rien ne reste une fois le jeu quitté.
      await openGame(tester);
      await openExitChoices(tester);
      await tester.tap(find.text('Quitter sans sauvegarder'));
      await tester.pumpAndSettle();
      await letDiskWork(tester);
      expect(find.text('home'), findsOneWidget);
      expect(rom.existsSync(), isFalse);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('jeu qui ne démarre pas : « Remettre par défaut » répare ses '
      'réglages à lui', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final coreId = libretroCoreId('snes')!;
      final own = 'moonfin-native-$coreId-game1-device-1';
      gamesApi.saves[own] = 'option=casse'.codeUnits;
      await tester.runAsync(() async {
        final dir = await coresDirectory();
        await dir.create(recursive: true);
        await File('${dir.path}/${coreFileName(coreId)}').writeAsBytes([0]);
      });
      player.loadError = PlatformException(code: 'load_failed');
      player.probed = const [
        GameCoreOption(
          id: 'option',
          label: 'Option',
          current: 'bon',
          choices: ['bon', 'casse'],
        ),
      ];
      // La page des réglages a son propre lecteur, par le canal.
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            nativeControl,
            (call) async => call.method == 'probeOptions'
                ? [
                    {
                      'id': 'option',
                      'label': 'Option',
                      'current': 'bon',
                      'choices': [
                        {'value': 'bon'},
                        {'value': 'casse'},
                      ],
                    },
                  ]
                : null,
          );
      final settings = find.text('Réglages de l\'émulateur');
      await openGame(tester, until: settings);
      expect(player.loadOptions?['option'], 'casse');

      await tester.tap(settings);
      final reset = find.text('Remettre par défaut');
      await letDiskWork(tester, done: () => reset.evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      expect(find.text('casse'), findsOneWidget);
      await tester.tap(reset);
      await tester.pumpAndSettle();
      expect(String.fromCharCodes(gamesApi.saves[own]!), 'option=bon');
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  final retry = find.text('Réessayer');

  /// « Réessayer » sous la télécommande, sans rien avoir touché.
  bool retryFocused() =>
      FocusManager.instance.primaryFocus?.debugLabel == 'Réessayer';

  testWidgets('connexion coupée : une phrase simple, « Réessayer » déjà choisi, '
      'et le jeu part au deuxième essai', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      gamesApi.downloadError = DioException.connectionError(
        requestOptions: RequestOptions(path: 'https://serveur.exemple/jeu.sfc'),
        reason: 'Connection reset',
      );
      await openGame(tester, until: retry);
      expect(find.text(gameConnectionLostMessage), findsOneWidget);
      expect(find.textContaining('DioException'), findsNothing);
      // Un autre lecteur n'y changerait rien.
      expect(find.textContaining('EmulatorJS'), findsNothing);
      await tester.pump();
      expect(retryFocused(), isTrue);
      // La manette de l'ordinateur, lue par l'appli, y arrive aussi.
      expect(GamepadSuppressor.suppressed, isFalse);
      expect(reports.single.message, contains('réseau, connectionError'));
      expect(reports.single.message, isNot(contains('exemple')));
      expect(reports.single.where, 'jeu');

      gamesApi.downloadError = null;
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await letDiskWork(
        tester,
        done: () => find.byType(Texture).evaluate().isNotEmpty,
      );
      expect(retry, findsNothing);
      expect(gamesApi.romDownloads, 2);
      expect(GamepadSuppressor.suppressed, isTrue);

      // Et le clavier joue de nouveau.
      player.masks.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      expect(player.masks, [1, 0]);

      await tester.pumpWidget(const SizedBox());
      expect(GamepadSuppressor.suppressed, isFalse);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('« Réessayer » deux fois de suite n\'ouvre qu\'un jeu', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      player.loadError = PlatformException(code: 'load_failed');
      await openGame(tester, until: retry);
      expect(find.text('L\'émulateur de ce jeu ne démarre pas.'), findsOneWidget);
      expect(reports.single.message, contains('moteur, load_failed'));
      expect(reports.single.title, isEmpty);

      player.loadError = null;
      await tester.tap(retry);
      await tester.tap(retry, warnIfMissed: false);
      await letDiskWork(
        tester,
        done: () => find.byType(Texture).evaluate().isNotEmpty,
      );
      await letDiskWork(tester);
      expect(player.loadCount, 2);
      expect(find.byType(Texture), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('moteur mort dès ses premières images : l\'erreur, pas un écran '
      'figé, et on peut réessayer', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      gamesApi.saves[gameStateKey('game1', 'snes')] = [9, 9, 9];
      player.diesOnStart = 'The emulator core stopped unexpectedly.';
      await openGame(tester, until: retry);
      await letDiskWork(tester);
      expect(find.text(gameStoppedMessage), findsOneWidget);
      // Cette phrase-là n'apprend rien à personne.
      expect(find.textContaining('unexpectedly'), findsNothing);
      expect(find.byType(Texture), findsNothing);
      expect(player.loadedStates, isEmpty);
      expect(player.calls.last, 'stop');
      expect(retryFocused(), isTrue);

      player.diesOnStart = null;
      await tester.tap(retry);
      await letDiskWork(
        tester,
        done: () => find.byType(Texture).evaluate().isNotEmpty,
      );
      expect(find.text(gameStoppedMessage), findsNothing);
      expect(player.loadedStates, [
        [9, 9, 9],
      ]);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('Retour pendant un nouvel essai : le jeu ne part pas derrière la '
      'fiche', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      player.loadError = PlatformException(code: 'load_failed');
      await openGame(tester, until: retry);
      player.loadError = null;
      final loading = player.pendingLoad = Completer<void>();
      await tester.tap(retry);
      await letDiskWork(tester, done: () => player.loadCount == 2);

      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pump();
      // L'écran est encore là le temps de l'animation.
      expect(find.byType(NativeGamePlayerScreen), findsOneWidget);
      loading.complete();
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);
      expect(player.calls, isNot(contains('start')));
      expect(player.calls.last, 'stop');
      expect(reports, hasLength(1));
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('moteur mort dans le menu : l\'erreur se lit, sans menu par-dessus '
      'ni « Réessayer » qui perdrait la partie', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      await openGame(tester);
      player.emitMenuPressed();
      await tester.pumpAndSettle();
      expect(find.text('Reprendre'), findsOneWidget);

      player.emitError('Missing file scph5501.bin');
      await tester.pumpAndSettle();
      expect(find.text('Reprendre'), findsNothing);
      expect(find.text(gameStoppedMessage), findsOneWidget);
      expect(find.text('Missing file scph5501.bin'), findsOneWidget);
      expect(retry, findsNothing);
      expect(reports.single.message, contains('Missing file'));
      expect(reports.single.message, isNot(contains('scph5501')));
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('invité : après un essai raté, il entre bien chez son ami et sa '
      'sauvegarde reste à l\'abri', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      gamesApi.saves[gameStateKey('game1', 'snes')] = [9, 9, 9];
      // Premier essai : l'ami est injoignable, puis le moteur lâche en
      // reprenant la partie de l'invité.
      var inside = false;
      mockNetplay(
        () => inside
            ? guestStatus(phase: 2, frame: 120, myPorts: 2)
            : guestStatus(phase: 3, end: 2),
      );
      player.loadStateError = PlatformException(code: 'casse');
      await openGame(
        tester,
        netplay: const NetplaySetup.join('100.64.0.2'),
        until: retry,
      );

      inside = true;
      player.loadStateError = null;
      await tester.tap(retry);
      await letDiskWork(
        tester,
        done: () => find.byType(Texture).evaluate().isNotEmpty,
      );
      expect(player.loadedStates, isEmpty);
      player.emitMenuPressed();
      await tester.pumpAndSettle();
      expect(find.text('Reprendre'), findsOneWidget);
      expect(find.text('Sauvegarder la partie'), findsNothing);
      expect(find.text('Charger la sauvegarde'), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('returning from an emulator option keeps and centers its cursor',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      player.options = [
        for (var i = 0; i < 8; i++)
          GameCoreOption(
            id: 'option-$i',
            label: 'Option $i',
            current: 'Default',
            choices: const ['Default', 'Alternate'],
          ),
      ];
      final router = GoRouter(
        initialLocation: '/game',
        routes: [
          GoRoute(
            path: '/game',
            builder: (context, state) => NativeGamePlayerScreen(
              libraryId: 'lib1',
              gameId: 'game1',
              core: 'snes',
              startFresh: true,
              player: player,
            ),
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      );
      for (var i = 0; i < 60 && find.byType(Texture).evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(find.byType(Texture), findsOneWidget);

      player.emitMenuPressed();
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Réglages de l\'émulateur'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Réglages de l\'émulateur'));
      await tester.pumpAndSettle();

      for (var i = 0; i < 6; i++) {
        player.emitButton(5, true);
        await tester.pump();
      }
      expect(_highlightedOverlayRowLabel(tester), startsWith('Option 6:'));

      player.emitButton(0, true);
      await tester.pumpAndSettle();
      expect(find.text('Alternate'), findsOneWidget);

      player.emitButton(8, true);
      await tester.pumpAndSettle();

      expect(_highlightedOverlayRowLabel(tester), startsWith('Option 6:'));
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable).last)
          .position;
      final expected = (6 * 58 - (position.viewportDimension - 58) / 2)
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble();
      expect(position.pixels, closeTo(expected, 1));
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets(
    'exiting one game keeps another game\'s options for the same core',
    (tester) async {
      // Reproduces a confirmed on-device report: BurgerTime's lives reverted
      // after merely loading and exiting Spy Hunter, having changed nothing
      // there. Settings used to live under one save id per core, so a write
      // built from the loaded game's options deleted every other game's.
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        final coreId = libretroCoreId('snes')!;
        final legacyId = 'moonfin-native-$coreId';
        final gameId = 'moonfin-native-$coreId-game1-device-1';
        gamesApi.saves[legacyId] = 'other-game-lives=5'.codeUnits;
        // This session's game knows nothing about the other game's option.
        player.currentOptions = const {'this-game-difficulty': 'Hard'};

        final router = GoRouter(
          initialLocation: '/home',
          routes: [
            GoRoute(
              path: '/home',
              builder: (context, state) => const Scaffold(body: Text('home')),
            ),
            GoRoute(
              path: '/game',
              builder: (context, state) => NativeGamePlayerScreen(
                libraryId: 'lib1',
                gameId: 'game1',
                core: 'snes',
                startFresh: true,
                player: player,
              ),
            ),
          ],
        );

        await tester.pumpWidget(
          MaterialApp.router(
            routerConfig: router,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
          ),
        );
        await tester.pumpAndSettle();

        router.push('/game');
        await tester.pump();
        for (
          var i = 0;
          i < 60 && find.byType(Texture).evaluate().isEmpty;
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(find.byType(Texture), findsOneWidget);

        player.emitMenuPressed();
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('Quitter'),
          200,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Quitter'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Quitter sans sauvegarder'));
        await tester.pumpAndSettle();

        expect(
          String.fromCharCodes(gamesApi.saves[legacyId]!),
          'other-game-lives=5',
          reason: 'exiting this game must not touch another game\'s options',
        );
        expect(
          String.fromCharCodes(gamesApi.saves[gameId]!),
          'this-game-difficulty=Hard',
          reason: 'this game\'s settings belong under its own id',
        );
        // A game with no document of its own still starts from what the
        // core-wide document held, so upgrading does not reset anyone.
        expect(player.loadOptions, {'other-game-lives': '5'});
        // The pre-per-device document must not be written to either.
        expect(
          gamesApi.saves.containsKey('moonfin-native-$coreId-game1'),
          isFalse,
          reason: 'writes belong under the per-device id only',
        );
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets('a game\'s own settings win over the core-wide ones', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final coreId = libretroCoreId('snes')!;
      gamesApi.saves['moonfin-native-$coreId'] = 'lives=3'.codeUnits;
      gamesApi.saves['moonfin-native-$coreId-game1-device-1'] =
          'lives=5'.codeUnits;

      final router = GoRouter(
        initialLocation: '/game',
        routes: [
          GoRoute(
            path: '/game',
            builder: (context, state) => NativeGamePlayerScreen(
              libraryId: 'lib1',
              gameId: 'game1',
              core: 'snes',
              startFresh: true,
              player: player,
            ),
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      );
      for (var i = 0; i < 60 && find.byType(Texture).evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }

      // The core-wide document is a fallback, not a merge: once this game has
      // its own settings, that is what it plays with.
      expect(player.loadOptions, {'lives': '5'});
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('backgrounding the app stops emulating, returning resumes it', (
    tester,
  ) async {
    // The system Home button used to leave the emulation thread running: the
    // native pause hook is wired to SurfaceProducer.Callback, whose
    // setCallback is a no-op for this producer type, so nothing fired.
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final router = GoRouter(
        initialLocation: '/game',
        routes: [
          GoRoute(
            path: '/game',
            builder: (context, state) => NativeGamePlayerScreen(
              libraryId: 'lib1',
              gameId: 'game1',
              core: 'snes',
              startFresh: true,
              player: player,
            ),
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      );
      for (var i = 0; i < 60 && find.byType(Texture).evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(find.byType(Texture), findsOneWidget);

      final pausesBefore = player.pauseCount;
      final resumesBefore = player.resumeCount;

      // Transient: a system dialog or the volume panel must not pause.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(player.pauseCount, pausesBefore, reason: 'inactive is transient');

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(player.pauseCount, pausesBefore + 1);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(player.resumeCount, resumesBefore + 1);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('télé en veille : une manette qui se déconnecte ne relance pas le '
      'jeu', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    PlatformDetection.setTvMode(true);
    try {
      final router = GoRouter(
        initialLocation: '/game',
        routes: [
          GoRoute(
            path: '/game',
            builder: (context, state) => NativeGamePlayerScreen(
              libraryId: 'lib1',
              gameId: 'game1',
              core: 'snes',
              startFresh: true,
              player: player,
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      );
      await tester.pump();

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      final resumes = player.resumeCount;
      // La manette s'éteint, la télécommande reste : une entrée utilisable.
      player.emitControllersChanged(1, navigationOnly: true);
      await tester.pump();
      expect(player.resumeCount, resumes);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      player.emitControllersChanged(1);
      await tester.pump();
      expect(player.resumeCount, greaterThan(resumes));
      // Laisse partir l'avis « tu joues avec la télécommande ».
      await tester.pump(const Duration(seconds: 4));
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('backgrounding never saves state', (tester) async {
    // A save is destructive, so it stays a deliberate choice; a Home button
    // press is not one.
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final router = GoRouter(
        initialLocation: '/game',
        routes: [
          GoRoute(
            path: '/game',
            builder: (context, state) => NativeGamePlayerScreen(
              libraryId: 'lib1',
              gameId: 'game1',
              core: 'snes',
              startFresh: true,
              player: player,
            ),
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      );
      for (var i = 0; i < 60 && find.byType(Texture).evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }

      final savesBefore = gamesApi.saves.length;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(gamesApi.saves.length, savesBefore);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets(
    'a navigationOnly controllersChanged event shows the remote notice once',
    (tester) async {
      // The notice is gated on !usesKeyboardInput && !usesOnScreenControls,
      // which only both read false on Android TV/tvOS. setTvMode(true) under
      // an Android platform override reaches that combination without a live
      // texture: the notice's render condition
      // (`_inputNotice != null && _error == null`) never consults
      // _textureId, and _prepare()'s real disk I/O never advances without
      // tester.runAsync(), so _error stays null for the whole test regardless
      // of platform.
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      PlatformDetection.setTvMode(true);
      expect(usesKeyboardInput, isFalse);
      expect(usesOnScreenControls, isFalse);
      try {
        final router = GoRouter(
          initialLocation: '/game',
          routes: [
            GoRoute(
              path: '/game',
              builder: (context, state) => NativeGamePlayerScreen(
                libraryId: 'lib1',
                gameId: 'game1',
                core: 'snes',
                startFresh: true,
                player: player,
              ),
            ),
          ],
        );

        await tester.pumpWidget(
          MaterialApp.router(
            routerConfig: router,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
          ),
        );
        await tester.pump();

        player.emitControllersChanged(0, navigationOnly: true);
        await tester.pump();

        expect(find.textContaining('tu joues avec la télécommande'), findsOneWidget);

        // Still up at two seconds, gone after its own three-second timer.
        await tester.pump(const Duration(seconds: 2));
        expect(find.textContaining('tu joues avec la télécommande'), findsOneWidget);
        await tester.pump(const Duration(seconds: 2));
        expect(find.textContaining('tu joues avec la télécommande'), findsNothing);

        // A second navigationOnly event (e.g. the remote's Bluetooth link
        // napping and waking) must not re-show the notice for this session.
        player.emitControllersChanged(1, navigationOnly: false);
        await tester.pump();
        player.emitControllersChanged(0, navigationOnly: true);
        await tester.pump();

        expect(find.textContaining('tu joues avec la télécommande'), findsNothing);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets(
    'the remote notice and a core message can be visible at the same time',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      PlatformDetection.setTvMode(true);
      try {
        final router = GoRouter(
          initialLocation: '/game',
          routes: [
            GoRoute(
              path: '/game',
              builder: (context, state) => NativeGamePlayerScreen(
                libraryId: 'lib1',
                gameId: 'game1',
                core: 'snes',
                startFresh: true,
                player: player,
              ),
            ),
          ],
        );

        await tester.pumpWidget(
          MaterialApp.router(
            routerConfig: router,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
          ),
        );
        await tester.pump();

        player.emitControllersChanged(0, navigationOnly: true);
        player.emitCoreMessage('SET_ROTATION rot=1');
        await tester.pump();

        expect(find.textContaining('tu joues avec la télécommande'), findsOneWidget);
        expect(find.text('SET_ROTATION rot=1'), findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets(
    'a navigationOnly event shows no remote notice on a platform with '
    'on-screen controls',
    (tester) async {
      // Regression guard: Android phones ship the same native code as
      // Android TV and can report navigationOnly too, but usesOnScreenControls
      // already explains how to play there, so the notice must stay gated
      // off. setTvMode(false) is the default, but set it explicitly since
      // this is the case the gate exists for.
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      PlatformDetection.setTvMode(false);
      expect(usesOnScreenControls, isTrue);
      try {
        final router = GoRouter(
          initialLocation: '/game',
          routes: [
            GoRoute(
              path: '/game',
              builder: (context, state) => NativeGamePlayerScreen(
                libraryId: 'lib1',
                gameId: 'game1',
                core: 'snes',
                startFresh: true,
                player: player,
              ),
            ),
          ],
        );

        await tester.pumpWidget(
          MaterialApp.router(
            routerConfig: router,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
          ),
        );
        await tester.pump();

        player.emitControllersChanged(0, navigationOnly: true);
        await tester.pump();

        expect(find.textContaining('tu joues avec la télécommande'), findsNothing);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets('réinitialiser les réglages : ceux que pose VJOD reviennent, '
      'l\'écran tactile de la DS répond encore', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      expect(libretroCoreId('nds'), 'melonds');
      player.options = const [
        GameCoreOption(
          id: 'melonds_touch_mode',
          label: 'Écran tactile',
          current: 'Joystick',
          choices: ['Mouse', 'Touch', 'Joystick'],
        ),
        GameCoreOption(
          id: 'autre',
          label: 'Autre',
          current: 'b',
          choices: ['a', 'b'],
        ),
      ];
      await openGame(tester, core: 'nds', startFresh: true);
      player.emitMenuPressed();
      await tester.pumpAndSettle();
      final reset = find.text('Réinitialiser les réglages de l\'émulateur');
      await tester.scrollUntilVisible(
        reset,
        100,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      await tester.tap(reset);
      await tester.pumpAndSettle();

      expect(player.restartCount, 1);
      expect(player.optionsSet, {'melonds_touch_mode': 'Touch', 'autre': 'a'});
      // Et c'est ce qui reviendra au prochain lancement.
      expect(
        String.fromCharCodes(
          gamesApi.saves['moonfin-native-melonds-game1-device-1']!,
        ),
        'melonds_touch_mode=Touch\nautre=a',
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  /// Menu › Touches de la manette, ouvert.
  Future<void> openMapping(WidgetTester tester, {double delta = 100}) async {
    final row = find.text('Touches de la manette');
    await tester.scrollUntilVisible(
      row,
      delta,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(row);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(NativeControllerMappingScreen), findsOneWidget);
  }

  testWidgets('écran des touches : un téléphone-manette le pilote, sans toucher '
      'au menu caché derrière', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    const gamepadChannel = MethodChannel('org.moonfin.androidtv/gamepad');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          gamepadChannel,
          (call) async => call.method == 'getNativeGamepadDevices'
              ? [
                  {'id': 'pad-1', 'name': 'Pad', 'port': 0},
                ]
              : null,
        );
    try {
      await installSnesCore(tester);
      late PhonePadServer pads;
      await openGame(
        tester,
        startFresh: true,
        onPhonePads: (server) => pads = server,
      );
      player.emitMenuPressed();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final phones = find.text('Manettes téléphones');
      await tester.scrollUntilVisible(
        phones,
        100,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(phones);
      await letDiskWork(tester);
      await openMapping(tester, delta: -100);

      Future<void> press(int index) async {
        pads.onState(0, PhonePadState(1 << index));
        pads.onState(0, const PhonePadState(0));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
      }

      // Haut, depuis la première ligne : la dernière. OK l'ouvre. Dans le menu
      // caché, c'était « Recommencer ».
      await press(4);
      await press(0);
      expect(player.restartCount, 0);
      expect(
        find.text('Reset buttons', skipOffstage: false),
        findsOneWidget,
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(gamepadChannel, null);
    }
  });

  testWidgets('écran des touches : le clavier de l\'ordinateur le pilote aussi', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    const gamepadsChannel = MethodChannel('xyz.luan/gamepads');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          gamepadsChannel,
          (call) async => call.method == 'listGamepads'
              ? [
                  {'id': 'pad-1', 'name': 'Pad'},
                ]
              : null,
        );
    try {
      await installSnesCore(tester);
      await openGame(tester, startFresh: true);
      player.emitMenuPressed();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await openMapping(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump(const Duration(milliseconds: 500));
      expect(player.restartCount, 0);
      expect(
        find.text('Reset buttons', skipOffstage: false),
        findsOneWidget,
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(gamepadsChannel, null);
    }
  });

  testWidgets('a press while confirming the controller-mapping exit drives the '
      'confirmation instead of vanishing into the unmounted mapping screen', (
    tester,
  ) async {
    // The Player 1-vacant confirmation only exists on Android:
    // _requestControllerMappingClose gates it behind PlatformDetection
    // .isAndroid and reads live device state through AndroidGamepadChannel.
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    const gamepadChannel = MethodChannel('org.moonfin.androidtv/gamepad');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(gamepadChannel, (call) async {
          if (call.method == 'getNativeGamepadDevices') {
            // One connected pad, but not on port 0: nothing satisfies
            // hasConnectedPlayerOneInput, so closing the mapping screen must
            // ask for confirmation instead of leaving silently.
            return [
              {'id': 'pad-1', 'name': 'Pad', 'supported': false},
            ];
          }
          return null;
        });
    try {
      final coreId = libretroCoreId('snes')!;
      final coresDir = await coresDirectory();
      final coreFile = File('${coresDir.path}/${coreFileName(coreId)}');
      // Real filesystem work has to leave the fake-async zone: its
      // completion is delivered by the real event loop, which the zone
      // never runs, so awaiting it here directly hangs for ever.
      await tester.runAsync(() async {
        await coreFile.parent.create(recursive: true);
        await coreFile.writeAsBytes([0]);
        // Un fichier sans cette marque est une installation coupée, que VJOD
        // retélécharge.
        SharedPreferences.setMockInitialValues({
          installedCoresPreferenceKey: [coreId],
        });
        final store = PreferenceStore();
        await store.init();
        GetIt.instance.registerSingleton<PreferenceStore>(store);
      });

      final router = GoRouter(
        initialLocation: '/game',
        routes: [
          GoRoute(
            path: '/game',
            builder: (context, state) => NativeGamePlayerScreen(
              libraryId: 'lib1',
              gameId: 'game1',
              core: 'snes',
              startFresh: true,
              player: player,
            ),
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      );
      for (var i = 0; i < 60 && find.byType(Texture).evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(find.byType(Texture), findsOneWidget);

      player.emitMenuPressed();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      for (var i = 0; i < 7; i++) {
        player.emitButton(5, true);
        await tester.pump();
      }
      player.emitButton(0, true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // RetroPad index 8 (B / cancel) at the mapping list's top level asks
      // to close, which kicks off the async Player 1 check.
      player.emitButton(8, true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('Continuer les réglages'), findsOneWidget);
      expect(find.text('Quitter sans joueur 1'), findsOneWidget);

      // The regression under test: the mapping screen is unmounted while
      // confirming (see _buildOverlayBody), so routing these presses to it
      // would reach a null currentState and do nothing. They must instead
      // fall through to _nav and drive the confirmation's own rows.
      player.emitButton(5, true); // down: Keep editing -> Leave with...
      await tester.pump();
      player.emitButton(0, true); // confirm the highlighted row
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();

      expect(
        find.text('Quitter sans joueur 1'),
        findsNothing,
        reason: 'confirming must resolve the dialog, not leave it stranded',
      );
      expect(
        tester.widget<Text>(find.text('Touches de la manette')).style?.color,
        Colors.black,
      );
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable).last)
          .position;
      final expected = (7 * 58 - (position.viewportDimension - 58) / 2)
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble();
      expect(position.pixels, closeTo(expected, 1));
      expect(
        find.byType(Texture),
        findsOneWidget,
        reason: 'leaving the mapping screen must not end the session',
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(gamepadChannel, null);
    }
  });
}
