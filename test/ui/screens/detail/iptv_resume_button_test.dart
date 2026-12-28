// Un film de Ma TV : au retour du lecteur, le bouton de la fiche dit où on en
// est, sans qu'il faille la rouvrir.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/auth/repositories/user_repository.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/repositories/offline_repository.dart';
import 'package:moonfin/data/services/plugin_sync_service.dart';
import 'package:moonfin/data/services/vjod/iptv_progress.dart';
import 'package:moonfin/data/services/vjod/tv_playlists.dart';
import 'package:moonfin/data/services/vjod/xtream_catalog.dart';
import 'package:moonfin/data/viewmodels/item_detail_view_model.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/preference_constants.dart';
import 'package:moonfin/preference/seerr_preferences.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/navigation/destinations.dart';
import 'package:moonfin/ui/screens/detail/modern/modern_detail_content.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:playback_core/playback_core.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _film = XtreamTitle(
  kind: XtreamKind.movie,
  id: '7',
  name: 'Le Phare',
  tag: '',
  poster: '',
  extension: 'mkv',
  searchKey: 'le phare',
  tmdbId: '42',
);

class _Vm extends Mock implements ItemDetailViewModel {
  @override
  List<XtreamTitle> get providerCopies => const [_film];
  @override
  int get libraryHeight => 0;
}

class _PluginSync extends Mock implements PluginSyncService {}

class _SeerrPrefs extends Mock implements SeerrPreferences {}

class _Client extends Mock implements MediaServerClient {}

class _Images extends Mock implements ImageApi {}

class _Users extends Mock implements UserRepository {}

class _Offline extends Mock implements OfflineRepository {}

class _Player extends Mock implements PlaybackManager {}

class _Queue extends Mock implements QueueService {}

/// Le lecteur : il enregistre la place pendant le film, et la dernière en se
/// fermant, comme le vrai.
class _FakePlayer extends StatefulWidget {
  const _FakePlayer(this.leaveAt);
  final Duration leaveAt;
  @override
  State<_FakePlayer> createState() => _FakePlayerState();
}

class _FakePlayerState extends State<_FakePlayer> {
  @override
  void dispose() {
    unawaited(IptvProgressStore.save(IptvWatch.movie(_film), widget.leaveAt, const Duration(hours: 2)));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const Text('lecteur');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late UserPreferences prefs;
  late _Vm vm;
  late Map<String, Object?>? place;
  late bool down;
  late int asked;

  setUp(() async {
    await GetIt.instance.reset();
    ThemeRegistry.setActiveById(ThemeRegistry.vjodId);
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    prefs = UserPreferences(store);
    await prefs.set(UserPreferences.detailScreenStyle, DetailScreenStyle.modern);
    await prefs.set(UserPreferences.detailExpandedTabs, true);
    final plugin = _PluginSync();
    when(() => plugin.seerrAvailable).thenReturn(false);
    when(() => plugin.pluginAvailable).thenReturn(false);
    final seerrPrefs = _SeerrPrefs();
    when(() => seerrPrefs.labelOrDefault(any())).thenReturn('Discover');
    when(() => seerrPrefs.showRequestStatus).thenReturn(false);
    when(() => seerrPrefs.vjodProviderLanguages).thenReturn(const []);
    when(() => seerrPrefs.maTvQuality).thenReturn('auto');
    when(() => seerrPrefs.maTvCeiling).thenReturn('');
    final images = _Images();
    when(() => images.getPrimaryImageUrl(any(),
        maxWidth: any(named: 'maxWidth'),
        maxHeight: any(named: 'maxHeight'),
        tag: any(named: 'tag'))).thenReturn('http://server/img');
    final client = _Client();
    when(() => client.serverType).thenReturn(ServerType.jellyfin);
    when(() => client.imageApi).thenReturn(images);
    final users = _Users();
    when(() => users.currentUserStream).thenAnswer((_) => const Stream.empty());
    final offline = _Offline();
    when(() => offline.getSeriesEpisodes(any())).thenAnswer((_) async => []);
    when(() => offline.getSeasonEpisodes(any())).thenAnswer((_) async => []);
    when(() => offline.getItem(any())).thenAnswer((_) async => null);
    final queue = _Queue();
    final player = _Player();
    when(() => player.queueService).thenReturn(queue);
    GetIt.instance
      ..registerSingleton<UserPreferences>(prefs)
      ..registerSingleton<PluginSyncService>(plugin)
      ..registerSingleton<SeerrPreferences>(seerrPrefs)
      ..registerSingleton<MediaServerClient>(client)
      ..registerSingleton<UserRepository>(users)
      ..registerSingleton<OfflineRepository>(offline)
      ..registerSingleton<PlaybackManager>(player);
    PlatformDetection.setInterfaceLayout(InterfaceLayout.desktop);

    place = null;
    down = false;
    asked = 0;
    IptvProgressStore.contextForTest = (
      endpoint: (path, [params = const {}]) => Uri.https('exemple.test', path, params),
      user: 'jon',
    );
    IptvProgressStore.clientForTest = MockClient((req) async {
      if (down) throw http.ClientException('coupure');
      if (req.method == 'POST') {
        final sent = jsonDecode(req.body) as Map<String, dynamic>;
        final pos = sent['pos'] as int;
        place = {'kind': 'movie', 'id': '7', 'pos': pos, 'dur': sent['dur'], 'done': pos > 6600};
        return http.Response('{}', 200);
      }
      asked++;
      return http.Response(jsonEncode({'progress': place}), 200);
    });
    vm = _Vm();
    for (final list in [
      () => vm.seasons,
      () => vm.episodes,
      () => vm.similar,
      () => vm.collectionItems,
      () => vm.missingCollectionItems,
      () => vm.playlistItems,
      () => vm.tracks,
      () => vm.albums,
      () => vm.filmography,
      () => vm.features,
      () => vm.filmographyMovies,
      () => vm.filmographySeries,
    ]) {
      when(list).thenReturn(<AggregatedItem>[]);
    }
    when(() => vm.parentCollections).thenReturn([]);
    when(() => vm.actors).thenReturn([]);
    when(() => vm.directors).thenReturn([]);
    when(() => vm.writers).thenReturn([]);
    when(() => vm.ratings).thenReturn({});
    when(() => vm.seasonsLoaded).thenReturn(false);
    when(() => vm.episodesLoaded).thenReturn(false);
    when(() => vm.playlistIndexBuilding).thenReturn(false);
    when(() => vm.state).thenReturn(ItemDetailState.ready);
    when(() => vm.isSeerrOnly).thenReturn(true);
    when(() => vm.refreshIptvEpisodes()).thenAnswer((_) async {});
    when(() => vm.readyNow).thenReturn([]);
    final catalog = XtreamCatalog.forPlaylists(const [
      TvPlaylist(
        id: 'm',
        name: 'Ma TV',
        url: 'https://exemple.test/tv/xc',
        kind: TvPlaylistKind.xtream,
        username: 'vjod',
        password: 'k',
      ),
    ]);
    when(() => vm.providerCatalog).thenReturn(catalog);
    when(() => vm.loadAllSeriesEpisodes()).thenAnswer((_) async {});
    when(() => vm.imageApi).thenReturn(images);
    when(() => vm.canManagePlaylistTracks).thenReturn(false);
    when(() => vm.playlistLoadingMore).thenReturn(false);
    when(() => vm.supportsNumericUserRatings).thenReturn(false);
    when(() => vm.isRatingMutationInProgress).thenReturn(false);
    when(() => vm.item).thenReturn(AggregatedItem(
      id: 'tmdb:movie:42',
      serverId: 'seerr',
      rawData: const {'Name': 'Le Phare', 'Type': 'Movie'},
    ));
    when(() => vm.seriesEpisodes).thenReturn([]);
    when(() => vm.seriesEpisodesLoaded).thenReturn(true);
  });

  tearDown(() {
    IptvProgressStore.contextForTest = null;
    IptvProgressStore.clientForTest = null;
    ThemeRegistry.setActiveById(ThemeRegistry.moonfinId);
    PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
    return GetIt.instance.reset();
  });

  late GoRouter router;
  var leaveAt = Duration.zero;

  Future<void> open(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    router = GoRouter(routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => Scaffold(
          body: ModernDetailContent(
            viewModel: vm,
            prefs: prefs,
            backdropUrl: ValueNotifier<String?>(null),
            onSelectedMediaSourceChanged: (_) {},
            actionsExpanded: false,
            onActionsExpandedChanged: (_) {},
          ),
        ),
      ),
      GoRoute(
        path: Uri.parse(Destinations.providerPlayer(url: 'u', title: 't')).path,
        builder: (_, _) => _FakePlayer(leaveAt),
      ),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(
      routerConfig: router,
      locale: const Locale('fr'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
    ));
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> watchUntil(WidgetTester tester, String button, Duration at) async {
    leaveAt = at;
    await tester.tap(find.text(button));
    await settle(tester);
    expect(find.text('lecteur'), findsOneWidget);
    router.pop();
    await settle(tester);
  }

  testWidgets('« Regarder » devient « Reprendre », puis suit la nouvelle place', (tester) async {
    await open(tester);
    await watchUntil(tester, 'Regarder', const Duration(minutes: 12));
    expect(find.text('Reprendre (12 min)'), findsOneWidget);
    await watchUntil(tester, 'Reprendre (12 min)', const Duration(minutes: 40));
    expect(find.text('Reprendre (40 min)'), findsOneWidget);
  });

  testWidgets('film fini : le bouton redit « Regarder »', (tester) async {
    place = {'kind': 'movie', 'id': '7', 'pos': 720, 'dur': 7200, 'done': false};
    await open(tester);
    await watchUntil(tester, 'Reprendre (12 min)', const Duration(minutes: 119));
    expect(find.text('Regarder'), findsOneWidget);
  });

  testWidgets('Ma TV muette au retour : le bouton garde ce qu’il disait', (tester) async {
    place = {'kind': 'movie', 'id': '7', 'pos': 720, 'dur': 7200, 'done': false};
    await open(tester);
    down = true;
    await watchUntil(tester, 'Reprendre (12 min)', const Duration(minutes: 40));
    expect(find.text('Reprendre (12 min)'), findsOneWidget);
  });

  testWidgets('série : les épisodes sont relus après le dernier enregistrement', (tester) async {
    await open(tester);
    await watchUntil(tester, 'Regarder', const Duration(minutes: 12));
    verify(() => vm.refreshIptvEpisodes()).called(1);
  });

  testWidgets('pendant le film, la fiche ne redemande rien', (tester) async {
    await open(tester);
    await tester.tap(find.text('Regarder'));
    await settle(tester);
    final before = asked;
    await IptvProgressStore.save(IptvWatch.movie(_film), const Duration(minutes: 5), const Duration(hours: 2));
    await settle(tester);
    expect(asked, before);
    router.pop();
    await settle(tester);
    expect(asked, greaterThan(before));
  });
}
