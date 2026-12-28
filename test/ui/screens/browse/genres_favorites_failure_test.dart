// Serveur en panne : Genres et Favoris le disent et proposent « Réessayer »,
// au lieu de « Aucun genre trouvé » et « Aucun favori pour le moment ».
import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/data/repositories/mdblist_repository.dart';
import 'package:moonfin/data/services/background_service.dart';
import 'package:moonfin/data/viewmodels/favorites_view_model.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/preference_constants.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/screens/browse/all_genres_screen.dart';
import 'package:moonfin/ui/screens/browse/favorites_screen.dart';
import 'package:moonfin/ui/screens/browse/library_genres_screen.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:server_core/server_core.dart' hide ImageType;
import 'package:shared_preferences/shared_preferences.dart';

class _Items extends Fake implements ItemsApi {
  bool down = false;

  /// Les favoris de ce type seulement ne viennent pas.
  String? missing;
  bool empty = false;

  /// Les réponses attendent, puis échouent ou non.
  Completer<void>? held;

  static Object get _failure => DioException(
    requestOptions: RequestOptions(path: '/Items'),
    type: DioExceptionType.badResponse,
    response: Response(
      requestOptions: RequestOptions(path: '/Items'),
      statusCode: 503,
      data: 'panne',
    ),
  );

  @override
  dynamic noSuchMethod(Invocation call) {
    final types = call.namedArguments[#includeItemTypes] as List<String>?;
    if (down || (missing != null && types?.first == missing)) {
      return Future<Map<String, dynamic>>.error(_failure);
    }
    if (held case final held?) return held.future.then((_) => <String, dynamic>{});
    if (call.memberName == #getItem) {
      return Future<Map<String, dynamic>>.value({'Name': 'Films', 'CollectionType': 'movies'});
    }
    final genres = call.memberName == #getGenres;
    final show = !empty && (genres || types == null || types.first == 'Movie' || types.first == 'Series');
    return Future<Map<String, dynamic>>.value({
      'TotalRecordCount': show ? 1 : 0,
      'Items': [
        if (show)
          genres
              ? {'Id': 'Action', 'Name': 'Action', 'Type': 'Genre', 'MovieCount': 3, 'ImageTags': {'Thumb': 't'}}
              : {'Id': 'x', 'Name': 'Favori', 'Type': types?.first ?? 'Movie'},
      ],
    });
  }
}

class _Images extends Fake implements ImageApi {
  @override
  dynamic noSuchMethod(Invocation call) => '';
}

class _Client extends Fake implements MediaServerClient {
  @override
  final _Items itemsApi = _Items();
  @override
  final ImageApi imageApi = _Images();
  @override
  String get baseUrl => 'http://server';
  @override
  String? get userId => 'user';
}

class _MdbList extends Fake implements MdbListRepository {}

void main() {
  late _Client client;
  late UserPreferences prefs;

  // La police des tests, toute carrée, fait déborder des textes qui tiennent.
  setUpAll(() async {
    for (final (family, file) in [
      ('Roboto', 'Roboto-Regular'),
      ('Roboto', 'Roboto-Medium'),
      ('Roboto', 'Roboto-Bold'),
      ('Anton', 'Anton-Regular'),
    ]) {
      final bytes = File('assets/fonts/$file.ttf').readAsBytesSync();
      await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    }
  });

  setUp(() async {
    await GetIt.instance.reset();
    ThemeRegistry.setActiveById(ThemeRegistry.vjodId);
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    prefs = UserPreferences(store);
    client = _Client();
    GetIt.instance
      ..registerSingleton<UserPreferences>(prefs)
      ..registerSingleton<BackgroundService>(BackgroundService())
      ..registerSingleton<MediaServerClient>(client)
      ..registerSingleton<MdbListRepository>(_MdbList());
  });

  tearDown(() async {
    PlatformDetection.setTvMode(false);
    ThemeRegistry.setActiveById(ThemeRegistry.moonfinId);
    await GetIt.instance.reset();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(WidgetTester tester, Widget screen, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('fr'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: screen,
    ));
    await settle(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  }

  const tele = Size(1150, 647);
  const fold = Size(360, 640);
  final screens = <(String, Widget Function(), String, String, String)>[
    ('Genres', () => const AllGenresScreen(), 'Le serveur n’a pas donné les genres.', 'Aucun genre trouvé', 'Action'),
    (
      'Genres d’une bibliothèque',
      () => const LibraryGenresScreen(libraryId: 'films'),
      'Le serveur n’a pas donné les genres.',
      'Aucun genre trouvé',
      'Action',
    ),
    (
      'Favoris',
      () => const FavoritesScreen(),
      'Le serveur n’a pas donné tes favoris.',
      'Aucun favori pour le moment',
      'Favori',
    ),
  ];

  for (final (name, screen, message, none, found) in screens) {
    for (final tv in [true, false]) {
      testWidgets('$name, ${tv ? 'télécommande' : 'Fold fermé'} : panne dite, puis retour', (tester) async {
        PlatformDetection.setTvMode(tv);
        client.itemsApi.down = true;
        await open(tester, screen(), tv ? tele : fold);
        expect(find.text(message), findsOneWidget);
        expect(find.textContaining('panne'), findsNothing, reason: 'pas le texte brut du serveur');
        expect(find.textContaining(none), findsNothing);
        expect(tester.takeException(), isNull);

        Future<void> retry() async {
          if (tv) {
            // Le bouton est déjà choisi : OK suffit.
            await tester.sendKeyEvent(LogicalKeyboardKey.select);
          } else {
            await tester.tap(find.text('Réessayer'));
          }
          await settle(tester);
        }

        await retry();
        expect(find.text(message), findsOneWidget, reason: 'toujours en panne');
        client.itemsApi.down = false;
        await retry();
        expect(find.text(message), findsNothing);
        expect(find.textContaining(found), findsWidgets);
        if (tv) {
          expect(FocusManager.instance.primaryFocus, isNot(isA<FocusScopeNode>()));
        }
        await close(tester);
      });
    }

    testWidgets('$name : vraiment vide, rien à réessayer', (tester) async {
      client.itemsApi.empty = true;
      await open(tester, screen(), fold);
      expect(find.textContaining(none), findsOneWidget);
      expect(find.text('Réessayer'), findsNothing);
      await close(tester);
    });
  }

  testWidgets('Favoris en grille : la panne est dite aussi', (tester) async {
    await prefs.set(UserPreferences.favoritesViewStyle, FavoritesViewStyle.library);
    client.itemsApi.down = true;
    await open(tester, const FavoritesScreen(), fold);
    expect(find.text('Le serveur n’a pas donné tes favoris.'), findsOneWidget);
    await close(tester);
  });

  testWidgets('Favoris : une partie seulement est venue, et on le dit', (tester) async {
    PlatformDetection.setTvMode(true);
    client.itemsApi.missing = 'Series';
    await open(tester, const FavoritesScreen(), tele);
    expect(find.textContaining('Il manque des favoris'), findsOneWidget);
    expect(find.textContaining('Favori'), findsWidgets);
    expect(tester.takeException(), isNull);

    for (var i = 0; i < 6 && FocusManager.instance.primaryFocus?.debugLabel != 'favorites_tabs'; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await settle(tester);
    }
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'favorites_tabs');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await settle(tester);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'favorites_retry');
    client.itemsApi.missing = null;
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await settle(tester);
    expect(find.textContaining('Il manque des favoris'), findsNothing);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'favorites_tabs');
    await close(tester);
  });

  test('Favoris : l’échec d’un essai dépassé ne remplace pas la bonne liste', () async {
    final vm = FavoritesViewModel(client: client, prefs: prefs, mdbListRepository: _MdbList());
    addTearDown(vm.dispose);
    client.itemsApi.held = Completer<void>();
    final old = vm.load();
    final late = client.itemsApi.held!;
    client.itemsApi.held = null;
    await vm.setSortBy(LibrarySortBy.dateAdded);
    expect(vm.state, FavoritesState.ready);
    late.completeError(_Items._failure);
    await old;
    expect(vm.state, FavoritesState.ready);
    expect(vm.incomplete, isFalse);
    expect(vm.rowItems, isNotEmpty);
  });

  testWidgets('Genres : un réglage changé pendant une panne ne laisse pas l’ancienne liste sans un mot', (tester) async {
    await open(tester, const AllGenresScreen(), fold);
    expect(find.textContaining('Action'), findsWidgets);
    client.itemsApi.down = true;
    await prefs.set(
      UserPreferences.groupItemsIntoCollections,
      !prefs.get(UserPreferences.groupItemsIntoCollections),
    );
    await settle(tester);
    expect(find.text('Le serveur n’a pas donné les genres.'), findsOneWidget);
    await close(tester);
  });
}
