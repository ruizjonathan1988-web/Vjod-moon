// « Sur le serveur » : toute la bibliothèque, pas les seuls titres populaires.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moonfin/data/repositories/seerr_repository.dart';
import 'package:moonfin/data/services/library_scope_service.dart';
import 'package:moonfin/data/services/seerr/for_you_service.dart';
import 'package:moonfin/data/services/seerr/seerr_api_models.dart';
import 'package:moonfin/data/services/vjod/ma_tv.dart';
import 'package:moonfin/data/services/vjod/server_library.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/screens/vjod/catalogue_screen.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_shelf.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:server_core/server_core.dart';

import '../../widgets/bottom_nav/bottom_nav_fakes.dart';

/// Seerr ne connaît aucun titre populaire, ou ne répond pas.
class _Seerr extends Fake implements SeerrRepository {
  bool down = false;

  @override
  bool get isAvailable => !down;

  @override
  Future<void> ensureInitialized({bool force = false}) async {}

  @override
  dynamic noSuchMethod(Invocation call) =>
      Future.value(const SeerrDiscoverPage(results: []));
}

class _Items extends Fake implements ItemsApi {
  /// Les titres de chaque bibliothèque ; '' pour tout le serveur.
  Map<String, List<Map<String, dynamic>>> titles = {};
  bool down = false;
  final asked = <({int start, int? limit, String? sort, String? order, List<String>? types, String? parent})>[];

  @override
  dynamic noSuchMethod(Invocation call) {
    if (call.memberName != #getItems) return super.noSuchMethod(call);
    final a = call.namedArguments;
    final start = a[#startIndex] as int? ?? 0;
    final limit = a[#limit] as int?;
    // La page demande aussi les sagas, pour autre chose.
    if (a[#includeItemTypes] case ['BoxSet']) return Future.value(<String, dynamic>{});
    asked.add((
      start: start,
      limit: limit,
      order: a[#sortOrder] as String?,
      sort: a[#sortBy] as String?,
      types: a[#includeItemTypes] as List<String>?,
      parent: a[#parentId] as String?,
    ));
    if (down) return Future<Map<String, dynamic>>.error(StateError('coupure'));
    final all = titles[a[#parentId] ?? '']!;
    final rest = all.skip(start);
    return Future.value(<String, dynamic>{
      'Items': (limit == null ? rest : rest.take(limit)).toList(),
      'TotalRecordCount': all.length,
    });
  }
}

class _Client extends Fake implements MediaServerClient {
  @override
  final _Items itemsApi = _Items();

  @override
  ServerType serverType = ServerType.jellyfin;

  @override
  final ImageApi imageApi = _Images();
}

class _Images extends Fake implements ImageApi {
  @override
  String getPrimaryImageUrl(String itemId, {int? maxWidth, int? maxHeight, String? tag}) =>
      '/affiches/$itemId-$tag.jpg';
}

class _Scope extends Fake implements LibraryScopeService {
  final List<String>? ids;
  _Scope(this.ids);

  @override
  Future<List<String>?> visibleLibraryIds(List<String> types) async => ids;
}

Map<String, dynamic> _film(int i, {String? added, String? rating}) => {
  'Id': 'f$i',
  'Name': 'Film $i',
  'ImageTags': {'Primary': 'a'},
  'OfficialRating': rating,
  'ProductionYear': 2000 + i % 20,
  'CommunityRating': 7.5,
  'DateCreated': added ?? '2026-01-01',
};

void main() {
  late _Client client;
  late _Seerr seerr;

  setUp(() async {
    await setUpBottomNav();
    client = _Client();
    seerr = _Seerr();
    GetIt.instance
      ..registerSingleton<MediaServerClient>(client)
      ..registerLazySingletonAsync<SeerrRepository>(() async => seerr);
    MaTvClient.forgetCache();
    ForYouService.instance.reset();
  });
  tearDown(tearDownBottomNav);

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(
    WidgetTester tester, {
    bool tv = false,
    Size size = const Size(700, 900),
    String language = 'fr',
    double text = 1,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: Locale(language),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(text)),
          child: child!,
        ),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: CatalogueScreen(isTv: tv),
      ),
    );
    await settle(tester);
  }

  void check(String name, Future<void> Function(WidgetTester) body) => testWidgets(
    name,
    (tester) => http.runWithClient(
      () => body(tester),
      () => MockClient((_) async => http.Response('{}', 500)),
    ),
  );

  check('toute la bibliothèque défile, jusqu’au dernier film', (tester) async {
    client.itemsApi.titles = {'': [for (var i = 0; i < 150; i++) _film(i)]};
    await open(tester);
    expect(client.itemsApi.asked, isEmpty, reason: 'rien n’est lu avant le choix');
    await tester.tap(find.text('Sur le serveur'));
    await settle(tester);
    expect(find.text('150 films'), findsOneWidget);
    expect(find.text('Film 0'), findsOneWidget);
    expect(find.text('★ 7,5 · 2000'), findsOneWidget);
    expect(client.itemsApi.asked.first.types, ['Movie']);

    for (var i = 0; i < 40 && find.text('Film 149').evaluate().isEmpty; i++) {
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -700));
      await settle(tester);
    }
    expect(find.text('Film 149'), findsOneWidget);
    expect([for (final a in client.itemsApi.asked) a.start], [0, 60, 120]);
    expect(find.text('Voir plus'), findsNothing);
  });

  check('le tri redemande la liste au serveur', (tester) async {
    client.itemsApi.titles = {'': [_film(1), _film(2)]};
    await open(tester, tv: true);
    await tester.tap(find.text('Sur le serveur'));
    await settle(tester);
    expect(client.itemsApi.asked.last.sort, startsWith('DateCreated'));
    expect(client.itemsApi.asked.last.types, ['Series']);
    // Un seul bouton de tri, qui dit l'ordre en cours.
    expect(find.text('De A à Z'), findsNothing);
    await tester.tap(find.text('Trier : Ajouts récents'));
    await settle(tester);
    await tester.tap(find.text('De A à Z'));
    await settle(tester);
    expect(client.itemsApi.asked.last.sort, 'SortName');
    expect(find.byType(VjodShelfPoster), findsNWidgets(2));
    expect(find.text('Trier : De A à Z'), findsOneWidget);
    await tester.tap(find.text('Tout'));
    await settle(tester);
    expect(find.textContaining('Trier'), findsNothing, reason: '« Tout » ne se trie pas');
  });

  check('sans Seerr, la bibliothèque s’affiche quand même', (tester) async {
    seerr.down = true;
    client.itemsApi.titles = {'': [_film(1)]};
    await open(tester);
    await tester.tap(find.text('Sur le serveur'));
    await settle(tester);
    expect(find.text('Film 1'), findsOneWidget);
  });

  check('un serveur muet le dit, puis repart', (tester) async {
    client.itemsApi
      ..titles = {'': [_film(1)]}
      ..down = true;
    await open(tester);
    await tester.tap(find.text('Sur le serveur'));
    await settle(tester);
    expect(find.text('Le serveur ne répond pas'), findsOneWidget);
    client.itemsApi.down = false;
    await tester.tap(find.text('Réessayer'));
    await settle(tester);
    expect(find.text('Film 1'), findsOneWidget);
    expect(find.text('Le serveur ne répond pas'), findsNothing);
  });

  check('une bibliothèque vide le dit', (tester) async {
    client.itemsApi.titles = {'': []};
    await open(tester);
    await tester.tap(find.text('Sur le serveur'));
    await settle(tester);
    expect(find.text('Rien sur le serveur pour le moment.'), findsOneWidget);
  });

  check('à la télécommande : du filtre aux films, rangée après rangée', (tester) async {
    PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
    PlatformDetection.setTvMode(true);
    addTearDown(() => PlatformDetection.setTvMode(false));
    client.itemsApi.titles = {'': [for (var i = 0; i < 150; i++) _film(i)]};
    await open(tester, size: const Size(2400, 1350));
    Focus.of(tester.element(find.text('Sur le serveur'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    bool on<T extends Widget>() =>
        FocusManager.instance.primaryFocus!.context!.findAncestorWidgetOfExactType<T>() != null;
    // Flèche gardée : chaque rangée, sans rester bloqué en bas d’une page.
    for (var i = 0; i < 20; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await settle(tester);
      expect(on<VjodFilmFrame>(), isTrue);
    }
    expect(client.itemsApi.asked.map((a) => a.start), containsAll([0, 60]));
  });

  check('Fold fermé : rien ne déborde', (tester) async {
    client.itemsApi.titles = {'': [for (var i = 0; i < 9; i++) _film(i)]};
    await open(tester, size: const Size(344, 850));
    await tester.tap(find.text('Sur le serveur'));
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('Trier'), findsOneWidget);
    // « Trier » et « Plus » sur la ligne du titre, les filtres dessous, puis les affiches.
    final plus = tester.getCenter(find.text('Plus')).dy;
    expect(plus, closeTo(tester.getCenter(find.text('FILMS')).dy, 12));
    expect(plus, lessThan(tester.getTopLeft(find.text('Sur le serveur')).dy));
  });

  check('téléphone, russe et très gros texte : rien ne déborde', (tester) async {
    client.itemsApi.titles = {'': [for (var i = 0; i < 9; i++) _film(i)]};
    await open(tester, size: const Size(344, 850), language: 'ru', text: 2);
    await tester.tap(find.text('На сервере'));
    await settle(tester);
    expect(tester.takeException(), isNull);
  });

  check('à la télécommande, le tri s’ouvre sur celui en cours, même après une suite ratée', (tester) async {
    PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
    PlatformDetection.setTvMode(true);
    addTearDown(() => PlatformDetection.setTvMode(false));
    client.itemsApi.titles = {'': [for (var i = 0; i < 150; i++) _film(i)]};
    await open(tester, size: const Size(2400, 1350));
    Focus.of(tester.element(find.text('Sur le serveur'))).requestFocus();
    await tester.pump();
    Future<void> ok() async {
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);
    }

    await ok();
    // À droite des filtres : « Plus », puis « Trier ».
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await settle(tester);
    }
    await ok();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await ok();
    expect(client.itemsApi.asked.last.sort, 'SortName');
    final asked = client.itemsApi.asked.length;
    // Rouvrir puis OK garde le même tri, sans rien relire.
    await ok();
    await ok();
    expect(client.itemsApi.asked, hasLength(asked));

    client.itemsApi.down = true;
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -6000));
    await settle(tester);
    expect(client.itemsApi.asked.last.start, 60);
    await tester.tap(find.text('Trier : De A à Z'));
    await settle(tester);
    expect(find.text('Par année'), findsOneWidget);
  });

  check('« Plus » n’ouvre plus l’ancienne page de bibliothèque', (tester) async {
    client.itemsApi.titles = {'': [_film(1)]};
    await open(tester);
    await tester.tap(find.text('Plus'));
    await settle(tester);
    expect(find.text('Bientôt'), findsOneWidget);
    expect(find.text('Toute ma bibliothèque'), findsNothing);
  });

  check('mode simple : toute la bibliothèque dans la même page, puis retour', (tester) async {
    await GetIt.instance<UserPreferences>().set(UserPreferences.vjodSimpleMode, true);
    client.itemsApi.titles = {'': [_film(1), _film(2)]};
    await open(tester);
    await tester.tap(find.text('Toute ma bibliothèque'));
    await settle(tester);
    expect(find.text('Film 1'), findsOneWidget);
    expect(find.text('Regarder'), findsNWidgets(2));
    await tester.tap(find.text('Suggestions'));
    await settle(tester);
    expect(find.text('Film 1'), findsNothing);
    // Retour fait la même chose, sans quitter la page.
    await tester.tap(find.text('Toute ma bibliothèque'));
    await settle(tester);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.text('Film 1'), findsNothing);
    expect(find.text('Toute ma bibliothèque'), findsOneWidget);
  });

  check('« Tout » puis retour : la liste garde sa longueur', (tester) async {
    client.itemsApi.titles = {'': [for (var i = 0; i < 150; i++) _film(i)]};
    await open(tester);
    await tester.tap(find.text('Sur le serveur'));
    await settle(tester);
    for (var i = 0; i < 5; i++) {
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -700));
      await settle(tester);
    }
    expect(client.itemsApi.asked.last.start, 120);
    for (var i = 0; i < 6; i++) {
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 900));
      await settle(tester);
    }
    await tester.tap(find.text('Tout'));
    await settle(tester);
    // La relecture rate : dit en haut, et « Réessayer » relit depuis le début.
    client.itemsApi.down = true;
    await tester.tap(find.text('Sur le serveur'));
    await settle(tester);
    expect(
      tester.getTopLeft(find.text('Réessayer')).dy,
      lessThan(tester.getTopLeft(find.text('Film 0')).dy),
    );
    client.itemsApi.down = false;
    await tester.tap(find.text('Réessayer'));
    await settle(tester);
    expect((client.itemsApi.asked.last.start, client.itemsApi.asked.last.limit), (0, 150));
  });

  test('le contrôle parental cache aussi ces titres, sans arrêter la liste', () async {
    await GetIt.instance<UserPreferences>().set(UserPreferences.blockedParentalRatings, 'FR-16');
    client.itemsApi.titles = {
      '': [
        for (var i = 0; i < 70; i++) _film(i, rating: 'FR-16'),
        for (var i = 70; i < 80; i++) _film(i, rating: 'FR-10'),
      ],
    };
    final page = await ServerLibrary(client).page(series: false, sort: ServerLibrarySort.name);
    expect(page.items.first.id, 'f70');
    expect((page.items.length, page.hidden, page.next), (10, 70, null));
  });

  test('à note égale, de A à Z ; un seul ordre pour Emby', () async {
    client.itemsApi.titles = {'': [_film(1)]};
    await ServerLibrary(client).page(series: false, sort: ServerLibrarySort.rating);
    expect(client.itemsApi.asked.last.order, 'Descending,Ascending');
    client.serverType = ServerType.emby;
    await ServerLibrary(client).page(series: false, sort: ServerLibrarySort.rating);
    expect(client.itemsApi.asked.last.order, 'Descending');
  });

  test('les bibliothèques cachées restent cachées, les autres sont réunies', () async {
    client.itemsApi.titles = {
      'a': [_film(1, added: '2026-03-01'), _film(2, added: '2026-01-01')],
      'b': [_film(3, added: '2026-02-01')],
    };
    final both = await ServerLibrary(client, scope: _Scope(['a', 'b']))
        .page(series: false, sort: ServerLibrarySort.recent);
    expect([for (final i in both.items) i.id], ['f1', 'f3', 'f2']);
    expect((both.total, both.next), (3, null));

    final second = await ServerLibrary(client, scope: _Scope(['a', 'b']))
        .page(series: false, sort: ServerLibrarySort.recent, start: 1, count: 1);
    expect((second.items.single.id, second.next), ('f3', 2));

    final one = await ServerLibrary(client, scope: _Scope(['b']))
        .page(series: false, sort: ServerLibrarySort.name);
    expect(client.itemsApi.asked.last.parent, 'b');
    expect(one.items, hasLength(1));
  });
}
