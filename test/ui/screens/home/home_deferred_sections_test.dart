import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/models/home_row.dart';
import 'package:moonfin/data/repositories/multi_server_repository.dart';
import 'package:moonfin/data/services/home_row_cache_store.dart';
import 'package:moonfin/data/services/plugin_sync_service.dart';
import 'package:moonfin/data/services/row_data_source.dart';
import 'package:moonfin/data/services/vjod/ma_tv_reports.dart';
import 'package:moonfin/data/models/media_bar_slide_item.dart';
import 'package:moonfin/data/viewmodels/media_bar_view_model.dart';
import 'package:moonfin/preference/home_section_config.dart';
import 'package:moonfin/preference/preference_constants.dart';
import 'package:moonfin/preference/seerr_preferences.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/screens/home/home_arrange.dart';
import 'package:moonfin/ui/screens/home/home_view_model.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Client extends Mock implements MediaServerClient {}

class _DataSource extends Mock implements RowDataSource {}

class _MediaBar extends Mock implements MediaBarViewModel {
  @override
  List<MediaBarSlideItem> get items => const [];
}

class _MultiServer extends Mock implements MultiServerRepository {}

class _PluginSync extends Mock implements PluginSyncService {}

class _SeerrPrefs extends Mock implements SeerrPreferences {
  @override
  String get vjodTvSourcesJson => '';
}

class _Cache extends Fake implements HomeRowCacheStore {
  _Cache(this.cached);

  final List<HomeRow>? cached;

  @override
  Future<List<HomeRow>?> read(String cacheKey) async => cached;

  @override
  Future<void> write(String cacheKey, List<HomeRow> rows) async => written.add([
    for (final row in rows)
      if (row.items.isNotEmpty) row.id,
  ]);

  /// Les rangées gardées, à chaque écriture.
  final written = <List<String>>[];
}

HomeSectionConfig collection(int n) => HomeSectionConfig.pluginDynamic(
  serverId: 'http://server',
  pluginSection: 'collection',
  pluginAdditionalData: 'c$n',
  pluginDisplayText: 'Collection $n',
  order: n,
);

HomeSectionConfig genre(int order) => HomeSectionConfig.pluginDynamic(
  serverId: 'http://server',
  pluginSection: 'genre',
  pluginAdditionalData: 'Drama',
  pluginDisplayText: 'Drama',
  order: order,
  pluginSource: HomeSectionPluginSource.genres,
);

HomeRow populated(String id) => HomeRow(
  id: id,
  title: id,
  rowType: HomeRowType.pluginDynamic,
  items: [
    AggregatedItem(id: '$id-item', serverId: 'server', rawData: {'Name': id}),
  ],
);

// Issue #1233: a Home of many collections loads the rows near the screen,
// not every row up front, and Seerr signing in doesn't reload all of them.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const sectionCount = 12;
  late UserPreferences prefs;
  late _DataSource source;
  late List<String> loaded;
  late Set<String> silent;
  late Set<String> broken;
  late Map<String, Completer<void>> slow;
  late _Cache cache;
  Completer<void>? gate;

  setUpAll(() => registerFallbackValue(HomeSectionPluginSource.collections));

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    prefs = UserPreferences(store);
    await prefs.setHomeSectionsConfig([
      for (final cfg in HomeSectionConfig.defaults())
        cfg.copyWith(enabled: false),
      for (var n = 0; n < sectionCount; n++) collection(n),
      genre(sectionCount),
    ]);
    await prefs.set(UserPreferences.displayCollectionsRows, true);
    await prefs.set(UserPreferences.displayGenresRows, false);
    await prefs.set(UserPreferences.enableMultiServerLibraries, false);
    await prefs.set(
      UserPreferences.lastExternalRowsRefreshTime,
      DateTime.now().millisecondsSinceEpoch,
    );

    final pluginSync = _PluginSync();
    when(() => pluginSync.seerrAvailable).thenReturn(false);
    when(() => pluginSync.pluginAvailable).thenReturn(false);
    GetIt.instance.registerSingleton<PluginSyncService>(pluginSync);
    GetIt.instance.registerSingleton<SeerrPreferences>(_SeerrPrefs());

    loaded = [];
    silent = {};
    broken = {};
    slow = {};
    gate = null;
    source = _DataSource();
    when(
      () => source.loadDynamicSection(
        rowId: any(named: 'rowId'),
        section: any(named: 'section'),
        title: any(named: 'title'),
        serverId: any(named: 'serverId'),
        additionalData: any(named: 'additionalData'),
        pluginSource: any(named: 'pluginSource'),
        forceRefresh: any(named: 'forceRefresh'),
      ),
    ).thenAnswer((invocation) async {
      final id = invocation.namedArguments[#rowId] as String;
      loaded.add(id);
      await gate?.future;
      await slow[id]?.future;
      if (broken.contains(id)) throw StateError('la source ne répond pas');
      return silent.contains(id)
          ? HomeRow(id: id, title: id, rowType: HomeRowType.pluginDynamic)
          : populated(id);
    });
  });

  tearDown(() => GetIt.instance.reset());

  HomeViewModel model({List<HomeRow>? cached}) {
    final client = _Client();
    when(() => client.userId).thenReturn('user');
    when(() => client.baseUrl).thenReturn('http://server');
    final mediaBar = _MediaBar();
    when(() => mediaBar.load(force: any(named: 'force')))
        .thenAnswer((_) async {});
    final vm = HomeViewModel(
      dataSource: source,
      prefs: prefs,
      client: client,
      mediaBarViewModel: mediaBar,
      multiServerRepo: _MultiServer(),
      cacheStore: cache = _Cache(cached),
    );
    addTearDown(vm.dispose);
    return vm;
  }

  String idOf(int n) => collection(n).stableId;

  test('loads the first sections and leaves the rest for later', () async {
    final vm = model();
    await vm.load();

    expect(loaded, [for (var n = 0; n < 8; n++) idOf(n)]);
    expect(vm.rows, hasLength(sectionCount));
    expect(vm.rows.skip(8).every((row) => row.isLoading), isTrue);
    expect(vm.hasDeferredSections, isTrue);
  });

  test('les rangées à l’écran d’abord, les masquées une fois celles-ci arrivées', () async {
    await prefs.set(UserPreferences.vjodHomeRaised, '${idOf(7)}|${idOf(0)}');
    await prefs.set(UserPreferences.vjodHomeHidden, idOf(0));
    gate = Completer<void>();
    final vm = model();
    final loading = vm.load();
    await pumpEventQueue();
    expect(loaded, [idOf(7), idOf(1), idOf(2)]);

    gate!.complete();
    await loading;
    // Huit rangées se voient : la 7, les 8 à 11 qui la suivent et attendent
    // qu'on défile, puis 1 à 3. Le reste est derrière « Plus d'idées ».
    expect(loaded, [for (final n in [7, 1, 2, 3, 0, 4, 5, 6]) idOf(n)]);
  });

  test('une rangée vide la dernière fois est redemandée à sa place', () async {
    await prefs.set(UserPreferences.vjodHomeHidden, idOf(1));
    final vm = model(cached: [
      for (var n = 0; n < 8; n++)
        if (n != 3) populated(idOf(n)),
    ]);
    await vm.load();
    expect(loaded, [for (final n in [0, 2, 3, 4, 5, 6, 7]) idOf(n)]);
  });

  test('première ouverture : gardée dès que l’écran est plein, jamais avant', () async {
    await prefs.set(UserPreferences.vjodHomeHidden, idOf(0));
    slow = {idOf(0): Completer<void>(), idOf(1): Completer<void>()};
    final vm = model();
    final loading = vm.load();
    await pumpEventQueue();
    // Une rangée arrive par un autre chemin pendant que l'écran se remplit :
    // gardée seule, elle ferait passer les autres pour vides.
    vm.loadSectionsNear(vm.rows.sublist(8, 9));
    await pumpEventQueue();
    expect(loaded, contains(idOf(8)));
    expect(cache.written, isEmpty);

    // La rangée masquée n'a pas répondu : fermer maintenant ne perd rien de
    // ce qui se voyait.
    slow[idOf(1)]!.complete();
    await pumpEventQueue();
    expect(cache.written, [
      [for (var n = 1; n <= 8; n++) idOf(n)],
    ]);

    slow[idOf(0)]!.complete();
    await loading;
    expect(cache.written.last, [for (var n = 0; n <= 8; n++) idOf(n)]);
  });

  test('loads a deferred section once its row comes near', () async {
    final vm = model();
    await vm.load();
    loaded.clear();

    vm.loadSectionsNear(vm.rows.sublist(7, 10));
    vm.loadSectionsNear(vm.rows.sublist(9, 10));
    await pumpEventQueue();

    expect(loaded, [idOf(8), idOf(9)]);
    expect(vm.rows[9].isLoading, isFalse);
    expect(vm.rows[10].isLoading, isTrue);
  });

  test('a deferred section missing from the cache stays on screen', () async {
    final vm = model(cached: [for (var n = 0; n < 8; n++) populated(idOf(n))]);
    await vm.load();

    expect(vm.rows, hasLength(sectionCount));
    expect(vm.rows.last.id, idOf(sectionCount - 1));
  });

  test('a new sections reload loads only what Home has no rows for', () async {
    final vm = model();
    await vm.load();
    loaded.clear();

    await prefs.set(UserPreferences.displayGenresRows, true);
    await vm.refresh(newSectionsOnly: true);

    expect(loaded, [genre(sectionCount).stableId]);
    expect(vm.rows.last.id, genre(sectionCount).stableId);
    expect(vm.rows, hasLength(sectionCount + 1));
  });

  test(
    'a new sections request during a load waits and stays partial',
    () async {
      final vm = model();
      gate = Completer<void>();
      final first = vm.load();
      await pumpEventQueue();
      await prefs.set(UserPreferences.displayGenresRows, true);
      unawaited(vm.refresh(newSectionsOnly: true));
      gate!.complete();
      await first;

      expect(loaded.where((id) => id == idOf(0)), hasLength(1));
      expect(loaded.last, genre(sectionCount).stableId);
    },
  );

  test('a full request during a load wins over a new sections one', () async {
    final vm = model();
    gate = Completer<void>();
    final first = vm.load();
    await pumpEventQueue();
    unawaited(vm.refresh(newSectionsOnly: true));
    unawaited(vm.refresh());
    gate!.complete();
    await first;

    expect(loaded.where((id) => id == idOf(0)), hasLength(2));
  });

  group('à l\'ouverture de l\'écran', () {
    Future<HomeViewModel> prewarmed({List<HomeRow>? cached}) async {
      final vm = model(cached: cached)..prewarm();
      while (vm.isLoading) {
        await pumpEventQueue();
      }
      loaded.clear();
      return vm;
    }

    test('chaque rangée n\'est demandée qu\'une fois, même si un rechargement attendait', () async {
      final vm = model();
      await vm.loadForScreen(asked: (newSectionsOnly: false));
      expect(loaded, [for (var n = 0; n < 8; n++) idOf(n)]);

      // Au retour par un onglet, dans le navigateur.
      loaded.clear();
      await vm.loadForScreen(asked: (newSectionsOnly: false));
      expect(loaded, [for (var n = 0; n < 8; n++) idOf(n)]);
    });

    test('un Accueil préparé pendant l\'intro n\'est pas redemandé', () async {
      final vm = await prewarmed();
      await vm.loadForScreen();
      expect(loaded, isEmpty);
    });

    test('Seerr connecté pendant l\'intro : seules les rangées qui n\'ont rien donné sont redemandées', () async {
      silent = {idOf(2)};
      final vm = await prewarmed(
        cached: [for (var n = 0; n < sectionCount; n++) populated(idOf(n))],
      );
      silent = {};
      await vm.loadForScreen(asked: (newSectionsOnly: true));
      expect(loaded, [idOf(2)]);
    });
  });

  test('trente secondes après, seules les rangées revenues vides sont redemandées', () {
    fakeAsync((async) {
      // La cinquième n'a encore jamais rien montré.
      silent.add(idOf(4));
      final vm = model();
      unawaited(vm.load());
      async.flushMicrotasks();
      expect(loaded, hasLength(8));

      silent.add(idOf(2));
      unawaited(vm.refresh());
      async.flushMicrotasks();
      List<String> filled() => [
        for (final row in vm.rows)
          if (row.items.isNotEmpty) row.id,
      ];
      expect(filled(), contains(idOf(2)), reason: 'elle reste affichée');
      expect(filled(), isNot(contains(idOf(4))));

      loaded.clear();
      silent.clear();
      async.elapse(const Duration(seconds: 31));
      expect(loaded, [idOf(2), idOf(4)]);
      expect(filled(), [for (var n = 0; n < 8; n++) idOf(n)]);
    });
  });

  test('une rangée vide dès la première ouverture est redemandée, une seule fois', () {
    fakeAsync((async) {
      silent.add(idOf(4));
      final vm = model();
      unawaited(vm.load());
      async.flushMicrotasks();

      loaded.clear();
      async.elapse(const Duration(seconds: 31));
      expect(loaded, [idOf(4)]);

      // Elle n'a peut-être rien à montrer.
      async.elapse(const Duration(hours: 1));
      expect(loaded, [idOf(4)]);
    });
  });

  test('une rangée en panne est redemandée de moins en moins souvent, puis elle le dit', () {
    fakeAsync((async) {
      broken.add(idOf(2));
      final vm = model(
        cached: [for (var n = 0; n < 8; n++) populated(idOf(n))],
      );
      HomeRow row() => vm.rows.firstWhere((r) => r.id == idOf(2));
      List<MaTvReport> reports() {
        var found = const <MaTvReport>[];
        unawaited(MaTvReports.instance.pending().then((r) => found = r));
        async.flushMicrotasks();
        return found;
      }

      unawaited(vm.load());
      async.flushMicrotasks();
      loaded.clear();

      async.elapse(const Duration(seconds: 31));
      expect(loaded, [idOf(2)]);
      async.elapse(const Duration(minutes: 2));
      expect(loaded, hasLength(2));
      expect(vm.isOutdated(row()), isFalse);
      expect(reports(), isEmpty);

      async.elapse(const Duration(minutes: 10));
      expect(loaded, hasLength(3));
      expect(row().items, isNotEmpty, reason: 'ses titres restent');
      expect(vm.isOutdated(row()), isTrue);
      expect(reports().single.where, 'accueil');

      broken.clear();
      async.elapse(const Duration(minutes: 10));
      expect(vm.isOutdated(row()), isFalse);
      async.elapse(const Duration(hours: 1));
      expect(loaded, hasLength(4));

      // Une autre rate une fois avant la veille, et une fois au réveil :
      // personne ne sait depuis quand elle est en panne. Même essai que le
      // reste, les signalements ne passent pas d'une fausse horloge à l'autre.
      expect(reports(), hasLength(1));
      HomeRow other() => vm.rows.firstWhere((r) => r.id == idOf(5));
      final owed = <void Function()>[];
      vm.whenSeen = owed.add;
      broken.add(idOf(5));
      unawaited(vm.refresh());
      async.flushMicrotasks();
      vm.appHidden();
      async.elapse(const Duration(hours: 3));
      vm.appShown();
      unawaited(vm.refresh());
      async.flushMicrotasks();
      expect(vm.isOutdated(other()), isTrue, reason: 'elle date d\'avant');
      expect(reports(), hasLength(1));

      // Pareil quand un film couvre l'Accueil.
      async.elapse(const Duration(hours: 3));
      owed.last();
      async.flushMicrotasks();
      expect(reports(), hasLength(1));

      // Toujours en panne, l'Accueil resté à l'écran.
      vm.whenSeen = null;
      async.elapse(const Duration(minutes: 13));
      expect(reports(), hasLength(2));
      expect(reports().last.message, contains('plus de 10 min'));
    });
  });

  test('une rangée gardée malgré des réponses vides dit qu\'elle n\'est pas à jour', () {
    fakeAsync((async) {
      silent = {idOf(2), idOf(4)};
      final vm = model(
        cached: [
          for (var n = 0; n < 8; n++)
            if (n != 4) populated(idOf(n)),
        ],
      );
      HomeRow row() => vm.rows.firstWhere((r) => r.id == idOf(2));

      unawaited(vm.load());
      async.elapse(const Duration(minutes: 3));
      expect(row().items, isNotEmpty);
      expect(vm.isOutdated(row()), isFalse);

      async.elapse(const Duration(minutes: 10));
      expect(vm.isOutdated(row()), isTrue);
      expect(
        [for (final r in vm.rows) if (vm.isOutdated(r)) r.id],
        [idOf(2)],
        reason: 'une rangée qui n\'a rien à montrer ne dit rien',
      );

      silent.clear();
      async.elapse(const Duration(minutes: 10));
      expect(vm.isOutdated(row()), isFalse);
    });
  });

  test('rien n\'est redemandé tant que l\'Accueil est caché', () {
    fakeAsync((async) {
      broken.add(idOf(2));
      final vm = model();
      final owed = <void Function()>[];
      vm.whenSeen = owed.add;
      unawaited(vm.load());
      async.flushMicrotasks();
      loaded.clear();

      async.elapse(const Duration(hours: 1));
      expect(loaded, isEmpty);
      owed.single();
      async.flushMicrotasks();
      expect(loaded, [idOf(2)]);
    });
  });

  test('mode enfant allumé pendant un chargement : les rangées partent tout de suite', () async {
    final vm = model();
    await vm.load();
    List<String> filled() => [
      for (final row in vm.rows)
        if (row.items.isNotEmpty) row.id,
    ];
    expect(filled(), isNotEmpty);

    gate = Completer<void>();
    unawaited(vm.refresh());
    await pumpEventQueue();
    await prefs.set(UserPreferences.kidsModeEnabled, true);
    unawaited(vm.refresh(preserveExisting: false));
    expect(filled(), isEmpty);

    gate!.complete();
    while (vm.isLoading) {
      await pumpEventQueue();
    }
    expect(filled(), isEmpty);
  });

  group('les rangées que personne ne voit', () {
    /// Dix rangées, puis deux sections d'origine : l'Accueil n'en montre que
    /// huit, le reste attend derrière « Plus d'idées ».
    setUp(() async {
      await prefs.setHomeSectionsConfig([
        for (final cfg in HomeSectionConfig.defaults())
          cfg.type == HomeSectionType.playlists
              ? cfg.copyWith(enabled: true, order: 50)
              : cfg.copyWith(enabled: false),
        const HomeSectionConfig(type: HomeSectionType.audioAlbums, order: 51),
        for (var n = 0; n < 10; n++) collection(n),
      ]);
      await prefs.set(UserPreferences.displayPlaylistsRows, true);
      await prefs.set(UserPreferences.displayAudioRows, true);
      Future<HomeRow> answer(String id, HomeRowType type) async {
        loaded.add(id);
        return HomeRow(
          id: id,
          title: id,
          rowType: type,
          items: [
            AggregatedItem(id: 'neuf', serverId: 'server', rawData: {'Name': id}),
          ],
        );
      }

      when(
        () => source.loadPlaylists(
          any(),
          sortBy: any(named: 'sortBy'),
          sortOrder: any(named: 'sortOrder'),
        ),
      ).thenAnswer((_) => answer('playlists', HomeRowType.playlists));
      when(
        () => source.loadAudioAlbums(
          any(),
          sortBy: any(named: 'sortBy'),
          sortOrder: any(named: 'sortOrder'),
        ),
      ).thenAnswer((_) => answer('audioAlbums', HomeRowType.audioAlbums));
    });

    HomeRow old(String id, HomeRowType type) => HomeRow(
      id: id,
      title: id,
      rowType: type,
      items: [
        AggregatedItem(id: 'ancien', serverId: 'server', rawData: {'Name': id}),
      ],
    );

    /// L'Accueil tel qu'il était la dernière fois.
    List<HomeRow> lastTime() => [
      for (var n = 0; n < 10; n++) populated(idOf(n)),
      old('playlists', HomeRowType.playlists),
      old('audioAlbums', HomeRowType.audioAlbums),
    ];

    String itemOf(HomeViewModel vm, String id) =>
        vm.rows.singleWhere((row) => row.id == id).items.single.id;

    test('derrière « Plus d\'idées », elles attendent d\'approcher de l\'écran', () async {
      final vm = model(cached: lastTime());
      await vm.load();

      expect(loaded, [for (var n = 0; n < 8; n++) idOf(n)]);
      // Rien ne change pour la personne : ni le compte, ni les rangées.
      expect(vm.homeRows, hasLength(homeIdeasShown + 1));
      expect(
        vm.homeRows.last.items.first.rawData['VjodWhy'],
        '4 rangées de plus',
      );
      expect(itemOf(vm, 'playlists'), 'ancien');

      vm.loadSectionsNear(vm.homeRows);
      await pumpEventQueue();
      expect(loaded, isNot(contains('playlists')));

      vm.showAllIdeas();
      vm.loadSectionsNear(vm.homeRows);
      await pumpEventQueue();
      expect(loaded, containsAll(['playlists', 'audioAlbums']));
      expect(itemOf(vm, 'playlists'), 'neuf');
    });

    test('une rangée masquée n\'est demandée que si la personne la rend', () async {
      await prefs.set(UserPreferences.vjodHomeHidden, '${idOf(0)}|playlists');
      final vm = model(
        cached: [populated(idOf(0)), old('playlists', HomeRowType.playlists)],
      );
      await vm.load();
      expect(loaded, isNot(contains(idOf(0))));
      expect(loaded, isNot(contains('playlists')));

      await vm.showHomeRow('playlists');
      vm.showAllIdeas();
      vm.loadSectionsNear(vm.homeRows);
      await pumpEventQueue();
      expect(itemOf(vm, 'playlists'), 'neuf');
      expect(loaded, isNot(contains(idOf(0))));
    });

    test('déplacer une rangée ne fait pas oublier la place d\'une absente', () async {
      // Aucun match en ce moment : « Sport en direct », mise en tête, manque.
      await prefs.set(
        UserPreferences.vjodHomeRaised,
        ['vjod_sport_live', for (var n = 0; n < 10; n++) idOf(n)].join('|'),
      );
      final vm = model(cached: lastTime());
      await vm.load();

      await vm.moveHomeRow(idOf(2), -1);
      expect(
        prefs.get(UserPreferences.vjodHomeRaised).split('|').take(4),
        ['vjod_sport_live', idOf(0), idOf(2), idOf(1)],
      );
    });

    test('sans rien en mémoire, elles se chargent toutes', () async {
      await prefs.set(UserPreferences.vjodHomeHidden, 'playlists');
      final vm = model();
      await vm.load();

      expect(loaded, containsAll([idOf(0), 'playlists', 'audioAlbums']));
    });

    test('un changement de réglage redemande tout, un simple retour non', () async {
      final vm = model();
      await vm.load();

      loaded.clear();
      await vm.refresh(lazily: true);
      expect(loaded, contains(idOf(0)));
      expect(loaded, isNot(contains('playlists')));

      loaded.clear();
      await vm.refresh();
      expect(loaded, containsAll([idOf(0), 'playlists', 'audioAlbums']));
    });
  });

  test('the parsed layout follows the saved one and stays read only', () async {
    expect(() => prefs.homeSectionsConfig.clear(), throwsUnsupportedError);

    await prefs.setHomeSectionsConfig([collection(0)]);
    expect(
      prefs.homeSectionsConfig
          .where((c) => c.isPluginDynamic)
          .map((c) => c.stableId),
      [idOf(0)],
    );
  });
}
