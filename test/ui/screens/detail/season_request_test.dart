// « Saison N · Demander », sur la fiche d'une série du serveur, ouvre la
// demande sur place ; un refus de Seerr se dit.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/auth/repositories/user_repository.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/repositories/offline_repository.dart';
import 'package:moonfin/data/repositories/seerr_repository.dart';
import 'package:moonfin/data/services/plugin_sync_service.dart';
import 'package:moonfin/data/services/seerr/seerr_api_models.dart';
import 'package:moonfin/data/services/seerr/seerr_error.dart';
import 'package:moonfin/data/services/vjod/iptv_episodes.dart';
import 'package:moonfin/data/services/vjod/tv_playlists.dart';
import 'package:moonfin/data/services/vjod/xtream_catalog.dart';
import 'package:moonfin/data/viewmodels/item_detail_view_model.dart';
import 'package:moonfin/data/viewmodels/seerr_media_detail_view_model.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/preference_constants.dart';
import 'package:moonfin/preference/seerr_preferences.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/screens/detail/modern/modern_detail_content.dart';
import 'package:moonfin/ui/widgets/seerr/seerr_request_dialog.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:playback_core/playback_core.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _english = XtreamTitle(
  kind: XtreamKind.series,
  id: '10',
  name: 'The Islands',
  tag: 'EN',
  poster: '',
  extension: '',
  searchKey: 'the islands',
  tmdbId: '42',
);

const _french = XtreamTitle(
  kind: XtreamKind.series,
  id: '9',
  name: 'Les Îles',
  tag: 'FR',
  poster: '',
  extension: '',
  searchKey: 'les iles',
  tmdbId: '42',
);

class _Vm extends Mock implements ItemDetailViewModel {
  List<XtreamTitle> copies = const [];
  @override
  List<XtreamTitle> get providerCopies => copies;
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

class _Seerr extends Mock implements SeerrRepository {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late UserPreferences prefs;
  late _Vm vm;
  late _Seerr repo;
  late SeerrMediaDetailViewModel seerr;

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
    when(() => seerrPrefs.fourKMovieProfileId).thenReturn('');
    when(() => seerrPrefs.fourKMovieRootFolderId).thenReturn('');
    when(() => seerrPrefs.fourKMovieServerId).thenReturn('');
    when(() => seerrPrefs.fourKTvProfileId).thenReturn('');
    when(() => seerrPrefs.fourKTvRootFolderId).thenReturn('');
    when(() => seerrPrefs.fourKTvServerId).thenReturn('');
    when(() => seerrPrefs.hdMovieProfileId).thenReturn('');
    when(() => seerrPrefs.hdMovieRootFolderId).thenReturn('');
    when(() => seerrPrefs.hdMovieServerId).thenReturn('');
    when(() => seerrPrefs.hdTvProfileId).thenReturn('');
    when(() => seerrPrefs.hdTvRootFolderId).thenReturn('');
    when(() => seerrPrefs.hdTvServerId).thenReturn('');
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

    repo = _Seerr();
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
    when(() => vm.isSeerrOnly).thenReturn(false);
    when(() => vm.loadAllSeriesEpisodes()).thenAnswer((_) async {});
    when(() => vm.imageApi).thenReturn(images);
    when(() => vm.canManagePlaylistTracks).thenReturn(false);
    when(() => vm.playlistLoadingMore).thenReturn(false);
    when(() => vm.supportsNumericUserRatings).thenReturn(false);
    when(() => vm.isRatingMutationInProgress).thenReturn(false);
    when(() => vm.item).thenReturn(AggregatedItem(
      id: 'serie',
      serverId: 's',
      rawData: const {'Id': 'serie', 'Name': 'Les Îles', 'Type': 'Series'},
    ));
    when(() => vm.seriesEpisodes).thenReturn([
      AggregatedItem(id: 'e1', serverId: 's', rawData: const {
        'Id': 'e1',
        'Type': 'Episode',
        'Name': 'Un',
        'ParentIndexNumber': 1,
        'IndexNumber': 1,
      }),
    ]);
    when(() => vm.seriesEpisodesLoaded).thenReturn(true);
  });

  tearDown(() {
    seerr.dispose();
    ThemeRegistry.setActiveById(ThemeRegistry.moonfinId);
    PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
    return GetIt.instance.reset();
  });

  final opened = <String>[];

  Future<void> open(WidgetTester tester, {int rights = SeerrPermission.request, SeerrMediaInfo? info, bool wished = false}) async {
    opened.clear();
    when(() => repo.ensureInitialized()).thenAnswer((_) async {});
    when(() => repo.getPublicSettings()).thenAnswer((_) async => const {});
    when(() => repo.getCurrentUser()).thenAnswer(
      (_) async => SeerrUser(id: 1, permissions: rights),
    );
    final details = SeerrTvDetails(
      id: 42,
      name: 'Les Îles',
      numberOfSeasons: 3,
      mediaInfo: info,
    );
    when(() => repo.getTvDetailsWithWatchlist(42)).thenAnswer((_) async => (details, wished));
    when(() => repo.getTvDetails(42)).thenAnswer((_) async => details);
    seerr = SeerrMediaDetailViewModel(repo, GetIt.instance<SeerrPreferences>());
    await seerr.load('42', 'tv');
    expect(seerr.state.numberOfSeasons, 3);
    when(() => vm.seerr).thenReturn(seerr);

    await tester.binding.setSurfaceSize(const Size(1280, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final router = GoRouter(
      routes: [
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
      ],
      errorBuilder: (_, state) {
        opened.add('${state.uri}');
        return const SizedBox();
      },
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(
      routerConfig: router,
      locale: const Locale('fr'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
    ));
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<void> press(WidgetTester tester, Finder what) async {
    await tester.ensureVisible(what);
    await tester.tap(what);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  When<Future<SeerrRequest>> stubRequest() =>
      when(() => repo.createRequest(
      mediaId: any(named: 'mediaId'),
      mediaType: any(named: 'mediaType'),
      seasons: any(named: 'seasons'),
      allSeasons: any(named: 'allSeasons'),
      is4k: any(named: 'is4k'),
      profileId: any(named: 'profileId'),
      rootFolder: any(named: 'rootFolder'),
      serverId: any(named: 'serverId'),
    ));

  /// Laisse partir le message.
  Future<void> goAway(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 10));
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('la demande s’ouvre sur la fiche, la saison déjà cochée', (tester) async {
    stubRequest().thenThrow(const SeerrRequestException(SeerrRequestErrorKind.quotaExceeded));
    await open(tester);
    await press(tester, find.text('Saison 2 · Demander'));
    expect(opened, isEmpty);
    final sheet = tester.widget<SeerrRequestDialog>(find.byType(SeerrRequestDialog));
    expect(sheet.season, 2);

    // Seerr refuse : la feuille est fermée, la fiche le dit.
    final l10n = AppLocalizations.of(tester.element(find.byType(SeerrRequestDialog)));
    await press(tester, find.text(l10n.submitRequest));
    verify(() => repo.createRequest(
      mediaId: 42,
      mediaType: 'tv',
      seasons: [2],
      allSeasons: false,
      is4k: false,
      profileId: any(named: 'profileId'),
      rootFolder: any(named: 'rootFolder'),
      serverId: any(named: 'serverId'),
    )).called(1);
    expect(find.byType(SeerrRequestDialog), findsNothing);
    expect(find.text('La demande a échoué'), findsOneWidget);
    expect(find.text('Limite de demandes atteinte'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('mise de côté avant d’arriver sur le serveur : elle est dans la liste, et en sort', (tester) async {
    when(() => repo.removeFromWatchlist(tmdbId: 42, mediaType: 'tv')).thenAnswer((_) async {});
    await open(tester, wished: true);
    await press(tester, find.text('Dans ma liste'));
    verify(() => repo.removeFromWatchlist(tmdbId: 42, mediaType: 'tv')).called(1);
    verifyNever(() => vm.toggleFavorite());
    expect(seerr.state.onUserWatchlist, isFalse);
    await goAway(tester);
  });

  testWidgets('sortir de la liste échoue : la fiche le dit', (tester) async {
    when(() => repo.removeFromWatchlist(tmdbId: 42, mediaType: 'tv')).thenThrow(StateError('coupure'));
    await open(tester, wished: true);
    await press(tester, find.text('Dans ma liste'));
    expect(find.textContaining('toujours dans ta liste'), findsOneWidget);
    expect(seerr.state.onUserWatchlist, isTrue);
    await tester.pump(const Duration(seconds: 5));
    await goAway(tester);
  });

  testWidgets('une saison déjà demandée se dit, et n’est pas cochée', (tester) async {
    await open(
      tester,
      info: SeerrMediaInfo(status: 4, requests: [
        SeerrRequest(
          id: 9,
          status: SeerrRequest.statusApproved,
          type: 'tv',
          seasons: const [SeerrSeasonRequest(id: 1, seasonNumber: 2, status: 2)],
        ),
      ]),
    );
    expect(find.text('Saison 3 · Demander'), findsOneWidget);
    await press(tester, find.text('Saison 2 · demandée'));
    expect(tester.widget<SeerrRequestDialog>(find.byType(SeerrRequestDialog)).season, isNull);
  });

  testWidgets('demande acceptée : la fiche le dit', (tester) async {
    stubRequest().thenAnswer((_) async => SeerrRequest(id: 5, status: 1, type: 'tv'));
    await open(tester);
    await press(tester, find.text('Saison 2 · Demander'));
    final l10n = AppLocalizations.of(tester.element(find.byType(SeerrRequestDialog)));
    await press(tester, find.text(l10n.submitRequest));
    expect(find.text(l10n.requestSentTitle), findsOneWidget);
    await goAway(tester);
  });

  testWidgets('une demande pendant qu’une autre part : on le dit', (tester) async {
    final first = Completer<SeerrRequest>();
    stubRequest().thenAnswer((_) => first.future);
    await open(tester);
    for (final n in [2, 3]) {
      await press(tester, find.text('Saison $n · Demander'));
      final l10n = AppLocalizations.of(tester.element(find.byType(SeerrRequestDialog)));
      await press(tester, find.text(l10n.submitRequest));
    }
    expect(find.textContaining('Une autre demande était en cours'), findsOneWidget);
    first.complete(SeerrRequest(id: 5, status: 1, type: 'tv'));
    await goAway(tester);
  });

  testWidgets('une saison que Seerr croit encore là n’est pas proposée', (tester) async {
    await open(
      tester,
      info: const SeerrMediaInfo(status: 4, seasons: [
        SeerrSeasonAvailability(seasonNumber: 2, status: 5),
      ]),
    );
    expect(find.text('Saison 2 · Demander'), findsNothing);
    expect(find.text('Saison 3 · Demander'), findsOneWidget);
  });

  testWidgets('avec le seul droit de demander des films, rien n’est proposé', (tester) async {
    await open(tester, rights: SeerrPermission.requestMovie);
    expect(find.textContaining('Demander'), findsNothing);
    expect(find.text('Saison 1'), findsWidgets);
  });

  AggregatedItem iptvEpisode(int season, int number, {double percent = 0}) => AggregatedItem(
    id: 'iptv:s${season}e$number',
    serverId: iptvEpisodeServer,
    rawData: {
      'Id': 'iptv:s${season}e$number',
      'Type': 'Episode',
      'Name': 'S$season partie $number',
      'ParentIndexNumber': season,
      'IndexNumber': number,
      'UserData': {'Played': false, if (percent > 0) 'PlayedPercentage': percent},
      'VjodIptv': {'ep': 's${season}e$number', 'ext': 'mkv', 'season': season, 'number': number},
    },
  );

  testWidgets('une saison qu’une autre version de l’IPTV a se regarde, sans demande', (tester) async {
    when(() => vm.iptvSeries).thenReturn(_french);
    when(() => vm.iptvCopyWithSeason(3)).thenReturn(_english);
    when(() => vm.showIptvSeries(_english)).thenAnswer((_) async {
      when(() => vm.seriesEpisodes).thenReturn([iptvEpisode(1, 1, percent: 40), iptvEpisode(3, 1)]);
      return true;
    });
    await open(tester);
    expect(find.text('Saison 2 · Demander'), findsOneWidget);
    await press(tester, find.text('Saison 3 · en anglais'));
    expect(find.byType(SeerrRequestDialog), findsNothing);
    expect(find.text('S3 partie 1'), findsOneWidget);
    expect(opened, isEmpty);
  });

  testWidgets('cette version ne répond pas : la fiche le dit', (tester) async {
    when(() => vm.iptvSeries).thenReturn(_french);
    when(() => vm.iptvCopyWithSeason(3)).thenReturn(_english);
    when(() => vm.showIptvSeries(_english)).thenAnswer((_) async => false);
    await open(tester);
    await press(tester, find.text('Saison 3 · en anglais'));
    expect(find.textContaining('ne répond pas'), findsOneWidget);
    await goAway(tester);
  });

  testWidgets('choisir une version montre ses épisodes, sans relancer le dernier vu', (tester) async {
    vm.copies = const [_french, _english];
    final seerrPrefs = GetIt.instance<SeerrPreferences>();
    when(() => seerrPrefs.vjodProviderLanguages).thenReturn(const ['FR', 'EN']);
    when(() => seerrPrefs.maTvQuality).thenReturn('auto');
    when(() => seerrPrefs.maTvCeiling).thenReturn('');
    when(() => vm.providerCatalog).thenReturn(XtreamCatalog.forPlaylists(const [
      TvPlaylist(
        id: 'm',
        name: 'Ma TV',
        url: 'https://exemple.test/tv/xc',
        kind: TvPlaylistKind.xtream,
        username: 'vjod',
        password: 'k',
      ),
    ]));
    when(() => vm.isSeerrOnly).thenReturn(true);
    when(() => vm.readyNow).thenReturn([]);
    when(() => vm.iptvSeries).thenReturn(_french);
    when(() => vm.seriesEpisodes).thenReturn([iptvEpisode(1, 1, percent: 40), iptvEpisode(1, 2)]);
    when(() => vm.showIptvSeries(_english, quality: any(named: 'quality'), source: any(named: 'source')))
        .thenAnswer((_) async => true);
    await open(tester);
    if (find.text('En anglais').evaluate().isEmpty) {
      await press(tester, find.text('Sources & langues'));
    }
    await press(tester, find.text('En anglais').last);
    verify(() => vm.showIptvSeries(_english, quality: '', source: null)).called(1);
    expect(opened, isEmpty, reason: 'le lecteur ne s’ouvre pas tout seul');
    expect(find.textContaining('Choisis ta saison'), findsOneWidget);
    await goAway(tester);
  });
}
