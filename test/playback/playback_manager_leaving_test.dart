import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:playback_core/playback_core.dart';

class _TestBackend extends Fake implements PlayerBackend {
  /// Off, seeks go through the manager instead of the native start.
  bool startsNatively = true;
  Completer<void>? seekGate;
  int resumes = 0;
  final completed = StreamController<bool>.broadcast();
  final positions = StreamController<Duration>.broadcast();
  Completer<void>? stopGate;
  final autoPlays = <Object?>[];
  final List<String> playedUrls = <String>[];
  bool playing = false;
  Duration currentPosition = Duration.zero;

  @override
  Duration get position => currentPosition;

  @override
  Duration get duration =>
      playing ? const Duration(minutes: 30) : Duration.zero;

  @override
  Duration get buffer => Duration.zero;

  @override
  bool get isPlaying => playing;

  @override
  double get playbackSpeed => 1.0;

  @override
  bool get isBuffering => false;

  @override
  Stream<Duration> get positionStream => positions.stream;

  @override
  Stream<Duration> get durationStream => const Stream<Duration>.empty();

  @override
  Stream<Duration> get bufferStream => const Stream<Duration>.empty();

  @override
  Stream<bool> get playingStream => const Stream<bool>.empty();

  @override
  Stream<bool> get bufferingStream => const Stream<bool>.empty();

  @override
  Stream<bool> get completedStream => completed.stream;

  @override
  Stream<Map<String, dynamic>>? get errorStream => null;

  @override
  bool get supportsRuntimeTrackSelection => false;

  @override
  bool get canRenderBitmapSubtitles => false;

  @override
  bool get requiresStartupMediaReadyCheck => false;

  @override
  Map<String, dynamic> getDeviceProfile({
    bool useProgressiveTranscode = false,
  }) => <String, dynamic>{};

  @override
  Future<void> play(
    dynamic mediaItem, {
    Duration startPosition = Duration.zero,
  }) async {
    autoPlays.add(mediaItem['autoPlay']);
    playedUrls.add((mediaItem as Map<String, dynamic>)['url'] as String);
    currentPosition = startPosition;
    playing = true;
  }

  @override
  bool get nativelyHandlesStartPosition => startsNatively;

  @override
  Future<void> seekTo(Duration position) async {
    currentPosition = position;
    await seekGate?.future;
  }

  @override
  Future<void> resume() async => resumes++;

  @override
  Future<void> pause() async {}

  @override
  Future<void> stop() async {
    playing = false;
    if (stopGate != null) await stopGate!.future;
  }

  @override
  Future<void> setSubtitleRendererMode(SubtitleRendererMode mode) async {}

  Future<void> setRepeatMode(RepeatMode mode) async {}

  @override
  void dispose() => completed.close();
}

class _TestResolver extends MediaStreamResolver {
  int calls = 0;
  bool fail = false;
  StreamPlayMethod playMethod = StreamPlayMethod.directStream;
  Completer<void>? gate;

  @override
  Future<StreamResolutionResult> resolve(
    dynamic mediaItem, {
    Map<String, dynamic>? deviceProfile,
    int? maxStreamingBitrate,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
    int? startTimeTicks,
    String? mediaSourceId,
    bool enableDirectPlay = true,
    bool enableDirectStream = true,
    bool enableTranscoding = true,
  }) async {
    calls++;
    if (gate != null) await gate!.future;
    if (fail) throw StateError('réseau');
    return StreamResolutionResult(
      streamUrl: 'https://example.test/session-$calls',
      mediaSourceId: 'source-$calls',
      playSessionId: 'session-$calls',
      playMethod: playMethod,
    );
  }
}

class _TestService extends Fake implements PlayerService {
  final List<Duration> stopPositions = <Duration>[];

  @override
  Future<void> onPlaybackStart(
    dynamic mediaItem,
    StreamResolutionResult resolution, {
    int? positionTicks,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
  }) async {}

  @override
  Future<void> onPlaybackProgress(
    dynamic mediaItem,
    StreamResolutionResult resolution,
    Duration position, {
    bool isPaused = false,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
    int? volumeLevel,
    bool? isMuted,
  }) async {}

  @override
  Future<void> onPlaybackStop(
    dynamic mediaItem,
    StreamResolutionResult resolution,
    Duration position, {
    bool releaseLiveStream = true,
  }) async => stopPositions.add(position);

  @override
  Future<void> closeLiveStream(String liveStreamId) async {}

  @override
  Future<void> stopTranscoding(StreamResolutionResult resolution) async {}

  @override
  void dispose() {}
}

class _Item {
  _Item(this.id, {this.runtime, this.resumeAt = Duration.zero});

  final String id;
  final Duration? runtime;
  final Duration resumeAt;
  String get type => 'Movie';
  Map<String, dynamic> get rawData => {
    'Id': id,
    'Type': 'Movie',
    'UserData': {'PlaybackPositionTicks': resumeAt.inMicroseconds * 10},
  };
}

/// Lets what is already queued run, without waiting for anything held open.
Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 30));

/// What happens when the viewer leaves, or the network drops, while the manager
/// is between two things: opening a title, or going from one to the next.
void main() {
  late _TestBackend backend;
  late _TestResolver resolver;
  late _TestService service;
  late PlaybackManager manager;
  late DateTime now;

  setUp(() {
    backend = _TestBackend();
    resolver = _TestResolver();
    service = _TestService();
    now = DateTime(2026, 12, 23, 20);
    manager = PlaybackManager()
      ..setBackend(backend)
      ..setResolver(resolver)
      ..setPlayerService(service)
      ..clock = () => now;
  });

  void reachEnd(Duration at) {
    now = now.add(at);
    manager.state.setPosition(at);
    backend.completed.add(true);
  }

  group('leaving', () {
    test('while a title loads keeps the resume point', () async {
      resolver.gate = Completer<void>();
      final started = manager.playItems([
        _Item('film'),
      ], startPosition: const Duration(minutes: 50));
      await _settle();

      await manager.stop(userInitiated: false);
      resolver.gate!.complete();
      await started;
      await _settle();

      expect(service.stopPositions, [const Duration(minutes: 50)]);
      expect(backend.playedUrls, isEmpty);
    });

    test('while the next, half watched one loads keeps its point', () async {
      const half = Duration(minutes: 20);
      await manager.playItems([_Item('e1'), _Item('e2', resumeAt: half)]);
      resolver.gate = Completer<void>();
      final next = manager.nextInQueue();
      await _settle();
      service.stopPositions.clear();

      await manager.stop(userInitiated: false);
      resolver.gate!.complete();
      await next;
      await _settle();

      expect(service.stopPositions, [half]);
    });

    test('before the first picture of a half watched one keeps its point', () async {
      const half = Duration(minutes: 20);
      await manager.playItems([_Item('e1', resumeAt: half)]);

      await manager.stop(userInitiated: false);
      await _settle();

      expect(service.stopPositions, [half]);
    });

    test('a half watched one left before its picture keeps its point, even '
        'after another played', () async {
      const half = Duration(minutes: 20);
      await manager.playItems([_Item('e1'), _Item('e2', resumeAt: half)]);
      backend.positions.add(const Duration(minutes: 5));
      await _settle();
      await manager.nextInQueue();
      service.stopPositions.clear();

      await manager.stop(userInitiated: false);
      await _settle();

      expect(service.stopPositions, [half]);
    });

    test('a half watched one asked for while another reopens keeps its point', () async {
      const half = Duration(minutes: 20);
      await manager.playItems([_Item('e1')]);
      backend.positions.add(const Duration(minutes: 5));
      await _settle();
      resolver.gate = Completer<void>();
      final reopened = manager.changeBitrate(4);
      await _settle();
      final other = manager.playItems([_Item('film', resumeAt: half)]);
      await _settle();
      resolver.gate!.complete();
      await Future.wait([reopened, other]);
      service.stopPositions.clear();

      await manager.stop(userInitiated: false);
      await _settle();

      expect(service.stopPositions, [half]);
    });

    test('back at the very start on purpose does not bring it back', () async {
      const half = Duration(minutes: 20);
      await manager.playItems([
        _Item('e1', resumeAt: half),
      ], startPosition: half);

      await manager.seekTo(Duration.zero);
      manager.state.setPosition(Duration.zero);
      await manager.stop(userInitiated: false);
      await _settle();

      expect(service.stopPositions, [Duration.zero]);
    });

    test('while the parental check is out starts nothing', () async {
      final answer = Completer<bool>();
      manager.setContentRefusal(playRefusal: (_) => answer.future);
      final started = manager.playItems([_Item('film')]);
      await _settle();

      await manager.stop(userInitiated: false);
      answer.complete(false);
      await started;

      expect(backend.playedUrls, isEmpty);
    });

    test('between two episodes starts nothing', () async {
      await manager.playItems([_Item('e1'), _Item('e2')]);
      backend.stopGate = Completer<void>();
      final next = manager.nextInQueue();
      await _settle();
      final stopped = manager.stop(userInitiated: false);
      await _settle();
      backend.stopGate!.complete();
      await next;
      await stopped;

      expect(backend.playedUrls, hasLength(1));
    });

    test('while the next season is looked up starts nothing', () async {
      var lookups = 0;
      final season = Completer<List<dynamic>>();
      manager.setNextSeasonItemsProvider((_, _, _) {
        lookups++;
        return lookups == 1 ? Future.value(<dynamic>[]) : season.future;
      });
      const runtime = Duration(minutes: 30);
      await manager.playItems([_Item('s1e9', runtime: runtime)]);
      reachEnd(runtime);
      await _settle();

      await manager.stop(userInitiated: false);
      season.complete([_Item('s2e1')]);
      await _settle();

      expect(lookups, 2, reason: 'the second lookup is the one held open');
      expect(backend.playedUrls, hasLength(1));
    });

    test('while the player is still seeking to the resume point does not '
        'start it again', () async {
      backend
        ..startsNatively = false
        ..seekGate = Completer<void>();
      final started = manager.playItems([
        _Item('film'),
      ], startPosition: const Duration(minutes: 50));
      await _settle();

      await manager.stop(userInitiated: false);
      final resumesOnceStopped = backend.resumes;
      backend.seekGate!.complete();
      await started;

      expect(backend.resumes, resumesOnceStopped);
    });
  });

  group('stopped from a phone', () {
    late int ended;
    setUp(() {
      ended = 0;
      manager.sessionEndedStream.listen((_) => ended++);
    });

    test('tells the player to leave', () async {
      await manager.playItems([_Item('film')]);
      await manager.stopFromAfar();
      await _settle();

      expect(ended, 1);
    });

    test('leaves alone a title sent right after', () async {
      await manager.playItems([_Item('film')]);
      backend.stopGate = Completer<void>();
      final stopped = manager.stopFromAfar();
      final sent = manager.playItems([_Item('other')]);
      await _settle();
      backend.stopGate!.complete();
      await Future.wait([stopped, sent]);
      await _settle();

      expect(ended, 0);
      expect(manager.queueService.currentItem, isNotNull);
    });
  });

  group('a title that cannot be opened', () {
    test('is reported when the next episode was asked for', () async {
      await manager.playItems([_Item('e1'), _Item('e2')]);
      resolver.fail = true;

      await expectLater(manager.nextInQueue(), throwsStateError);

      expect(manager.bringupState.phase, PlaybackBringupPhase.failed);
    });

    test('is reported when the next episode came on its own', () async {
      const runtime = Duration(minutes: 30);
      await manager.playItems([_Item('e1', runtime: runtime), _Item('e2')]);
      resolver.fail = true;
      reachEnd(runtime);
      await _settle();

      expect(manager.bringupState.phase, PlaybackBringupPhase.failed);
    });

    test('is reported when closing the last one fails', () async {
      const runtime = Duration(minutes: 30);
      await manager.playItems([_Item('e1', runtime: runtime), _Item('e2')]);
      backend.stopGate = Completer<void>()..future.ignore();
      backend.stopGate!.completeError(StateError('moteur'));
      reachEnd(runtime);
      await _settle();

      expect(manager.bringupState.phase, PlaybackBringupPhase.failed);
    });

    test('says nothing once the viewer has left', () async {
      resolver
        ..gate = Completer<void>()
        ..fail = true;
      final started = manager.playItems([_Item('film')]);
      await _settle();
      await manager.stop(userInitiated: false);
      resolver.gate!.complete();
      await started;

      expect(manager.bringupState.phase, isNot(PlaybackBringupPhase.failed));
    });
  });

  test('a stream that runs dry is recovered even when nothing follows', () async {
    resolver.playMethod = StreamPlayMethod.transcode;
    manager.autoAdvanceEnabled = false;
    var ended = 0;
    final sub = manager.sessionEndedStream.listen((_) => ended++);
    await manager.playItems([_Item('film', runtime: const Duration(minutes: 30))]);
    reachEnd(const Duration(minutes: 12));
    await _settle();

    expect(ended, 0);
    reachEnd(const Duration(minutes: 30));
    await _settle();
    expect(ended, 1, reason: 'the real end still closes the player');
    await sub.cancel();
  });

  test('a library that announces too little still stops at its end', () async {
    manager.autoAdvanceEnabled = false;
    await manager.playItems([
      _Item('e1', runtime: const Duration(minutes: 25)),
      _Item('e2'),
    ]);
    reachEnd(const Duration(minutes: 25));
    await _settle();

    expect(backend.playedUrls, hasLength(1));
    expect(service.stopPositions, hasLength(1));
  });

  group('a file shorter than the library says', () {
    test('goes on to the next item at its own end', () async {
      await manager.playItems([
        _Item('e1', runtime: const Duration(minutes: 31)),
        _Item('e2'),
      ]);
      reachEnd(const Duration(minutes: 30));
      await _settle();

      expect(backend.playedUrls, hasLength(2));
    });

    test('a conversion that stops short is not taken for the end', () async {
      resolver.playMethod = StreamPlayMethod.transcode;
      await manager.playItems([
        _Item('film', runtime: const Duration(minutes: 31)),
        _Item('e2'),
      ]);
      reachEnd(const Duration(minutes: 30));
      await _settle();

      expect(backend.playedUrls, hasLength(1));
    });

    test('does not skip half a film', () async {
      await manager.playItems([
        _Item('film', runtime: const Duration(minutes: 60)),
        _Item('e2'),
      ]);
      reachEnd(const Duration(minutes: 30));
      await _settle();

      expect(backend.playedUrls, hasLength(1));
    });
  });

  test(
    'a title loaded paused stays paused when it has to be converted',
    () async {
      manager.setTranscodeSelector((_) => 'forced');
      await manager.playItems([_Item('film')], autoPlay: false);

      expect(backend.autoPlays, isNotEmpty);
      expect(backend.autoPlays, everyElement(isFalse));
    },
  );
}
