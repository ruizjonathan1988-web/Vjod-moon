// Lancer un épisode depuis la liste de la fiche : mêmes précautions que
// « Regarder » sur la fiche de l'épisode.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/data/database/offline_database.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/repositories/offline_repository.dart';
import 'package:moonfin/data/services/media_server_client_factory.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/navigation/destinations.dart';
import 'package:moonfin/ui/screens/detail/play_episode.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:playback_core/playback_core.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Items extends Fake implements ItemsApi {
  bool down = false;

  @override
  Future<Map<String, dynamic>> getItem(String itemId, {String? mediaSourceId, String? fields}) async {
    if (down) throw Exception('coupure');
    return {
      'Id': itemId,
      'Type': 'Episode',
      'MediaSources': [
        {
          'Id': 's',
          'MediaStreams': [
            {'Type': 'Video', 'Codec': 'hevc', 'VideoRangeType': 'DOVI'},
          ],
        },
      ],
    };
  }
}

class _Client extends Fake implements MediaServerClient {
  @override
  final _Items itemsApi = _Items();
}

class _Factory extends Fake implements MediaServerClientFactory {
  @override
  MediaServerClient? getClientIfExists(String serverId) => null;
}

class _NoDownloads extends Fake implements OfflineRepository {
  @override
  Future<DownloadedItem?> getItem(String itemId) async => null;
}

class _Player extends Fake implements PlaybackManager {
  List<String>? played;
  Duration? from;
  bool? direct;
  int? bitrate = 1;

  @override
  PlaybackBringupState get bringupState => PlaybackBringupState(
    phase: played == null ? PlaybackBringupPhase.preparing : PlaybackBringupPhase.stoppingPrevious,
  );

  @override
  bool get playbackDeferredToExternalPlayer => false;

  @override
  Future<void> playItems(
    List<dynamic> items, {
    int startIndex = 0,
    Duration startPosition = Duration.zero,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
    String? mediaSourceId,
    bool audioSelectionExplicit = false,
    bool subtitleSelectionExplicit = false,
    bool enableDirectPlay = true,
    bool enableDirectStream = true,
    bool enableTranscoding = true,
    bool autoPlay = true,
    bool carryTrackSelections = false,
  }) async {
    played = [for (final item in items) (item as AggregatedItem).id];
    from = startPosition;
    direct = enableDirectPlay && enableDirectStream;
  }

  @override
  void setBitrateOverride(int? mbps) => bitrate = mbps;

  @override
  void beginPlaybackPreparation() {}

  @override
  void skipExternalRoutingOnce() {}

  @override
  void cancelPlaybackPreparation() {}
}

AggregatedItem _episode(String id, {Map<String, dynamic> raw = const {}}) =>
    AggregatedItem(id: id, serverId: 's', rawData: {'Id': id, 'Type': 'Episode', 'RunTimeTicks': 600000000, ...raw});

void main() {
  late _Player player;
  late _Client client;

  setUp(() async {
    await GetIt.instance.reset();
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    player = _Player();
    client = _Client();
    GetIt.instance
      ..registerSingleton<UserPreferences>(UserPreferences(store))
      ..registerSingleton<OfflineRepository>(_NoDownloads())
      ..registerSingleton<MediaServerClientFactory>(_Factory())
      ..registerSingleton<MediaServerClient>(client)
      ..registerSingleton<PlaybackManager>(player);
  });

  tearDown(() {
    PlatformDetection.setTvMode(false);
    PlatformDetection.setDisplayHdrTypes(null);
  });

  Future<void> play(WidgetTester tester, AggregatedItem episode, List<AggregatedItem> shown) async {
    late BuildContext page;
    final router = GoRouter(routes: [
      GoRoute(path: '/', builder: (context, _) {
        page = context;
        return const SizedBox();
      }),
      GoRoute(path: Destinations.videoPlayer, builder: (_, _) => const Text('lecteur')),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    final done = playEpisodeThenNext(page, episode, shown);
    await tester.pumpAndSettle();
    router.pop();
    await tester.pumpAndSettle();
    await done;
  }

  final now = _episode('e2', raw: {
    'UserData': {'PlaybackPositionTicks': 3000000000, 'PlayedPercentage': 10.0},
  });

  testWidgets('reprend où il en était, puis la suite, sans les épisodes pas encore là', (tester) async {
    await play(tester, now, [
      _episode('e1'),
      now,
      _episode('e3'),
      _episode('e4', raw: {'LocationType': 'Virtual'}),
      _episode('e5'),
    ]);
    expect(player.played, ['e2', 'e3', 'e5']);
    expect(player.from, const Duration(minutes: 5));
    expect(player.direct, isTrue);
  });

  testWidgets('le débit réduit d’une lecture précédente est oublié', (tester) async {
    await play(tester, now, [now]);
    expect(player.bitrate, isNull);
  });

  testWidgets('une télé sans Dolby Vision reçoit une image convertie', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    PlatformDetection.setTvMode(true);
    await play(tester, now, [now]);
    debugDefaultTargetPlatformOverride = null;
    expect(player.direct, isFalse);
  });

  testWidgets('le détail de l’épisode ne vient pas : il se lance quand même', (tester) async {
    client.itemsApi.down = true;
    await play(tester, now, const []);
    expect(player.played, ['e2']);
  });
}
