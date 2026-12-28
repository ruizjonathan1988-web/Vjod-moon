// « Toute ma bibliothèque » : la page prend le style des onglets Films et
// Séries, sans les collections du serveur.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moonfin/data/repositories/mdblist_repository.dart';
import 'package:moonfin/data/services/background_service.dart';
import 'package:moonfin/data/services/media_server_client_factory.dart';
import 'package:moonfin/data/services/vjod/vjod_snapshots.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/navigation/route_lifecycle_observer.dart';
import 'package:moonfin/ui/screens/browse/library_browse_screen.dart';
import 'package:moonfin/ui/screens/browse/vjod_library_page.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_shelf.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:server_core/server_core.dart';


import '../../widgets/bottom_nav/bottom_nav_fakes.dart';

typedef _Ask = ({List<String>? types, bool? collapse, String? sort, String? order});

class _Items extends Fake implements ItemsApi {
  String type = 'movies';
  final asked = <_Ask>[];
  bool down = false;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final a = invocation.namedArguments;
    if (down) return Future<Map<String, dynamic>>.error(StateError('coupure'));
    if (invocation.memberName == #getItem) {
      return Future<Map<String, dynamic>>.value({'Name': type == 'movies' ? 'Films' : 'Séries', 'CollectionType': type});
    }
    if (invocation.memberName == #getItems) {
      asked.add((
        types: a[#includeItemTypes] as List<String>?,
        collapse: a[#collapseBoxSetItems] as bool?,
        sort: a[#sortBy] as String?,
        order: a[#sortOrder] as String?,
      ));
      return Future<Map<String, dynamic>>.value({
        'TotalRecordCount': 12,
        'Items': [
          for (var i = 1; i <= 12; i++)
            {
              'Id': 't$i',
              'Name': 'Titre $i',
              'Type': type == 'movies' ? 'Movie' : 'Series',
              'ProductionYear': 2000 + i,
              'CommunityRating': 7.5,
              'UserData': {'Played': i == 2},
            },
        ],
      });
    }
    return super.noSuchMethod(invocation);
  }
}

class _Images extends Fake implements ImageApi {}

class _Client extends Fake implements MediaServerClient {
  @override
  final _Items itemsApi = _Items();
  @override
  final ImageApi imageApi = _Images();
  @override
  ServerType serverType = ServerType.jellyfin;
  @override
  String get baseUrl => 'http://server';
  @override
  String? get userId => 'user';
}

class _Factory extends Fake implements MediaServerClientFactory {
  final MediaServerClient client;
  _Factory(this.client);
  @override
  MediaServerClient clientForServerOrActive(String? serverId) => client;
}

class _Background extends Fake implements BackgroundService {
  @override
  Stream<String?> get backgroundStream => const Stream.empty();
  @override
  String? get currentUrl => null;
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _MdbList extends Fake implements MdbListRepository {}

void main() {
  late _Client client;
  late Directory saved;

  setUp(() async {
    await setUpBottomNav();
    ThemeRegistry.setActiveById(ThemeRegistry.vjodId);
    client = _Client();
    GetIt.instance.allowReassignment = true;
    GetIt.instance
      ..registerSingleton<MediaServerClient>(client)
      ..registerSingleton<MediaServerClientFactory>(_Factory(client))
      ..registerSingleton<BackgroundService>(_Background())
      ..registerSingleton<MdbListRepository>(_MdbList());
    saved = Directory.systemTemp.createTempSync('vjod_page');
    VjodSnapshots.directoryForTests = saved;
  });

  tearDown(() async {
    PlatformDetection.setTvMode(false);
    VjodSnapshots.directoryForTests = null;
    await tearDownBottomNav();
    GetIt.instance.allowReassignment = false;
    ThemeRegistry.setActiveById('moonfin');
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> open(WidgetTester tester, Size size, {double text = 1, String language = 'fr'}) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      locale: Locale(language),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      navigatorObservers: [routeLifecycleObserver],
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(text)),
        child: child!,
      ),
      home: LibraryBrowseScreen(libraryId: 'films', collectionType: client.itemsApi.type),
    ));
    await settle(tester);
  }

  void check(String name, Future<void> Function(WidgetTester) body) => testWidgets(
    name,
    (tester) => http.runWithClient(
      () async {
        await body(tester);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 2));
      },
      () => MockClient((_) async => http.Response('{}', 500)),
    ),
  );

  for (final type in ['movies', 'tvshows']) {
    check('$type : jamais de collections, même si le réglage les demande', (tester) async {
      client.itemsApi.type = type;
      await GetIt.instance<UserPreferences>().set(UserPreferences.groupItemsIntoCollections, true);
      await open(tester, const Size(700, 900));
      expect(client.itemsApi.asked.last.types, [type == 'movies' ? 'Movie' : 'Series']);
      expect(client.itemsApi.asked.last.collapse, isFalse);
      expect(find.byType(type == 'movies' ? VjodFilmFrame : VjodShelfPoster), findsWidgets);
      expect(find.textContaining('un geste'), findsNothing);
      expect(find.text(type == 'movies' ? '12 films' : '12 séries'), findsOneWidget);
      expect(find.text('★ 7,5 · 2001'), findsOneWidget);
      expect(find.text(type == 'movies' ? 'Vu · 2002' : 'Vue · 2002'), findsOneWidget);
    });
  }

  check('serveur muet : la page garde son style et propose de réessayer', (tester) async {
    client.itemsApi.down = true;
    await open(tester, const Size(700, 900));
    expect(find.byType(VjodLibraryHeader), findsOneWidget);
    client.itemsApi.down = false;
    await tester.tap(find.text('Réessayer'));
    await settle(tester);
    expect(find.text('Titre 1'), findsOneWidget);
  });

  test('chaque bibliothèque a sa page : de Films à Séries, la liste change', () {
    final router = File('lib/ui/navigation/app_router.dart').readAsStringSync();
    expect(router, matches(RegExp(r'LibraryBrowseScreen\([^)]*?key: ValueKey\(state\.uri\)', dotAll: true)));
  });

  check('le tri relit la liste une seule fois, dans le bon sens', (tester) async {
    await open(tester, const Size(700, 900));
    final before = client.itemsApi.asked.length;
    await tester.tap(find.textContaining('Trier'));
    await settle(tester);
    await tester.tap(find.text('Ajouts récents'));
    await settle(tester);
    expect(client.itemsApi.asked.length, before + 1);
    expect(client.itemsApi.asked.last.sort, startsWith('DateCreated'));
    expect(client.itemsApi.asked.last.order, 'Descending');
    expect(find.text('Trier : Ajouts récents'), findsOneWidget);
  });

  check('« Plus » garde filtres, regroupement et affichage', (tester) async {
    await open(tester, const Size(700, 900));
    await tester.tap(find.text('Plus').first);
    await settle(tester);
    expect(find.text('Trier et filtrer'), findsOneWidget);
    expect(find.textContaining('Regrouper'), findsOneWidget);
    expect(find.text('Affichage'), findsOneWidget);
  });

  for (final (name, size, text, language) in [
    ('Fold fermé', const Size(344, 850), 1.0, 'fr'),
    ('Fold fermé, gros texte, russe', const Size(344, 850), 1.6, 'ru'),
    ('Fold ouvert, gros texte', const Size(704, 845), 1.6, 'fr'),
    ('télé', const Size(1150, 647), 1.0, 'fr'),
  ]) {
    for (final type in ['movies', 'tvshows']) {
      check('$name, $type : rien ne déborde', (tester) async {
        PlatformDetection.setTvMode(name == 'télé');
        client.itemsApi.type = type;
        await open(tester, size, text: text, language: language);
        expect(tester.takeException(), isNull);
        expect(find.text('Titre 1'), findsOneWidget);
      });
    }
  }

  check('télécommande : du bouton Retour aux affiches, et retour', (tester) async {
    PlatformDetection.setTvMode(true);
    await open(tester, const Size(1150, 647));
    String? focused() => FocusManager.instance.primaryFocus?.debugLabel;
    expect(focused(), 'library_home_button');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await settle(tester);
    expect(focused(), startsWith('grid_item'));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await settle(tester);
    expect(focused(), startsWith('grid_item'));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await settle(tester);
    expect(focused(), 'library_home_button');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await settle(tester);
    expect(focused(), 'library_sort_button');
  });
}
