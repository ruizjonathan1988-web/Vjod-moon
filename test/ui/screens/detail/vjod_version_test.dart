// Le volet « Sources & langues » de la fiche : toucher une version du serveur
// lance cette version-là, même si la fiche se recharge en la retenant.
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:moonfin/auth/repositories/user_repository.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/repositories/offline_repository.dart';
import 'package:moonfin/data/services/plugin_sync_service.dart';
import 'package:moonfin/data/services/vjod/xtream_catalog.dart';
import 'package:moonfin/data/viewmodels/item_detail_view_model.dart';
import 'package:moonfin/data/viewmodels/seerr_media_detail_view_model.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/preference_constants.dart';
import 'package:moonfin/preference/seerr_preferences.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/navigation/destinations.dart';
import 'package:moonfin/ui/screens/detail/modern/modern_detail_content.dart';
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
class _Player extends Mock implements PlaybackManager {
  _Player(this.queueService);

  @override
  final QueueService queueService;
  final lues = <String?>[];

  @override
  PlaybackBringupState get bringupState => PlaybackBringupState(
    phase: lues.isEmpty ? PlaybackBringupPhase.preparing : PlaybackBringupPhase.stoppingPrevious,
  );

  @override
  Null get currentResolution => null;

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
  }) async => lues.add(mediaSourceId);

  @override
  void setBitrateOverride(int? mbps) {}

  @override
  void beginPlaybackPreparation() {}

  @override
  void skipExternalRoutingOnce() {}

  @override
  void cancelPlaybackPreparation() {}
}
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
  late _Player player;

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

    final queueService = MockQueueService();
    when(() => queueService.currentItem).thenReturn(null);
    player = _Player(queueService);
    GetIt.instance.registerSingleton<PlaybackManager>(player);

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
    when(() => vm.load()).thenAnswer((_) async {});
  });

  tearDown(() {
    ThemeRegistry.setActiveById(ThemeRegistry.moonfinId);
    PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
    return GetIt.instance.reset();
  });

  Map<String, dynamic> version(String id, String name) => {
    'Id': id,
    'Name': name,
    'MediaStreams': [
      {'Type': 'Video', 'Codec': 'h264', 'Index': 0},
      {'Type': 'Audio', 'Index': 1, 'Language': 'fre'},
    ],
  };

  testWidgets('toucher une version lance celle-là, puis la fiche la retient', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    when(() => vm.item).thenReturn(AggregatedItem(
      id: 'film-1',
      serverId: 'server-1',
      rawData: {
        'Id': 'film-1',
        'Name': 'Le Phare',
        'Type': 'Movie',
        'MediaType': 'Video',
        'MediaSources': [version('a', 'Version courte'), version('b', 'Version longue')],
      },
    ));
    when(() => vm.actors).thenReturn([
      {'Name': 'A. Morel', 'Id': 'acteur-1'},
    ]);
    final retenues = <String?>[];
    final recharge = ValueNotifier(false);
    addTearDown(recharge.dispose);
    final router = GoRouter(routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => Scaffold(
          body: ValueListenableBuilder(
            valueListenable: recharge,
            // La vraie fiche laisse la place à son squelette en rechargeant.
            builder: (_, charge, _) => charge
                ? const SizedBox()
                : ModernDetailContent(
                    viewModel: vm,
                    prefs: prefs,
                    backdropUrl: ValueNotifier<String?>(null),
                    onSelectedMediaSourceChanged: (id) {
                      retenues.add(id);
                      recharge.value = true;
                    },
                    actionsExpanded: false,
                    onActionsExpandedChanged: (_) {},
                  ),
          ),
        ),
      ),
      GoRoute(path: Destinations.videoPlayer, builder: (_, _) => const Text('lecteur')),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(
      routerConfig: router,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
    ));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Sources & langues'), findsOneWidget);
    expect(find.text('Version courte'), findsNothing, reason: 'déjà dit dans le volet');
    // Un acteur sans portrait garde une silhouette.
    expect(find.byIcon(Icons.person_rounded), findsOneWidget);
    // La souris posée dessus dessine le même.
    final souris = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await souris.addPointer(location: Offset.zero);
    await souris.moveTo(tester.getCenter(find.text('Play')));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 200));
    // L'anneau de la télécommande : le trait sombre passe par-dessus l'ivoire,
    // sinon « Lire », ivoire lui aussi, semble seulement plus gros.
    final anneaux = [
      for (final w in tester.widgetList<AnimatedContainer>(find.byType(AnimatedContainer)))
        if (w.decoration case BoxDecoration(boxShadow: [final dessous, final dessus]))
          if (dessous.blurRadius == 0) (dessous.spreadRadius, dessus.spreadRadius),
    ];
    expect(anneaux, isNotEmpty);
    await souris.removePointer();
    for (final (dessous, dessus) in anneaux) {
      expect(dessous, greaterThan(dessus));
    }
    await tester.tap(find.text('Serveur · Version longue'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(player.lues, ['b']);
    expect(find.text('lecteur'), findsOneWidget);
    router.pop();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(retenues, ['b']);
  });
}
