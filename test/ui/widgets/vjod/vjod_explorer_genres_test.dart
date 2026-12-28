import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/data/models/aggregated_library.dart';
import 'package:moonfin/data/repositories/seerr_repository.dart';
import 'package:moonfin/data/repositories/user_views_repository.dart';
import 'package:moonfin/data/services/background_service.dart';
import 'package:moonfin/data/services/plugin_sync_service.dart';
import 'package:moonfin/data/services/seerr/seerr_api_models.dart';
import 'package:moonfin/data/services/vjod/vjod_collection_service.dart';
import 'package:moonfin/data/services/vjod/vjod_collections.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/preference_constants.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/navigation/destinations.dart';
import 'package:moonfin/ui/navigation/tab_scroll_memory.dart';
import 'package:moonfin/ui/screens/browse/all_genres_screen.dart';
import 'package:moonfin/ui/screens/vjod/explorer_screen.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_rayon_tile.dart';
import 'package:moonfin/util/game_library.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../bottom_nav/bottom_nav_fakes.dart';

/// Chaque collection : [pages] pages, dont [ready] titres prêts par page.
class _Seerr extends Fake implements SeerrRepository {
  _Seerr({this.ready = 3, this.pages = 5, this.down = false, this.missed = 0});

  /// Les premières demandes qui échouent.
  int missed;
  final int ready;
  final int pages;
  final bool down;

  @override
  Future<void> ensureInitialized({bool force = false}) async {}

  @override
  dynamic noSuchMethod(Invocation call) {
    if (call.memberName != #discoverMovies && call.memberName != #discoverTv) {
      return super.noSuchMethod(call);
    }
    if (down || missed-- > 0) return Future<SeerrDiscoverPage>.error(StateError('coupure'));
    final page = call.namedArguments[#page] as int;
    return Future.value(
      SeerrDiscoverPage(
        page: page,
        totalPages: pages,
        results: [
          for (var i = 0; i < 20; i++)
            SeerrDiscoverItem(
              id: page * 100 + i,
              title: 'Film $page-$i',
              mediaInfo: i < ready ? const SeerrMediaInfo(status: 5) : null,
            ),
        ],
      ),
    );
  }
}

class _Views extends ChangeNotifier implements UserViewsRepository {
  _Views(this.libraries);
  final List<AggregatedLibrary>? libraries;

  @override
  Future<List<AggregatedLibrary>> getUserViews() async =>
      libraries ?? (throw StateError('coupure'));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Plugin extends ChangeNotifier implements PluginSyncService {
  @override
  bool get seerrAvailable => true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Client extends Mock implements MediaServerClient {}

class _Items extends Mock implements ItemsApi {}

class _Images extends Mock implements ImageApi {}

AggregatedLibrary _lib(String id, String type, String name) =>
    AggregatedLibrary(id: id, name: name, collectionType: type, serverId: 'srv');

void main() {
  setUp(VjodCollectionService.clearCache);

  group('le nombre de titres prêts', () {
    final popcorn = vjodCollections.firstWhere((c) => c.id == 'popcorn');

    test('compte les deux premières pages et dit s’il y en a d’autres', () async {
      expect(
        await VjodCollectionService.readyCount(_Seerr(), popcorn),
        (ready: 6, more: true),
      );
      VjodCollectionService.clearCache();
      expect(
        await VjodCollectionService.readyCount(_Seerr(pages: 1), popcorn),
        (ready: 3, more: false),
      );
    });

    test('une panne n’est jamais prise pour zéro', () async {
      await expectLater(
        VjodCollectionService.readyCount(_Seerr(down: true), popcorn),
        throwsStateError,
      );
    });
  });

  Future<List<String>> explorer(
    WidgetTester tester, {
    required SeerrRepository seerr,
    List<AggregatedLibrary>? libraries = const [],
    String profile = 'jon',
  }) async {
    final client = _Client();
    when(() => client.baseUrl).thenReturn('http://maison');
    when(() => client.userId).thenReturn(profile);
    final (:prefs, playback: _) = await setUpBottomNav();
    await prefs.set(UserPreferences.navbarPosition, NavbarPosition.left);
    final di = GetIt.instance;
    await di.unregister<UserViewsRepository>();
    await di.unregister<PluginSyncService>();
    await di.unregister<GameLibraryRegistry>();
    di
      ..registerSingleton<GameLibraryRegistry>(GameLibraryRegistry()..seed(const []))
      ..registerSingleton<MediaServerClient>(client)
      ..registerSingleton<UserViewsRepository>(_Views(libraries))
      ..registerSingleton<PluginSyncService>(_Plugin())
      ..registerLazySingletonAsync<SeerrRepository>(() async => seerr);
    ThemeRegistry.setActiveById(ThemeRegistry.vjodId);
    PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
    PlatformDetection.setTvMode(true);
    TabScrollMemory.clear();
    addTearDown(() async {
      PlatformDetection.setTvMode(false);
      TabScrollMemory.clear();
      await tearDownBottomNav();
    });
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final opened = <String>[];
    final router = GoRouter(
      initialLocation: Destinations.explorer,
      errorBuilder: (_, state) {
        opened.add('${state.uri}');
        return const SizedBox();
      },
      routes: [
        GoRoute(path: Destinations.explorer, builder: (_, _) => const ExplorerScreen()),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(
      locale: const Locale('fr'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      routerConfig: router,
    ));
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    return opened;
  }

  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  }

  VjodRayonTile tile(WidgetTester tester, String title) => tester.widget(
    find.byWidgetPredicate((w) => w is VjodRayonTile && w.title == title),
  );

  testWidgets('une ambiance dit combien de ses titres sont prêts', (tester) async {
    await explorer(tester, seerr: _Seerr());
    // Celle du moment peut être en grand : au moins une autre reste visible.
    final counted = tester
        .widgetList<VjodRayonTile>(find.byType(VjodRayonTile))
        .where((t) => t.ready != null)
        .toList();
    expect(counted, isNotEmpty);
    expect(counted.first.ready, '6+');
    expect(counted.first.readyLabel, 'au moins 6 titres prêts');
    expect(tile(tester, 'Bientôt').ready, isNull);
    await leave(tester);
  });

  testWidgets('sans réponse, ou sans rien de prêt, aucun nombre', (tester) async {
    for (final seerr in [_Seerr(down: true), _Seerr(ready: 0)]) {
      VjodCollectionService.clearCache();
      await explorer(tester, seerr: seerr);
      expect(
        tester
            .widgetList<VjodRayonTile>(find.byType(VjodRayonTile))
            .where((t) => t.ready != null),
        isEmpty,
      );
      await leave(tester);
      await tearDownBottomNav();
    }
  });

  testWidgets('une ambiance ratée n’efface pas le compte des autres', (tester) async {
    await explorer(tester, seerr: _Seerr(missed: 1));
    expect(
      tester
          .widgetList<VjodRayonTile>(find.byType(VjodRayonTile))
          .where((t) => t.ready != null),
      isNotEmpty,
    );
    await leave(tester);
  });

  testWidgets('un autre profil ne voit pas la musique du précédent', (tester) async {
    await explorer(tester, seerr: _Seerr(), libraries: [_lib('m', 'music', 'Musique')]);
    expect(find.text('Livres, BD et musique'), findsOneWidget);
    await leave(tester);
    await tearDownBottomNav();
    await explorer(tester, seerr: _Seerr(), libraries: null, profile: 'enfant');
    expect(find.text('Livres, BD et musique'), findsNothing);
    await leave(tester);
  });

  testWidgets('sans livre ni musique, pas de tuile qui ne mène à rien', (tester) async {
    await explorer(tester, seerr: _Seerr(), libraries: [_lib('f', 'movies', 'Films')]);
    expect(find.text('Livres, BD et musique'), findsNothing);
    expect(find.text('Tous les genres'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('une seule bibliothèque de musique s’ouvre tout de suite', (tester) async {
    final opened = await explorer(
      tester,
      seerr: _Seerr(),
      libraries: [_lib('m', 'music', 'Musique')],
    );
    await tester.tap(find.text('Livres, BD et musique'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(opened, contains(Destinations.musicLibrary('m')));
    await leave(tester);
  });

  testWidgets('avec livres et musique on choisit, et les genres restent là', (tester) async {
    final opened = await explorer(
      tester,
      seerr: _Seerr(),
      libraries: [_lib('b', 'books', 'BD'), _lib('m', 'music', 'Albums')],
    );
    await tester.tap(find.text('Livres, BD et musique'));
    await tester.pumpAndSettle();
    expect(find.text('Albums'), findsOneWidget);
    await tester.tap(find.text('BD'));
    await tester.pumpAndSettle();
    expect(opened, contains(Destinations.bookLibrary('b', collectionType: 'books')));
    await leave(tester);
    await tearDownBottomNav();

    await explorer(
      tester,
      seerr: _Seerr(),
      libraries: [_lib('b', 'books', 'BD')],
    );
    final themes = find.byKey(const PageStorageKey('explorer-themes'));
    await tester.scrollUntilVisible(
      themes,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.scrollUntilVisible(
      find.text('Tous les genres'),
      300,
      scrollable: find.descendant(of: themes, matching: find.byType(Scrollable)),
      maxScrolls: 60,
    );
    expect(find.text('Tous les genres'), findsOneWidget);
    await leave(tester);
  });

  group('les genres', () {
    late _Items items;
    late List<String> opened;
    late bool down;

    Future<void> genres(WidgetTester tester, {Size size = const Size(1280, 720)}) async {
      await GetIt.instance.reset();
      ThemeRegistry.setActiveById(ThemeRegistry.vjodId);
      addTearDown(() {
        ThemeRegistry.setActiveById(ThemeRegistry.moonfinId);
        return GetIt.instance.reset();
      });
      SharedPreferences.setMockInitialValues({});
      final store = PreferenceStore();
      await store.init();
      final client = _Client();
      items = _Items();
      opened = [];
      when(() => client.itemsApi).thenReturn(items);
      when(() => client.imageApi).thenReturn(_Images());
      when(
        () => items.getGenres(
          sortBy: any(named: 'sortBy'),
          sortOrder: any(named: 'sortOrder'),
          recursive: any(named: 'recursive'),
          startIndex: any(named: 'startIndex'),
          limit: any(named: 'limit'),
          fields: any(named: 'fields'),
          includeItemTypes: any(named: 'includeItemTypes'),
        ),
      ).thenAnswer((call) async {
        if (down) throw StateError('coupure');
        final types = call.namedArguments[#includeItemTypes] as List<String>;
        return {
          'Items': [
            if (types.contains('Movie'))
              {'Id': 'a', 'Name': 'Action', 'MovieCount': 4, 'SeriesCount': 2},
            if (types.contains('Series'))
              {'Id': 'd', 'Name': 'Drama', 'MovieCount': 0, 'SeriesCount': 5},
          ],
        };
      });
      GetIt.instance
        ..registerSingleton<UserPreferences>(UserPreferences(store))
        ..registerSingleton<BackgroundService>(BackgroundService())
        ..registerSingleton<MediaServerClient>(client);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final router = GoRouter(
        errorBuilder: (_, state) {
          opened.add('${state.uri}');
          return const SizedBox();
        },
        routes: [GoRoute(path: '/', builder: (_, _) => const AllGenresScreen())],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(
        locale: const Locale('fr'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: router,
      ));
      await tester.pumpAndSettle();
    }

    setUp(() => down = false);

    testWidgets('« Séries » ne garde que leurs genres, et le genre s’ouvre dessus', (tester) async {
      await genres(tester);
      expect(find.text('Action'), findsOneWidget);
      expect(find.text('Drame'), findsOneWidget);
      expect(find.text('6 titres'), findsOneWidget);

      await tester.tap(find.text('Films'));
      await tester.pumpAndSettle();
      expect(find.text('Drame'), findsNothing);
      expect(find.text('4 titres'), findsOneWidget);

      await tester.tap(find.text('Séries'));
      await tester.pumpAndSettle();
      expect(find.text('Action'), findsNothing);
      await tester.tap(find.text('Drame'));
      await tester.pumpAndSettle();
      expect(opened.last, contains('includeType=Series'));
    });

    testWidgets('sur « Tout », un genre s’ouvre avec films et séries', (tester) async {
      await genres(tester, size: const Size(384, 800));
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Action'));
      await tester.pumpAndSettle();
      expect(opened.last, isNot(contains('includeType')));
    });

    testWidgets('une panne est dite, et « Réessayer » recharge', (tester) async {
      down = true;
      await genres(tester);
      expect(find.text('Le serveur n’a pas donné la liste des genres.'), findsOneWidget);
      down = false;
      await tester.tap(find.text('Réessayer'));
      await tester.pumpAndSettle();
      expect(find.text('Action'), findsOneWidget);
    });

    testWidgets('à la télécommande, « Réessayer » mène au premier genre', (tester) async {
      PlatformDetection.setTvMode(true);
      addTearDown(() => PlatformDetection.setTvMode(false));
      down = true;
      await genres(tester);
      down = false;
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.text('Action'), findsOneWidget);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'firstGenre');
    });
  });
}
