import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/syncplay/syncplay_manager.dart';
import 'package:moonfin/ui/navigation/app_router.dart';
import 'package:playback_core/playback_core.dart';
import 'package:server_core/server_core.dart';

class _Preferences extends Fake implements UserPreferences {
  @override
  T get<T>(Preference<T> preference) => preference.defaultValue;
}

class _Api extends Fake implements SyncPlayApi {
  /// What the server answers a transport press with.
  Future<void> Function() answer = () async {};
  final sent = <String>[];

  Future<void> _send(String name) {
    sent.add(name);
    return answer();
  }

  @override
  Future<void> sendPause() => _send('pause');

  @override
  Future<void> sendUnpause() => _send('unpause');

  @override
  Future<void> sendStop() => _send('stop');

  @override
  Future<void> setIgnoreWait(bool ignoreWait) => _send('ignoreWait');
}

class _Client extends Fake implements MediaServerClient {
  _Client(this.api);

  final _Api api;

  @override
  String get baseUrl => 'https://example.test';

  @override
  SyncPlayApi? get syncPlayApi => api;
}

class _Manager extends SyncPlayManager {
  _Manager(PlaybackManager player) : super(player, _Preferences());

  @override
  bool get syncPlayEnabled => true;

  @override
  bool get advancedCorrectionEnabled => false;
}

class _Player extends Fake implements PlayerBackend {
  final done = <String>[];

  @override
  Stream<Duration> get positionStream => const Stream.empty();
  @override
  Stream<Duration> get durationStream => const Stream.empty();
  @override
  Stream<Duration> get bufferStream => const Stream.empty();
  @override
  Stream<bool> get playingStream => const Stream.empty();
  @override
  Stream<bool> get bufferingStream => const Stream.empty();
  @override
  Stream<bool> get completedStream => const Stream.empty();
  @override
  Stream<Map<String, dynamic>>? get errorStream => null;
  @override
  Duration get maxSeekLatency => const Duration(seconds: 8);
  @override
  Duration get typicalSeekLatency => const Duration(milliseconds: 500);
  @override
  bool? get playWhenReady => null;
  @override
  bool get supportsSmoothRateChange => true;

  @override
  Future<void> resume() async => done.add('resume');
  @override
  Future<void> pause() async => done.add('pause');
  @override
  Future<void> seekTo(Duration position) async => done.add('seek');
  @override
  Future<void> stop() async => done.add('stop');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Api api;
  late _Player player;
  late PlaybackManager playback;
  late _Manager party;

  void update(
    SyncPlayGroupUpdateType type,
    SyncPlayGroupUpdatePayload payload,
  ) => party.handleGroupUpdate(
    SyncPlayGroupUpdate(groupId: 'g', type: type, payload: payload),
  );

  void join() {
    update(
      SyncPlayGroupUpdateType.groupJoined,
      const SyncPlayGroupJoinedPayload(
        SyncPlayGroupInfo(groupId: 'g', state: SyncPlayGroupState.playing),
      ),
    );
    update(
      SyncPlayGroupUpdateType.stateUpdate,
      const SyncPlayStateUpdatePayload(
        SyncPlayStateUpdate(state: SyncPlayGroupState.playing, reason: null),
      ),
    );
  }

  setUp(() {
    api = _Api();
    player = _Player();
    playback = PlaybackManager()..setBackend(player);
    party = _Manager(playback)..setActiveClient(_Client(api));
    join();
  });

  tearDown(() => party.dispose());

  SyncPlayCommand command(SyncPlayCommandType type, int inMs) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return SyncPlayCommand(
      groupId: 'g',
      command: type,
      positionTicks: 0,
      whenUtcMs: now + inMs,
      emittedAtUtcMs: now,
    );
  }

  for (final type in [SyncPlayCommandType.pause, SyncPlayCommandType.seek]) {
    test('un départ programmé ne passe pas après ${type.name}', () async {
      party
        ..handlePlaybackCommand(command(SyncPlayCommandType.unpause, 200))
        ..handlePlaybackCommand(command(type, 0));
      await Future<void>.delayed(const Duration(milliseconds: 400));

      expect(player.done, isNot(contains('resume')));
    });
  }

  final broken = <String, Future<void> Function()>{
    'injoignable': () async => throw StateError('réseau'),
    'muet': () => Completer<void>().future,
  };
  for (final MapEntry(key: name, value: failing) in broken.entries) {
    group('serveur $name', () {
      setUp(() => api.answer = failing);

      test('la pause agit ici, et c’est dit', () async {
        await playback.pause();

        expect(player.done, contains('pause'));
        expect(party.errorMessage, contains('pause sur cet appareil'));
      });

      test('la lecture agit ici, et c’est dit', () async {
        await playback.resume();

        expect(player.done, contains('resume'));
        expect(party.errorMessage, contains('lecture sur cet appareil'));
      });

      test('passer au suivant est dit, sans quitter le groupe', () async {
        await playback.nextInQueue();

        expect(party.errorMessage, contains('titre suivant'));
        expect(party.state.enabled, isTrue);
      });
    });
  }

  test('le serveur répond : c’est le groupe qui met en pause', () async {
    await playback.pause();

    expect(api.sent, ['pause']);
    expect(player.done, isEmpty);
    expect(party.errorMessage, isNull);
  });

  test('un appui plus récent l’emporte sur le repli d’un ancien', () async {
    final slow = Completer<void>();
    api.answer = () => slow.future;
    final paused = playback.pause();
    api.answer = () async {};
    await playback.resume();
    slow.completeError(StateError('réseau'));
    await paused;

    expect(player.done, isNot(contains('pause')));
  });

  test('un saut ne fait pas oublier une pause restée sans réponse', () async {
    final slow = Completer<void>();
    api.answer = () => slow.future;
    final paused = playback.pause();
    api.answer = () async {};
    await playback.seekTo(const Duration(minutes: 5));
    slow.completeError(StateError('réseau'));
    await paused;

    expect(player.done, contains('pause'));
  });

  testWidgets('l’échec se voit où qu’on soit dans l’appli', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: appRouter.routerDelegate.navigatorKey,
        // The app wraps its navigator in an overlay the same way.
        builder: (_, child) =>
            Overlay(initialEntries: [OverlayEntry(builder: (_) => child!)]),
        home: const Text('accueil'),
      ),
    );
    api.answer = broken['injoignable']!;
    await playback.pause();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.textContaining('pause sur cet appareil'), findsOneWidget);
    party.dispose();
    party = _Manager(playback);
    await tester.pumpAndSettle(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 10));
  });

  test('« Ignorer l’attente » ne passe pas au groupe suivant', () async {
    await party.requestSetIgnoreWait(true);
    expect(party.ignoreWaitEnabled, isTrue);

    update(
      SyncPlayGroupUpdateType.groupLeft,
      const SyncPlayGroupLeftPayload(null),
    );
    join();

    expect(party.ignoreWaitEnabled, isFalse);
  });
}
