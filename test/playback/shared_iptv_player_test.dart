import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:playback_core/playback_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:moonfin/playback/media3_player_backend.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/screens/vjod/vod_engine.dart';
import 'package:moonfin/ui/screens/vjod_tv/tv_engine.dart';
import 'package:moonfin/ui/screensaver/screensaver_controller.dart';

const _control = MethodChannel('moonfin/media3_video_control');
const _events = MethodChannel('moonfin/media3_video_events');

/// ExoPlayer est le même pour tous les écrans de VJOD : l'ancien écran, fermé
/// après l'ouverture du nouveau, ne doit ni l'arrêter ni l'écouter.
void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  final calls = <String>[];
  late UserPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    prefs = UserPreferences(store);
    calls.clear();
    messenger.setMockMethodCallHandler(_control, (call) async {
      calls.add(call.method);
      return null;
    });
    messenger.setMockMethodCallHandler(_events, (_) async => null);
    await GetIt.instance.reset();
    GetIt.instance.registerSingleton<Media3PlayerBackend>(Media3PlayerBackend(prefs));
  });

  tearDown(() async {
    GetIt.instance<Media3PlayerBackend>().dispose();
    await GetIt.instance.reset();
    messenger.setMockMethodCallHandler(_control, null);
    messenger.setMockMethodCallHandler(_events, null);
  });

  Future<void> tick(int ms) async {
    await messenger.handlePlatformMessage(
      _events.name,
      const StandardMethodCodec().encodeSuccessEnvelope({
        'event': 'state', 'positionMs': ms, 'durationMs': 60000, 'isPlaying': true,
      }),
      (_) {},
    );
    await pumpEventQueue();
  }

  test('fermer l\'ancien épisode n\'arrête pas le nouveau', () async {
    final first = ExoVodEngine();
    unawaited(first.open('https://exemple.test/1.mkv', const {}));
    final heard = <Duration>[];
    final sub = first.position.listen(heard.add);
    await tick(1000);
    expect(heard, isNotEmpty);

    final second = ExoVodEngine();
    unawaited(second.open('https://exemple.test/2.mkv', const {}));
    heard.clear();
    await tick(2000);
    expect(heard, isEmpty);

    await first.dispose();
    expect(calls, isNot(contains('stop')));
    await second.dispose();
    expect(calls, contains('stop'));
    await sub.cancel();
  });

  test('une chaîne fermée derrière un film ne l\'arrête pas', () async {
    final channel = ExoTvEngine();
    unawaited(channel.open('https://exemple.test/1.ts'));
    final film = ExoVodEngine();
    unawaited(film.open('https://exemple.test/2.mkv', const {}));
    await channel.dispose();
    expect(calls, isNot(contains('stop')));
    await film.dispose();
    expect(calls, contains('stop'));
  });

  test('la vitesse d\'un rattrapage ne suit pas la chaîne d\'après', () async {
    final backend = GetIt.instance<Media3PlayerBackend>();
    final channel = ExoTvEngine();
    await channel.open('https://exemple.test/match.ts', live: false);
    await channel.setSpeed(1.5);
    expect(backend.playbackSpeed, 1.5);
    await channel.open('https://exemple.test/chaine.ts');
    expect(backend.playbackSpeed, 1);
    await channel.dispose();
  });

  test('une chaîne arrêtée pendant son ouverture ne démarre pas', () async {
    final channel = ExoTvEngine();
    final opening = channel.open('https://exemple.test/chaine.ts');
    await channel.stop();
    calls.clear();
    await opening;
    expect(calls, isNot(contains('setSource')));
    expect(calls, isNot(contains('play')));
    await channel.dispose();
  });

  test('une chaîne derrière un film n\'entend pas ses coupures', () async {
    final channel = ExoTvEngine();
    unawaited(channel.open('https://exemple.test/chaine.ts'));
    final heard = <Object>[];
    final subs = [channel.errors.listen(heard.add), channel.buffering.listen(heard.add)];
    final film = ExoVodEngine();
    unawaited(film.open('https://exemple.test/film.mkv', const {}));
    await pumpEventQueue();
    heard.clear();
    await messenger.handlePlatformMessage(
      _events.name,
      const StandardMethodCodec().encodeSuccessEnvelope({'event': 'error', 'message': 'coupé'}),
      (_) {},
    );
    await tick(1000);
    expect(heard, isEmpty);
    for (final s in subs) {
      await s.cancel();
    }
    await film.dispose();
    await channel.dispose();
  });

  test('l\'écran de veille attend le dernier lecteur ouvert', () {
    final saver = ScreensaverController(prefs, PlaybackManager());
    final first = Object(), second = Object();
    saver.holdPlayback(first);
    saver.holdPlayback(second);
    saver.releasePlayback(first);
    expect(saver.playbackActive, isTrue);
    saver.releasePlayback(second);
    expect(saver.playbackActive, isFalse);
    // Le lecteur du serveur garde son propre signal.
    saver.setPlaybackActive(true);
    saver.holdPlayback(first);
    saver.releasePlayback(first);
    expect(saver.playbackActive, isTrue);
    saver.setPlaybackActive(false);
    expect(saver.playbackActive, isFalse);
  });
}
