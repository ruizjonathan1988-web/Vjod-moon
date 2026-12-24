import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:moonfin/data/models/aggregated_library.dart';
import 'package:moonfin/data/repositories/user_views_repository.dart';
import 'package:moonfin/data/services/plugin_sync_service.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/sport_preferences.dart';
import 'package:moonfin/ui/navigation/destinations.dart';
import 'package:moonfin/ui/widgets/top_toolbar.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_phone_tabs.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_widgets.dart';
import 'package:moonfin/util/game_library.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../bottom_nav/bottom_nav_fakes.dart';

VjodNavItem _t(String l) => VjodNavItem(label: l, onTap: () {});

/// Les bibliothèques, rendues seulement quand le test le décide.
class _LateViews extends ChangeNotifier implements UserViewsRepository {
  /// Créée au premier appel, donc dans le test : créée dans `setUp`, elle ne
  /// répondrait qu'une fois le test fini.
  late final answer = Completer<List<AggregatedLibrary>>();

  @override
  Future<List<AggregatedLibrary>> getUserViews() => answer.future;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Le module du serveur : Seerr joignable ou pas encore.
class _Plugin extends ChangeNotifier implements PluginSyncService {
  bool seerr = true;

  @override
  bool get seerrAvailable => seerr;

  void answers() {
    seerr = true;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Sport extends Fake implements SportPreferences {
  @override
  bool get isConfigured => true;
}

const _libraries = [
  AggregatedLibrary(id: 'f1', name: 'Films', collectionType: 'movies', serverId: 's'),
  AggregatedLibrary(id: 's1', name: 'Séries', collectionType: 'tvshows', serverId: 's'),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('la barre du bas du téléphone', () {
    late _LateViews views;
    late _Plugin plugin;

    setUp(() async {
      await setUpBottomNav();
      ThemeRegistry.setActiveById(ThemeRegistry.vjodId);
      views = _LateViews();
      plugin = _Plugin();
      final getIt = GetIt.instance;
      getIt.unregister<UserViewsRepository>();
      getIt.registerSingleton<UserViewsRepository>(views);
      getIt.unregister<PluginSyncService>();
      getIt.registerSingleton<PluginSyncService>(plugin);
      getIt.unregister<GameLibraryRegistry>();
      getIt.registerSingleton<GameLibraryRegistry>(
        GameLibraryRegistry()..seed(const []),
      );
      getIt.registerSingleton<SportPreferences>(_Sport());
    });

    tearDown(() async {
      TopToolbar.vjodBottomTabs.value = const [];
      await tearDownBottomNav();
    });

    Future<void> open(WidgetTester tester) async {
      usePhoneView(tester);
      final router = GoRouter(
        initialLocation: Destinations.home,
        routes: [
          GoRoute(
            path: Destinations.home,
            builder: (_, _) => const Scaffold(
              body: TopToolbar(activeRoute: Destinations.home),
            ),
          ),
          GoRoute(
            path: Destinations.catalogue,
            builder: (_, state) => Scaffold(body: Text('${state.uri}')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        MaterialApp.router(
          locale: const Locale('fr'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          routerConfig: router,
        ),
      );
      await tester.pump(const Duration(seconds: 1));
    }

    VjodNavItem tab(IconData icon) =>
        TopToolbar.vjodBottomTabs.value.firstWhere((t) => t.icon == icon);

    for (final (name, icon, id) in [
      ('Films', Icons.movie_outlined, 'f1'),
      ('Séries', Icons.tv_rounded, 's1'),
    ]) {
      testWidgets('$name : une bibliothèque arrivée après la barre est ouverte', (tester) async {
        await open(tester);
        expect(tab(Icons.more_horiz_rounded).label, 'Plus');
        var redrawn = 0;
        void count() => redrawn++;
        TopToolbar.vjodBottomTabs.addListener(count);
        addTearDown(() => TopToolbar.vjodBottomTabs.removeListener(count));

        views.answer.complete(_libraries);
        await tester.pump(const Duration(seconds: 1));
        expect(redrawn, 0, reason: 'rien n’a changé à l’œil : la barre ne se redessine pas');

        tab(icon).onTap();
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        final page = tester.widget<Text>(find.textContaining(Destinations.catalogue)).data!;
        expect(Uri.parse(page).queryParameters['library'], contains(id));
      });
    }

    testWidgets('« Plus » montre un onglet arrivé après lui', (tester) async {
      plugin.seerr = false;
      await open(tester);
      views.answer.complete(_libraries);
      await tester.pump(const Duration(seconds: 1));
      expect(tab(Icons.more_horiz_rounded).label, 'Plus');

      plugin.answers();
      await tester.pump(const Duration(seconds: 1));
      tab(Icons.more_horiz_rounded).onTap();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Sport'), findsOneWidget);
      expect(find.text('Explorer'), findsOneWidget);
    });
  });

  const main = {'Accueil', 'Films', 'Séries', 'Direct'};

  test('quatre onglets dans la barre, le reste dans Plus', () {
    final r = splitPhoneTabs(
      [for (final l in ['Accueil', 'Films', 'Séries', 'Direct', 'Jeux', 'Sport', 'Explorer', 'Bientôt', 'En route']) _t(l)],
      main: main,
    );
    expect(r.bar.map((t) => t.label), ['Accueil', 'Films', 'Séries', 'Direct']);
    expect(r.more.map((t) => t.label), ['Jeux', 'Sport', 'Explorer', 'Bientôt', 'En route']);
  });

  test('un seul onglet en trop reste dans la barre', () {
    final r = splitPhoneTabs([_t('Accueil'), _t('Films'), _t('Sport')], main: main);
    expect(r.bar.map((t) => t.label), ['Accueil', 'Films', 'Sport']);
    expect(r.more, isEmpty);
  });

  test('les onglets écartés ne sont nulle part', () {
    final r = splitPhoneTabs([_t('Accueil'), _t('Replay'), _t('Sport'), _t('Jeux')], main: main, dropped: {'Replay'});
    expect(r.bar.map((t) => t.label), ['Accueil']);
    expect(r.more.map((t) => t.label), ['Sport', 'Jeux']);
  });
}
