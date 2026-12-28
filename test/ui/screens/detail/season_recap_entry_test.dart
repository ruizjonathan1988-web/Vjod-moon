// « Prêt pour la nouvelle saison » sur la fiche d'une série.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:moonfin/auth/repositories/user_repository.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/models/upcoming_episode_info.dart';
import 'package:moonfin/data/repositories/offline_repository.dart';
import 'package:moonfin/data/services/plugin_sync_service.dart';
import 'package:moonfin/data/services/vjod/xtream_catalog.dart';
import 'package:moonfin/data/viewmodels/item_detail_view_model.dart';
import 'package:moonfin/data/viewmodels/seerr_media_detail_view_model.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/preference_constants.dart';
import 'package:moonfin/preference/seerr_preferences.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/screens/detail/modern/modern_detail_content.dart';
import 'package:moonfin/ui/screens/vjod/season_recap_screen.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:playback_core/playback_core.dart';

class MockItemDetailViewModel extends Mock implements ItemDetailViewModel {
  // No IPTV copies of the title.
  @override
  List<XtreamTitle> get providerCopies => const [];
  @override
  int get libraryHeight => 0;
}
class MockPluginSyncService extends Mock implements PluginSyncService {}
class MockSeerrPreferences extends Mock implements SeerrPreferences {}
class MockMediaServerClient extends Mock implements MediaServerClient {}
class MockImageApi extends Mock implements ImageApi {}
class MockUserRepository extends Mock implements UserRepository {}
class MockOfflineRepository extends Mock implements OfflineRepository {}
class MockPlaybackManager extends Mock implements PlaybackManager {}
class MockQueueService extends Mock implements QueueService {}
class MockSeerrMediaDetailViewModel extends Mock
    implements SeerrMediaDetailViewModel {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late UserPreferences prefs;
  late MockItemDetailViewModel vm;
  late MockPluginSyncService pluginSyncService;
  late MockSeerrPreferences seerrPrefs;
  late MockMediaServerClient mediaClient;
  late MockImageApi imageApi;
  late MockUserRepository userRepo;
  late MockOfflineRepository offlineRepo;

  setUp(() async {
    await GetIt.instance.reset();
    ThemeRegistry.setActiveById(ThemeRegistry.vjodId);
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    prefs = UserPreferences(store);
    await prefs.set(UserPreferences.detailScreenStyle, DetailScreenStyle.modern);
    await prefs.set(UserPreferences.detailExpandedTabs, true);

    GetIt.instance.registerSingleton<UserPreferences>(prefs);

    pluginSyncService = MockPluginSyncService();
    when(() => pluginSyncService.seerrAvailable).thenReturn(false);
    when(() => pluginSyncService.pluginAvailable).thenReturn(false);
    GetIt.instance.registerSingleton<PluginSyncService>(pluginSyncService);

    seerrPrefs = MockSeerrPreferences();
    when(() => seerrPrefs.labelOrDefault(any())).thenReturn('Discover');
    when(() => seerrPrefs.showRequestStatus).thenReturn(false);
    GetIt.instance.registerSingleton<SeerrPreferences>(seerrPrefs);

    mediaClient = MockMediaServerClient();
    when(() => mediaClient.serverType).thenReturn(ServerType.jellyfin);
    imageApi = MockImageApi();
    when(() => mediaClient.imageApi).thenReturn(imageApi);
    when(
      () => imageApi.getPrimaryImageUrl(
        any(),
        maxWidth: any(named: 'maxWidth'),
        maxHeight: any(named: 'maxHeight'),
        tag: any(named: 'tag'),
      ),
    ).thenReturn('http://server/img');
    GetIt.instance.registerSingleton<MediaServerClient>(mediaClient);

    userRepo = MockUserRepository();
    when(() => userRepo.currentUserStream).thenAnswer((_) => const Stream.empty());
    when(() => userRepo.currentUser).thenReturn(null);
    GetIt.instance.registerSingleton<UserRepository>(userRepo);

    offlineRepo = MockOfflineRepository();
    when(() => offlineRepo.getSeriesEpisodes(any())).thenAnswer((_) async => []);
    when(() => offlineRepo.getSeasonEpisodes(any())).thenAnswer((_) async => []);
    when(() => offlineRepo.getItem(any())).thenAnswer((_) async => null);
    GetIt.instance.registerSingleton<OfflineRepository>(offlineRepo);

    final playbackManager = MockPlaybackManager();
    final queueService = MockQueueService();
    when(() => playbackManager.queueService).thenReturn(queueService);
    when(() => queueService.currentItem).thenReturn(null);
    when(() => playbackManager.currentResolution).thenReturn(null);
    GetIt.instance.registerSingleton<PlaybackManager>(playbackManager);

    PlatformDetection.setInterfaceLayout(InterfaceLayout.desktop);

    vm = MockItemDetailViewModel();
    when(() => vm.seasons).thenReturn([]);
    when(() => vm.episodes).thenReturn([]);
    when(() => vm.seriesEpisodes).thenReturn([]);
    when(() => vm.seasonsLoaded).thenReturn(false);
    when(() => vm.episodesLoaded).thenReturn(false);
    when(() => vm.seriesEpisodesLoaded).thenReturn(false);
    when(() => vm.similar).thenReturn([]);
    when(() => vm.collectionItems).thenReturn([]);
    when(() => vm.missingCollectionItems).thenReturn([]);
    when(() => vm.parentCollections).thenReturn([]);
    when(() => vm.playlistItems).thenReturn([]);
    when(() => vm.playlistIndexBuilding).thenReturn(false);
    when(() => vm.tracks).thenReturn([]);
    when(() => vm.albums).thenReturn([]);
    when(() => vm.filmography).thenReturn([]);
    when(() => vm.features).thenReturn([]);
    when(() => vm.seerr).thenReturn(null);
    when(() => vm.state).thenReturn(ItemDetailState.ready);
    when(() => vm.error).thenReturn(null);
    when(() => vm.effectiveSeasonId).thenReturn(null);
    when(() => vm.selectedAudioIndex).thenReturn(null);
    when(() => vm.selectedSubtitleIndex).thenReturn(null);
    when(() => vm.actors).thenReturn([]);
    when(() => vm.directors).thenReturn([]);
    when(() => vm.writers).thenReturn([]);
    when(() => vm.isSeerrOnly).thenReturn(false);
    when(() => vm.localPersonId).thenReturn(null);
    when(() => vm.nextUp).thenReturn(null);
    when(() => vm.loadAllSeriesEpisodes()).thenAnswer((_) async {});
    when(() => vm.addListener(any())).thenReturn(null);
    when(() => vm.removeListener(any())).thenReturn(null);
    when(() => vm.ratings).thenReturn({});
    when(() => vm.imageApi).thenReturn(imageApi);
    when(() => vm.canManagePlaylistTracks).thenReturn(false);
    when(() => vm.playlistLoadingMore).thenReturn(false);
    when(() => vm.filmographyMovies).thenReturn([]);
    when(() => vm.filmographySeries).thenReturn([]);
    when(() => vm.supportsNumericUserRatings).thenReturn(false);
    when(() => vm.isRatingMutationInProgress).thenReturn(false);
    when(() => vm.contextSeasonId).thenReturn(null);
  });

  tearDown(() {
    ThemeRegistry.setActiveById(ThemeRegistry.moonfinId);
    PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
    return GetIt.instance.reset();
  });

  AggregatedItem seriesItem() => AggregatedItem(
        id: 'series-1',
        serverId: 'server-1',
        rawData: const {'Id': 'series-1', 'Name': 'Arcane', 'Type': 'Series'},
      );

  Widget buildTestWidget({FocusNode? initialFocusNode}) {
    return MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: ModernDetailContent(
          viewModel: vm,
          prefs: prefs,
          initialFocusNode: initialFocusNode,
          backdropUrl: ValueNotifier<String?>(null),
          onSelectedMediaSourceChanged: (_) {},
          actionsExpanded: false,
          onActionsExpandedChanged: (_) {},
        ),
      ),
    );
  }

  AggregatedItem ep(int s, int e, {bool seen = true}) => AggregatedItem(id: 's${s}e$e', serverId: 'server-1', rawData: {
        'Id': 's${s}e$e',
        'Type': 'Episode',
        'Name': 'Épisode $s-$e',
        'ParentIndexNumber': s,
        'IndexNumber': e,
        'Overview': 'Histoire $s-$e.',
        'UserData': {'Played': seen},
      });

  Future<void> open(WidgetTester tester, List<AggregatedItem> episodes) async {
    await tester.binding.setSurfaceSize(const Size(1280, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    when(() => vm.item).thenReturn(seriesItem());
    when(() => vm.seriesEpisodes).thenReturn(episodes);
    when(() => vm.seriesEpisodesLoaded).thenReturn(true);
    when(() => vm.upcomingEpisode).thenReturn(UpcomingEpisodeInfo(
      seasonNumber: 2,
      episodeNumber: 1,
      airDate: DateTime.now().add(const Duration(days: 20)),
    ));
    await tester.pumpWidget(buildTestWidget());
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('saison 1 vue et saison 2 bientôt là : la fiche propose le résumé et l’ouvre', (tester) async {
    await open(tester, [ep(1, 1), ep(1, 2)]);
    final button = find.textContaining('Prêt pour la saison 2 ?');
    expect(button, findsOneWidget);
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(SeasonRecapScreen), findsOneWidget);
  });

  testWidgets('saison 1 pas finie : la fiche ne propose rien', (tester) async {
    await open(tester, [ep(1, 1), ep(1, 2, seen: false)]);
    expect(find.textContaining('Prêt pour la saison'), findsNothing);
    expect(find.textContaining('1-2'), findsWidgets);
  });
}
