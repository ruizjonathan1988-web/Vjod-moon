import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:playback_core/playback_core.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:moonfin/auth/models/user.dart';
import 'package:moonfin/auth/repositories/user_repository.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/services/cast/cast_service.dart';
import 'package:moonfin/data/services/cast/cast_target.dart';
import 'package:moonfin/data/services/cast/native_airplay_channel.dart';
import 'package:moonfin/data/services/cast/native_cast_channel.dart';
import 'package:moonfin/data/services/cast/native_dlna_channel.dart';
import 'package:moonfin/data/services/media_server_client_factory.dart';
import 'package:moonfin/data/services/theme_music_service.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/platform/pip_service.dart';
import 'package:moonfin/data/services/vjod/background_playback.dart';
import 'package:moonfin/playback/playback_lifecycle_handler.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/screens/playback/video_player_screen.dart';
import 'package:moonfin/ui/widgets/playback/next_up_overlay.dart';
import 'package:moonfin/ui/screensaver/screensaver_controller.dart';

import '../util/media_segment_fakes.dart';

class _Client extends Fake implements MediaServerClient {
  final items = FakeItemsApi();

  @override
  ServerType get serverType => ServerType.jellyfin;

  @override
  ItemsApi get itemsApi => items;

  @override
  TrickplayApi? get trickplayApi => null;
}

class _Factory extends Fake implements MediaServerClientFactory {
  @override
  MediaServerClient? getClientIfExists(String id) => null;
}

class _Cast extends Fake implements CastService {
  @override
  final activeKindNotifier = ValueNotifier<CastTargetKind?>(null);
  @override
  CastTargetKind? get activeKind => null;
}

class _ThemeMusic extends Fake implements ThemeMusicService {
  @override
  void setExternalAudioActive(bool active) {}
}

class _Screensaver extends Fake implements ScreensaverController {
  @override
  void setPlaybackActive(bool active) {}
}

class _Lifecycle extends Fake implements PlaybackLifecycleHandler {
  @override
  void setScreenLocked(bool locked) {}
}

class _Users extends Fake implements UserRepository {
  @override
  User? get currentUser => null;
}

class _Manager extends PlaybackManager {
  final transport = <String>[];
  final seeks = <Duration>[];
  PlaybackBringupState bringup = const PlaybackBringupState.idle();

  @override
  PlaybackBringupState get bringupState => bringup;

  bool ended = false;

  @override
  bool get endedWhileSuppressed => ended;

  @override
  Future<void> pause() async => transport.add('pause');

  @override
  Future<void> resume() async => transport.add('resume');

  @override
  Future<void> stop({bool userInitiated = true}) async => transport.add('stop');

  @override
  Future<void> seekTo(Duration position) async => seeks.add(position);
}

AggregatedItem _episode(String id, String name) => AggregatedItem(
  id: id,
  serverId: 'server',
  rawData: {
    'Id': id,
    'Type': 'Episode',
    'Name': name,
    'SeriesName': 'La série',
  },
);

/// VJOD : les défauts du lecteur des films du serveur corrigés le 23/12/2026.
void main() {
  late _Manager manager;
  late _Client client;
  late PipService pip;
  late List<MethodCall> notification;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    manager = _Manager();
    GetIt.instance.registerSingleton<PlaybackManager>(manager);
    GetIt.instance.registerSingleton<UserPreferences>(UserPreferences(store));
    client = _Client();
    notification = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('vjod/background'), (
          call,
        ) async {
          notification.add(call);
          return call.method == 'headphones' ? false : true;
        });
    GetIt.instance.registerSingleton<MediaServerClient>(client);
    GetIt.instance.registerSingleton<MediaServerClientFactory>(_Factory());
    GetIt.instance.registerSingleton<CastService>(_Cast());
    GetIt.instance.registerSingleton<NativeCastChannel>(NativeCastChannel());
    GetIt.instance.registerSingleton<NativeDlnaChannel>(NativeDlnaChannel());
    GetIt.instance.registerSingleton<NativeAirPlayChannel>(
      NativeAirPlayChannel(),
    );
    pip = PipService();
    GetIt.instance.registerSingleton<PipService>(pip);
    GetIt.instance.registerSingleton<PlaybackLifecycleHandler>(_Lifecycle());
    GetIt.instance.registerSingleton<ThemeMusicService>(_ThemeMusic());
    GetIt.instance.registerSingleton<ScreensaverController>(_Screensaver());
    GetIt.instance.registerSingleton<UserRepository>(_Users());
  });

  tearDown(() async {
    manager.dispose();
    pip.dispose();
    await GetIt.instance.reset();
  });

  /// Android tells the player something over the picture-in-picture channel.
  Future<void> fromAndroid(WidgetTester tester, String method, Object arg) {
    return tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'org.moonfin.androidtv/pip',
      const StandardMethodCodec().encodeMethodCall(MethodCall(method, arg)),
      (_) {},
    );
  }

  /// The player over the page it was opened from, as in the app.
  Future<void> pumpPlayer(WidgetTester tester) async {
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const SizedBox()),
        GoRoute(path: '/player', builder: (_, _) => const VideoPlayerScreen()),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: const [Locale('fr')],
        routerConfig: router,
      ),
    );
    unawaited(router.push('/player'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  group('écran éteint', () {
    testWidgets(
      'le film continue quand la lecture en arrière-plan est permise',
      (tester) async {
        await VjodBackgroundPlayback.setMode(VjodBackgroundMode.always);
        manager.queueService.setQueue([_episode('e1', 'Un')]);
        await pumpPlayer(tester);
        manager.state.setPlaying(true);
        await tester.pump();

        await fromAndroid(tester, 'onScreenLock', true);
        await tester.pump();

        expect(manager.transport, isEmpty);
        await close(tester);
      },
    );

    testWidgets('le film se met en pause avec le réglage « Jamais »', (
      tester,
    ) async {
      GetIt.instance.registerSingleton<PreferenceStore>(PreferenceStore());
      await GetIt.instance<PreferenceStore>().init();
      await VjodBackgroundPlayback.setMode(VjodBackgroundMode.off);
      manager.queueService.setQueue([_episode('e1', 'Un')]);
      await pumpPlayer(tester);
      manager.state.setPlaying(true);
      await tester.pump();

      await fromAndroid(tester, 'onScreenLock', true);
      await tester.pump();

      expect(manager.transport, ['pause']);
      await close(tester);
    });
  });

  testWidgets('la notification suit l’épisode en cours', (tester) async {
    manager.queueService.setQueue([
      _episode('e1', 'Un'),
      _episode('e2', 'Deux'),
    ]);
    await pumpPlayer(tester);
    manager.queueService.next();
    await tester.pump();

    final texts = [
      for (final c in notification)
        if (c.method == 'start') (c.arguments as Map)['text'],
    ];
    expect(texts, ['Un', 'Deux']);
    await close(tester);
  });

  testWidgets('petite fenêtre : reculer suit le réglage de recul', (
    tester,
  ) async {
    final prefs = GetIt.instance<UserPreferences>();
    await prefs.set(UserPreferences.skipBackLength, 10000);
    await prefs.set(UserPreferences.skipForwardLength, 30000);
    await pumpPlayer(tester);
    manager.state
      ..setDuration(const Duration(minutes: 90))
      ..setPosition(const Duration(minutes: 5));
    await tester.pump();

    await fromAndroid(tester, 'onPiPAction', 'skipBackward');
    await tester.pump();

    expect(manager.seeks, [const Duration(minutes: 4, seconds: 50)]);
    await close(tester);
  });

  testWidgets('avancer sans connaître la durée ne ramène pas au début', (
    tester,
  ) async {
    await GetIt.instance<UserPreferences>().set(
      UserPreferences.skipForwardLength,
      30000,
    );
    await pumpPlayer(tester);
    manager.state.setPosition(const Duration(minutes: 5));
    await tester.pump();

    await fromAndroid(tester, 'onPiPAction', 'skipForward');
    await tester.pump();

    expect(manager.seeks, [const Duration(minutes: 5, seconds: 30)]);
    await close(tester);
  });

  testWidgets('un échec se dit en français, sans mot technique', (
    tester,
  ) async {
    manager.bringup = const PlaybackBringupState(
      phase: PlaybackBringupPhase.failed,
      error: 'mediaNotReady',
    );
    await pumpPlayer(tester);
    await tester.pump();

    expect(find.textContaining('mediaNotReady'), findsNothing);
    expect(find.textContaining('jamais arrivée'), findsOneWidget);
    await close(tester);
  });

  group('carte « Épisode suivant » fermée', () {
    Future<void> showCard(WidgetTester tester, Duration position) async {
      await GetIt.instance<UserPreferences>().set(
        UserPreferences.nextUpTimeout,
        0,
      );
      // Closing waits for the system bars and the window to be put back.
      for (final name in ['window_manager', 'flutter/platform']) {
        final channel = name == 'window_manager'
            ? const MethodChannel('window_manager')
            : SystemChannels.platform;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          (call) async => call.method.startsWith('is') ? false : null,
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            null,
          ),
        );
      }
      manager.queueService.setQueue([
        _episode('e1', 'Un'),
        _episode('e2', 'Deux'),
      ]);
      await pumpPlayer(tester);
      manager.state
        ..setPlaying(true)
        ..setDuration(const Duration(minutes: 40));
      await tester.pump();
      manager.state.setPosition(position);
      await tester.pump();
      await tester.pump();
      expect(find.byType(NextUpOverlay), findsOneWidget);
    }

    testWidgets('épisode fini derrière elle : le lecteur se ferme', (
      tester,
    ) async {
      await showCard(tester, const Duration(minutes: 40));
      manager.ended = true;

      tester.widget<NextUpOverlay>(find.byType(NextUpOverlay)).onDismiss();
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }

      expect(manager.transport, contains('stop'));
      expect(find.byType(VideoPlayerScreen), findsNothing);
      await close(tester);
    });
  });
}
