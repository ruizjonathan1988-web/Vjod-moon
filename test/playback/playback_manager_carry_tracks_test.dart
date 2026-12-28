import 'package:flutter_test/flutter_test.dart';
import 'package:playback_core/playback_core.dart';

const _streams = <Map<String, dynamic>>[
  <String, dynamic>{'Type': 'Video', 'Index': 0},
  <String, dynamic>{'Type': 'Audio', 'Index': 1, 'Language': 'eng'},
  <String, dynamic>{
    'Type': 'Subtitle',
    'Index': 2,
    'Codec': 'subrip',
    'Language': 'eng',
  },
];

class _TestBackend extends Fake implements PlayerBackend {
  @override
  Duration get position => Duration.zero;
  @override
  Duration get duration => const Duration(minutes: 45);
  @override
  Duration get buffer => Duration.zero;
  @override
  bool get isPlaying => true;
  @override
  bool get isBuffering => false;
  final speeds = <double>[];
  @override
  double get playbackSpeed => speeds.lastOrNull ?? 1.0;
  @override
  Future<void> setPlaybackSpeed(double speed) async => speeds.add(speed);
  @override
  Stream<Duration> get positionStream => const Stream<Duration>.empty();
  @override
  Stream<Duration> get durationStream => const Stream<Duration>.empty();
  @override
  Stream<Duration> get bufferStream => const Stream<Duration>.empty();
  @override
  Stream<bool> get playingStream => const Stream<bool>.empty();
  @override
  Stream<bool> get bufferingStream => const Stream<bool>.empty();
  @override
  Stream<bool> get completedStream => const Stream<bool>.empty();
  @override
  Stream<Map<String, dynamic>>? get errorStream => null;
  @override
  bool get supportsRuntimeTrackSelection => true;
  @override
  bool get canRenderBitmapSubtitles => true;
  @override
  bool get requiresStartupMediaReadyCheck => false;
  @override
  bool get nativelyHandlesStartPosition => true;
  @override
  bool get demuxesEmbeddedSubtitles => true;

  @override
  Map<String, dynamic> getDeviceProfile({
    bool useProgressiveTranscode = false,
  }) => <String, dynamic>{};

  final played = <Map<String, dynamic>>[];

  @override
  Future<void> play(
    dynamic mediaItem, {
    Duration startPosition = Duration.zero,
  }) async => played.add(mediaItem as Map<String, dynamic>);

  @override
  bool get supportsDirectPlayAudioSwitch => true;

  @override
  Future<void> setSecondarySubtitleDelay(double seconds) async {}

  final delays = <double>[];

  @override
  Future<void> setSubtitleDelay(double seconds) async => delays.add(seconds);

  @override
  Future<void> stop() async {}

  @override
  Future<void> setSubtitleTrack(
    int trackId, {
    bool isBitmapSubtitle = false,
    String? subtitleCodec,
    bool isExternalSubtitle = false,
    String? externalSubtitleUrl,
  }) async {}

  @override
  Future<void> disableSubtitleTrack() async {}

  @override
  Future<void> waitForTracksReady() async {}

  @override
  Future<void> waitForEmbeddedSubtitleCount(int count) async {}

  @override
  Future<void> setAudioTrack(int trackId) async {}

  @override
  Future<void> addExternalSubtitle(
    String url, {
    String? title,
    String? language,
    String? codec,
  }) async {}

  @override
  Future<void> setSubtitleRendererMode(SubtitleRendererMode mode) async {}

  @override
  void dispose() {}
}

class _TestResolver extends MediaStreamResolver {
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
    return StreamResolutionResult(
      streamUrl: 'http://server.test/stream',
      mediaSourceId: 'source-1',
      playSessionId: 'session-1',
      playMethod: StreamPlayMethod.directPlay,
      mediaStreams:
          ((mediaItem as Map)['MediaStreams'] as List)
              .cast<Map<String, dynamic>>(),
    );
  }
}

Map<String, dynamic> _episode(String id) => <String, dynamic>{
  'Id': id,
  'Type': 'Episode',
  'MediaStreams': _streams,
};

Future<PlaybackManager> _playingWithSubtitlesOff() async {
  final manager = PlaybackManager()
    ..setBackend(_TestBackend())
    ..setResolver(_TestResolver());
  await manager.playItems(<dynamic>[_episode('e1')]);
  await manager.disableSubtitles();
  return manager;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a switch made from inside the player keeps subtitles off', () async {
    final manager = await _playingWithSubtitlesOff();
    addTearDown(manager.dispose);

    await manager.playItems(<dynamic>[
      _episode('e2'),
    ], carryTrackSelections: true);

    expect(manager.lastExplicitSubtitleEnabled, isFalse);
    expect(manager.subtitleStreamIndex, -1);
  });

  test('a fresh launch starts from no pick at all', () async {
    final manager = await _playingWithSubtitlesOff();
    addTearDown(manager.dispose);

    await manager.playItems(<dynamic>[_episode('e2')]);

    expect(manager.lastExplicitSubtitleEnabled, isNull);
  });

  Map<String, dynamic> track(
    String type,
    int index,
    String title, {
    bool forced = false,
  }) => {
    'Type': type,
    'Index': index,
    'Codec': type == 'Audio' ? 'aac' : 'subrip',
    'Language': 'fre',
    'Title': title,
    'IsForced': forced,
  };

  Map<String, dynamic> episode(
    String id,
    List<Map<String, dynamic>> streams, {
    String series = 's1',
  }) => {
    'Id': id,
    'Type': 'Episode',
    'SeriesId': series,
    'MediaStreams': streams,
  };

  Future<(PlaybackManager, _TestBackend)> playing(
    List<Map<String, dynamic>> queue,
  ) async {
    final backend = _TestBackend();
    final manager = PlaybackManager()
      ..setBackend(backend)
      ..setResolver(_TestResolver());
    addTearDown(manager.dispose);
    await manager.playItems(queue);
    return (manager, backend);
  }

  test('full subtitles are not swapped for the forced ones', () async {
    final (manager, _) = await playing([
      episode('e1', [
        track('Subtitle', 2, 'Forcés', forced: true),
        track('Subtitle', 3, 'Complets'),
      ]),
      // Worded another way, so only the kind of track tells them apart.
      episode('e2', [
        track('Subtitle', 2, 'FR forced', forced: true),
        track('Subtitle', 3, 'FR full'),
      ]),
    ]);
    await manager.changeSubtitleTrack(3);

    await manager.nextInQueue();

    expect(manager.subtitleStreamIndex, 3);
  });

  test('a dub that changed place is followed by its name', () async {
    final (manager, _) = await playing([
      episode('e1', [track('Audio', 1, 'VFF'), track('Audio', 2, 'VFQ')]),
      episode('e2', [track('Audio', 1, 'VFQ'), track('Audio', 2, 'VFF')]),
    ]);
    await manager.changeAudioTrack(1);

    await manager.nextInQueue();

    expect(manager.audioStreamIndex, 2);
  });

  test('the subtitle delay holds across a series, not past it', () async {
    final (manager, backend) = await playing([
      episode('e1', _streams),
      episode('e2', _streams),
      episode('x1', _streams, series: 's2'),
    ]);
    await manager.setSecondarySubtitleDelay(1.5);
    await manager.nextInQueue();
    expect(manager.secondarySubtitleDelaySeconds, 1.5);
    await manager.nextInQueue();
    expect(manager.secondarySubtitleDelaySeconds, 0);

    final sessions = [
      for (final p in backend.played) p['subtitleDelaySessionId'],
    ];
    expect(sessions[1], sessions[0]);
    expect(sessions[2], isNot(sessions[0]));

    // The same series launched afresh starts without the old delay.
    await manager.playItems([episode('e1', _streams)]);
    expect(
      sessions,
      isNot(contains(backend.played.last['subtitleDelaySessionId'])),
    );
  });

  test('a delay made up for one subtitle file does not reach the next episode', () async {
    final (manager, backend) = await playing([
      episode('e1', _streams),
      episode('e2', _streams),
      episode('e3', _streams),
    ]);
    await manager.setSubtitleDelay(1.5);
    await manager.nextInQueue();
    expect(manager.subtitleDelaySeconds, 1.5);
    await manager.setSubtitleDelay(60);
    await manager.nextInQueue();
    expect(manager.subtitleDelaySeconds, 0);
    expect(backend.delays, [1.5, 60, 0]);
    final sessions = [for (final p in backend.played) p['subtitleDelaySessionId']];
    expect(sessions[1], sessions[0]);
    expect(sessions[2], isNot(sessions[1]));
  });

  test('an episode starts at the speed kept for its series', () async {
    final backend = _TestBackend();
    final manager = PlaybackManager()
      ..setBackend(backend)
      ..setResolver(_TestResolver())
      ..playbackSpeedSelector = (item) =>
          (item as Map)['SeriesId'] == 's1' ? 1.5 : null;
    addTearDown(manager.dispose);

    await manager.playItems([episode('x1', _streams, series: 's2')]);
    expect(backend.speeds, isEmpty);
    await manager.playItems([episode('e1', _streams)]);
    expect(backend.speeds, [1.5]);

    // The same item again, after the IPTV player left the engine at 2x.
    final again = manager.queueService.currentItem;
    backend.speeds.add(2);
    await manager.playItems([again]);
    expect(backend.speeds.last, 1.5);
  });
}
