import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/auth/repositories/session_repository.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/models/home_row.dart';
import 'package:moonfin/data/repositories/multi_server_repository.dart';
import 'package:moonfin/data/repositories/seerr_repository.dart';
import 'package:moonfin/data/services/home_highlights.dart';
import 'package:moonfin/data/services/home_row_cache_store.dart';
import 'package:moonfin/data/services/plugin_sync_service.dart';
import 'package:moonfin/data/services/row_data_source.dart';
import 'package:moonfin/data/services/seerr/seerr_api_models.dart';
import 'package:moonfin/data/services/vjod/ma_tv_reports.dart';
import 'package:moonfin/data/models/media_bar_slide_item.dart';
import 'package:moonfin/data/viewmodels/media_bar_view_model.dart';
import 'package:moonfin/preference/home_section_config.dart';
import 'package:moonfin/preference/preference_constants.dart';
import 'package:moonfin/preference/seerr_preferences.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/screens/home/home_view_model.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Session extends Fake implements SessionRepository {
  @override
  String? get activeUserId => 'user';
}

class _Client extends Mock implements MediaServerClient {}

class _DataSource extends Mock implements RowDataSource {}

class _MediaBar extends Mock implements MediaBarViewModel {
  @override
  List<MediaBarSlideItem> get items => const [];
}

class _MultiServer extends Mock implements MultiServerRepository {}

/// Ce que le serveur dit avoir. Tant que [answeredAt] est nul, il n'a encore
/// rien dit.
class _PluginSync extends ChangeNotifier implements PluginSyncService {
  @override
  bool seerrAvailable = true;

  @override
  bool pluginAvailable = true;

  @override
  DateTime? answeredAt = DateTime(2026);

  void silent() {
    seerrAvailable = pluginAvailable = false;
    answeredAt = null;
  }

  void answers({required bool seerr}) {
    seerrAvailable = pluginAvailable = seerr;
    answeredAt = DateTime(2026);
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Ce que Seerr répond : rien du tout tant qu'il est [down].
class _Seerr extends Fake implements SeerrRepository {
  bool down = false;
  int asked = 0;

  @override
  bool isAvailable = true;

  /// Seerr est réglé sur le serveur, même si ce compte n'y a pas accès.
  @override
  bool serverReportsEnabled = false;

  @override
  Future<void> ensureInitialized({bool force = false}) async {}

  Future<T> _answer<T>(T value) {
    asked++;
    return down ? Future.error(TimeoutException('Seerr')) : Future.value(value);
  }

  @override
  Future<SeerrUser> getCurrentUser() => _answer(const SeerrUser(id: 1));

  @override
  Future<SeerrRequestListResponse> getRequests({
    String? filter,
    String? sort,
    int? requestedBy,
    int limit = 50,
    int offset = 0,
  }) => _answer(const SeerrRequestListResponse());

  @override
  Future<SeerrDiscoverPage> getWatchlist({int page = 1}) =>
      _answer(const SeerrDiscoverPage());

  /// Les séries du Top 10, rendues quand le test le décide.
  final series = Completer<SeerrDiscoverPage>();

  @override
  Future<List<FilmRelease>> getMovieReleases(int tmdbId) async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => switch (invocation.memberName) {
    #discoverMovies => Future<SeerrDiscoverPage>.value(_top),
    #discoverTv => series.future,
    _ => super.noSuchMethod(invocation),
  };
}

const _top = SeerrDiscoverPage(
  results: [
    SeerrDiscoverItem(id: 1, title: 'Un', posterPath: '/1.jpg'),
    SeerrDiscoverItem(id: 2, title: 'Deux', posterPath: '/2.jpg'),
    SeerrDiscoverItem(id: 3, title: 'Trois', posterPath: '/3.jpg'),
  ],
);

/// L'Accueil gardé de la dernière fois, avec les trois rangées de Seerr dont
/// « vide » veut dire vide.
class _Cache extends Fake implements HomeRowCacheStore {
  bool empty = false;

  @override
  Future<List<HomeRow>?> read(String cacheKey) async => empty
      ? null
      : [
          for (final id in _seerrRows)
            HomeRow(
              id: id,
              title: id,
              rowType: HomeRowType.pluginDynamic,
              items: [
                AggregatedItem(id: '1', serverId: 'seerr', rawData: {'Name': id}),
              ],
            ),
        ];

  @override
  Future<void> write(String cacheKey, List<HomeRow> rows) async {}
}

const _seerrRows = [
  HomeViewModel.myRequestsRowId,
  'seerr_recent_requests',
  'seerr_watchlist',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _PluginSync sync;
  late _Seerr seerr;
  late _Cache cache;
  late HomeViewModel vm;
  late UserPreferences prefs;
  late SeerrPreferences seerrPrefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = PreferenceStore();
    await store.init();
    prefs = UserPreferences(store);
    await prefs.setHomeSectionsConfig([
      for (final cfg in HomeSectionConfig.defaults())
        cfg.copyWith(
          enabled:
              cfg.type == HomeSectionType.seerrMyRequests ||
              cfg.type == HomeSectionType.seerrRecentRequests ||
              cfg.type == HomeSectionType.seerrWatchlist,
        ),
    ]);
    await prefs.set(UserPreferences.enableMultiServerLibraries, false);
    await prefs.set(
      UserPreferences.lastExternalRowsRefreshTime,
      DateTime.now().millisecondsSinceEpoch,
    );
    seerrPrefs = SeerrPreferences(store, _Session());
    await seerrPrefs.setEnabled(true);

    sync = _PluginSync();
    seerr = _Seerr();
    cache = _Cache();
    GetIt.instance
      ..registerSingleton<PluginSyncService>(sync)
      ..registerSingleton<SeerrPreferences>(seerrPrefs)
      ..registerLazySingletonAsync<SeerrRepository>(() async => seerr);

    final client = _Client();
    when(() => client.userId).thenReturn('user');
    when(() => client.baseUrl).thenReturn('http://server');
    final mediaBar = _MediaBar();
    when(() => mediaBar.load(force: any(named: 'force')))
        .thenAnswer((_) async {});
    vm = HomeViewModel(
      dataSource: _DataSource(),
      prefs: prefs,
      client: client,
      mediaBarViewModel: mediaBar,
      multiServerRepo: _MultiServer(),
      cacheStore: cache,
    );
    addTearDown(vm.dispose);
  });

  tearDown(() => GetIt.instance.reset());

  List<String> shown() => [
    for (final row in vm.rows)
      if (row.items.isNotEmpty) row.id,
  ];

  test('les demandes et la liste d\'envies restent quand Seerr ne répond pas', () async {
    seerr.down = true;
    await vm.load();
    expect(shown(), unorderedEquals(_seerrRows));

    // Joignable, mais pas encore connecté : pareil.
    seerr
      ..down = false
      ..isAvailable = false;
    await vm.load(preserveExisting: true);
    expect(shown(), unorderedEquals(_seerrRows));
  });

  test('un compte sans accès à Seerr : un seul signalement, qui dit la vraie raison', () {
    fakeAsync((async) {
      seerr
        ..isAvailable = false
        ..serverReportsEnabled = true;
      unawaited(vm.load());
      async.elapse(const Duration(minutes: 13));

      var reports = const <MaTvReport>[];
      unawaited(MaTvReports.instance.pending().then((r) => reports = r));
      async.flushMicrotasks();
      expect(
        reports.single.message,
        'Seerr : ce compte n\'est pas connecté',
      );
    });
  });

  test('elles partent quand Seerr répond qu\'il n\'y a plus rien', () async {
    await vm.load();
    expect(shown(), isEmpty);
  });

  group('Top 10, « Films » et « Séries » dans la même rangée', () {
    setUp(() async {
      cache.empty = true;
      await prefs.setHomeSectionsConfig([
        for (final cfg in HomeSectionConfig.defaults())
          cfg.copyWith(enabled: cfg.type == HomeSectionType.top10Movies),
      ]);
      await seerrPrefs.setTop10YearBest(true);
      await vm.load();
    });

    String? kind() => vm.rows
        .where((row) => row.id == HomeViewModel.top10MoviesRowId)
        .map((row) => row.items.last.type)
        .firstOrNull;

    test('le choix se voit tout de suite, un second appui ne le défait pas', () async {
      expect(kind(), 'Movie');
      var redrawn = 0;
      vm.addListener(() => redrawn++);

      final first = vm.showTop10(series: true);
      expect(vm.top10ShowsSeries, isTrue);
      expect(redrawn, 1);
      final second = vm.showTop10(series: true);

      seerr.series.complete(_top);
      expect(await Future.wait([first, second]), [true, true]);
      expect(vm.top10ShowsSeries, isTrue);
      expect(kind(), 'Series');
    });

    test('des séries arrivées après un retour sur « Films » ne se posent pas', () async {
      final series = vm.showTop10(series: true);
      await vm.showTop10(series: false);
      seerr.series.complete(_top);
      await series;
      expect(vm.top10ShowsSeries, isFalse);
      expect(kind(), 'Movie');
    });

    test('sans réponse, le bouton revient sur « Films »', () async {
      final series = vm.showTop10(series: true);
      await pumpEventQueue();
      seerr.series.completeError(TimeoutException('Seerr'));
      expect(await series, isFalse);
      expect(vm.top10ShowsSeries, isFalse);
      expect(kind(), 'Movie');
    });
  });

  // Connexion lente : l'Accueil se charge avant que le serveur ait dit s'il a
  // Seerr, et avant même que son écran soit là.
  group('tant que le serveur n\'a pas dit s\'il a Seerr', () {
    setUp(() => sync.silent());

    test('ses rangées restent, puis se mettent à jour', () async {
      await vm.load();
      expect(shown(), unorderedEquals(_seerrRows));
      expect(seerr.asked, 0);

      sync.answers(seerr: true);
      await pumpEventQueue();
      expect(seerr.asked, greaterThan(0));
      expect(shown(), isEmpty, reason: 'Seerr n\'a plus rien à montrer');
    });

    test('elles partent s\'il répond qu\'il ne l\'a pas', () async {
      await vm.load();
      sync.answers(seerr: false);
      await pumpEventQueue();
      expect(shown(), isEmpty);
      expect(seerr.asked, 0);
    });

    test('elles arrivent après coup sur un Accueil sans mémoire', () async {
      cache.empty = true;
      await vm.load();
      expect(vm.rows, isEmpty);

      sync.answers(seerr: true);
      await pumpEventQueue();
      expect(seerr.asked, greaterThan(0));
    });
  });
}
