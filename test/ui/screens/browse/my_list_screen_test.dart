// « Ma liste » : les favoris du serveur et les titres mis de côté chez Seerr,
// sur une seule page.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin/data/repositories/item_mutation_repository.dart';
import 'package:moonfin/data/repositories/seerr_repository.dart';
import 'package:moonfin/data/services/plugin_sync_service.dart';
import 'package:moonfin/data/services/seerr/for_you_service.dart';
import 'package:moonfin/data/services/seerr/seerr_api_models.dart';
import 'package:moonfin/data/services/user_data_sync.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/navigation/route_lifecycle_observer.dart';
import 'package:moonfin/ui/screens/browse/my_list_screen.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_shelf.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_widgets.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:server_core/server_core.dart';

import '../../widgets/bottom_nav/bottom_nav_fakes.dart';

class _Items extends Fake implements ItemsApi {
  bool down = false;
  int asked = 0;

  /// Les réponses, déjà décidées, attendent.
  Completer<void>? held;
  List<Map<String, dynamic>> favorites = [
    _item('f1', 'Movie', 'Zorro', tmdb: '11', year: 2001, note: 6),
    _item('f2', 'Movie', 'Été brûlant', year: 2024, note: 9),
    _item('s1', 'Series', 'Brumes', year: 2020, note: 7),
  ];

  @override
  dynamic noSuchMethod(Invocation call) {
    if (call.memberName != #getItems) return super.noSuchMethod(call);
    asked++;
    if (down) return Future<Map<String, dynamic>>.error(StateError('coupure'));
    final held = this.held;
    final types = call.namedArguments[#includeItemTypes] as List<String>;
    final from = call.namedArguments[#startIndex] as int;
    final limit = call.namedArguments[#limit] as int;
    final all = [for (final f in favorites) if (types.contains(f['Type'])) f];
    final answer = {'TotalRecordCount': all.length, 'Items': all.skip(from).take(limit).toList()};
    return held == null ? Future<Map<String, dynamic>>.value(answer) : held.future.then((_) => answer);
  }
}

Map<String, dynamic> _item(String id, String type, String name, {String? tmdb, int? year, double? note}) => {
  'Id': id,
  'Type': type,
  'Name': name,
  'ProductionYear': ?year,
  'CommunityRating': ?note,
  'ProviderIds': {'Tmdb': ?tmdb},
  'UserData': {'IsFavorite': true},
};

class _UserLibrary extends Fake implements UserLibraryApi {
  final removed = <String>[];
  void Function(String id)? onRemoved;
  bool down = false;

  @override
  Future<void> unmarkFavorite(String itemId) async {
    if (down) throw StateError('coupure');
    removed.add(itemId);
    onRemoved?.call(itemId);
  }
}

class _Plugin extends Fake with ChangeNotifier implements PluginSyncService {
  @override
  bool get pluginAvailable => false;

  @override
  bool get seerrAvailable => true;
}

class _Images extends Fake implements ImageApi {}

class _Client extends Fake implements MediaServerClient {
  @override
  final _Items itemsApi = _Items();
  @override
  final _UserLibrary userLibraryApi = _UserLibrary();
  @override
  final ImageApi imageApi = _Images();
  @override
  String get baseUrl => 'http://server';
  @override
  String? get userId => 'user';
}

class _Seerr extends Fake implements SeerrRepository {
  bool down = false;
  bool refuses = false;

  /// Le serveur dit que Seerr est réglé : une panne de Seerr le tait.
  bool enabled = false;
  final removed = <String>[];
  List<SeerrDiscoverItem> wished = const [
    SeerrDiscoverItem(id: 50, mediaType: 'movie', title: 'Comète'),
    SeerrDiscoverItem(
      id: 51,
      mediaType: 'tv',
      name: 'Archipel',
      mediaInfo: SeerrMediaInfo(status: SeerrMediaStatus.pending),
    ),
    // Aussi sur le serveur, en favori.
    SeerrDiscoverItem(id: 11, mediaType: 'movie', title: 'Zorro (Seerr)'),
  ];

  @override
  bool get isAvailable => !down;

  @override
  bool get serverReportsEnabled => enabled;

  /// La session de ce profil a expiré.
  @override
  bool signInLost = false;

  @override
  Future<void> ensureInitialized({bool force = false}) async {
    if (force) onForced?.call();
  }

  void Function()? onForced;

  /// Seerr refuse de donner la liste, sans que la session soit vue perdue.
  bool breaks = false;

  /// Deux par page.
  @override
  Future<SeerrDiscoverPage> getWatchlist({int page = 1}) async {
    await held?.future;
    if (breaks) throw StateError('401');
    return SeerrDiscoverPage(
      page: page,
      totalPages: (wished.length / 2).ceil(),
      results: wished.skip((page - 1) * 2).take(2).toList(),
    );
  }

  Completer<void>? held;

  @override
  Future<SeerrDiscoverItem> getDiscoverItem(String mediaType, int tmdbId) async => SeerrDiscoverItem(
    id: tmdbId,
    mediaType: mediaType,
    posterPath: '/p$tmdbId.jpg',
    releaseDate: '2030-01-01',
    voteAverage: 8,
  );

  @override
  Future<void> removeFromWatchlist({required int tmdbId, required String mediaType}) async {
    if (refuses) throw StateError('refus');
    removed.add('$mediaType $tmdbId');
    wished = [for (final w in wished) if (w.id != tmdbId) w];
  }
}

void main() {
  late _Client client;
  late _Seerr seerr;

  setUpAll(() async {
    for (final (family, file) in [
      ('Roboto', 'Roboto-Regular'),
      ('Roboto', 'Roboto-Bold'),
      ('Anton', 'Anton-Regular'),
    ]) {
      final bytes = File('assets/fonts/$file.ttf').readAsBytesSync();
      await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    }
  });

  setUp(() async {
    await setUpBottomNav();
    ThemeRegistry.setActiveById(ThemeRegistry.vjodId);
    ForYouService.instance.reset();
    client = _Client();
    seerr = _Seerr();
    GetIt.instance.unregister<PluginSyncService>();
    GetIt.instance
      ..registerSingleton<PluginSyncService>(_Plugin())
      ..registerLazySingletonAsync<SeerrRepository>(() async => seerr)
      ..registerSingleton<MediaServerClient>(client)
      ..registerSingleton<ItemMutationRepository>(ItemMutationRepository(client));
  });

  tearDown(() async {
    PlatformDetection.setTvMode(false);
    await tearDownBottomNav();
    ThemeRegistry.setActiveById('moonfin');
  });

  void tele() {
    PlatformDetection.setTvMode(true);
    PlatformDetection.setInterfaceLayout(InterfaceLayout.tv);
  }

  Future<void> settle(WidgetTester tester, [int times = 12]) async {
    for (var i = 0; i < times; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(1150, 1400),
    double text = 1,
    String language = 'fr',
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      locale: Locale(language),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      navigatorObservers: [routeLifecycleObserver, pageRouteLifecycleObserver],
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(text)),
        child: child!,
      ),
      home: const MyListScreen(),
    ));
    await settle(tester);
  }

  String? focused() => FocusManager.instance.primaryFocus?.debugLabel;
  List<String> films(WidgetTester tester) => [
    for (final f in tester.widgetList<VjodFilmFrame>(find.byType(VjodFilmFrame))) f.title,
  ];

  testWidgets('les deux listes n’en font qu’une, et chaque titre dit d’où il vient', (tester) async {
    await open(tester);
    expect(films(tester), ['Comète', 'Été brûlant', 'Zorro']);
    expect(find.byType(VjodShelfPoster), findsNWidgets(2));
    expect(find.text('5 titres'), findsOneWidget);
    expect(find.text('Sur le serveur'), findsNWidgets(3));
    expect(find.text('À demander'), findsOneWidget);
    expect(find.text('Demandé'), findsOneWidget);
    // L'affiche, absente de la liste de Seerr, est lue ensuite.
    final comete = tester.widget<VjodFilmFrame>(find.byType(VjodFilmFrame).first);
    expect(comete.imageUrl, endsWith('/p50.jpg'));
  });

  testWidgets('un filtre ne garde qu’une sorte, et le tri reste d’une visite à l’autre', (tester) async {
    await open(tester);
    await tester.tap(find.text('Films').first);
    await settle(tester);
    expect(find.byType(VjodShelfPoster), findsNothing);
    await tester.tap(find.textContaining('Trier'));
    await settle(tester);
    await tester.tap(find.text('Les mieux notés'));
    await settle(tester);
    expect(films(tester), ['Été brûlant', 'Comète', 'Zorro']);
    await tester.pumpWidget(const SizedBox());
    await open(tester);
    expect(find.text('Trier : Les mieux notés'), findsOneWidget);
  });

  testWidgets('plus de 200 favoris : tous lus', (tester) async {
    client.itemsApi.favorites = [
      for (var i = 0; i < 430; i++) _item('m$i', 'Movie', 'Film $i'),
    ];
    seerr.wished = const [];
    await open(tester);
    expect(find.text('430 titres'), findsOneWidget);
  });

  Future<void> removeFromMenu(WidgetTester tester, String title) async {
    await tester.longPress(find.text(title));
    await settle(tester);
    await tester.tap(find.text('Retirer de ma liste'));
    await settle(tester);
  }

  testWidgets('retirer un titre présent des deux côtés le retire des deux', (tester) async {
    await open(tester);
    await removeFromMenu(tester, 'Zorro');
    expect(seerr.removed, ['movie 11']);
    expect(client.userLibraryApi.removed, ['f1']);
    expect(films(tester), ['Comète', 'Été brûlant']);
  });

  testWidgets('une lecture partie avant le retrait ne ramène pas le titre', (tester) async {
    await open(tester);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
    unawaited(navigator.push(MaterialPageRoute<void>(builder: (_) => const SizedBox())));
    await settle(tester);
    final held = client.itemsApi.held = Completer<void>();
    navigator.pop();
    await settle(tester);
    client.userLibraryApi.onRemoved = (id) => client.itemsApi
      ..held = null
      ..favorites = [for (final f in client.itemsApi.favorites) if (f['Id'] != id) f];
    await removeFromMenu(tester, 'Zorro');
    held.complete();
    await settle(tester);
    expect(films(tester), ['Comète', 'Été brûlant']);
  });

  testWidgets('profil pas connecté à Seerr : ce n’est pas une panne', (tester) async {
    seerr
      ..down = true
      ..enabled = true;
    await open(tester);
    expect(films(tester), ['Été brûlant', 'Zorro']);
    expect(find.textContaining('Seerr'), findsNothing);
  });

  for (final favorites in [true, false]) {
    testWidgets('session Seerr expirée (favoris : $favorites) : on le dit', (tester) async {
      seerr
        ..down = true
        ..enabled = true
        ..signInLost = true;
      if (!favorites) client.itemsApi.favorites = [];
      await open(tester);
      expect(find.textContaining('connexion à Seerr a expiré'), findsOneWidget);
      expect(find.text('TA LISTE EST VIDE'), findsNothing);
    });
  }

  testWidgets('session expirée appli ouverte : « Réessayer » finit par le dire', (tester) async {
    seerr
      ..breaks = true
      ..onForced = () => seerr
        ..down = true
        ..enabled = true
        ..signInLost = true;
    await open(tester);
    expect(find.textContaining('Seerr ne répond pas'), findsOneWidget);
    await tester.tap(find.text('Réessayer'));
    await settle(tester);
    expect(find.textContaining('connexion à Seerr a expiré'), findsOneWidget);
  });

  testWidgets('page quittée avant la réponse de Seerr : retiré des deux quand même', (tester) async {
    seerr.held = Completer<void>();
    await open(tester);
    await removeFromMenu(tester, 'Zorro');
    await tester.pumpWidget(const SizedBox());
    seerr.held!.complete();
    await settle(tester);
    expect(seerr.removed, ['movie 11']);
    expect(client.userLibraryApi.removed, ['f1']);
  });

  testWidgets('retiré pendant une panne de Seerr : on prévient qu’il peut revenir', (tester) async {
    seerr.down = true;
    await open(tester);
    await removeFromMenu(tester, 'Zorro');
    expect(client.userLibraryApi.removed, ['f1']);
    expect(find.textContaining('S’il est aussi chez Seerr, il reviendra'), findsOneWidget);
  });

  for (final during in [true, false]) {
    testWidgets('Seerr répond ${during ? 'après le retrait' : 'pendant que le menu est ouvert'} : retiré des deux', (tester) async {
      seerr.held = Completer<void>();
      client.userLibraryApi.onRemoved = (id) =>
          client.itemsApi.favorites = [for (final f in client.itemsApi.favorites) if (f['Id'] != id) f];
      await open(tester);
      await tester.longPress(find.text('Zorro'));
      await settle(tester);
      if (!during) seerr.held!.complete();
      await settle(tester);
      await tester.tap(find.text('Retirer de ma liste'));
      await settle(tester);
      if (during) seerr.held!.complete();
      await settle(tester);
      expect(seerr.removed, ['movie 11']);
      expect(client.userLibraryApi.removed, ['f1']);
      expect(films(tester), ['Comète', 'Été brûlant']);
    });
  }

  testWidgets('Seerr muet et aucun favori : une panne, pas une liste vide', (tester) async {
    seerr.down = true;
    client.itemsApi.favorites = [];
    await open(tester);
    expect(find.text('TA LISTE NE S’OUVRE PAS'), findsOneWidget);
  });

  testWidgets('les favoris n’attendent pas Seerr', (tester) async {
    seerr.held = Completer<void>();
    await open(tester);
    expect(films(tester), ['Été brûlant', 'Zorro']);
    seerr.held!.complete();
    await settle(tester);
    expect(films(tester), contains('Comète'));
  });

  testWidgets('la dernière série retirée : la première affiche prend la main, en haut', (tester) async {
    tele();
    seerr.wished = const [];
    client.itemsApi.favorites = [
      _item('s1', 'Series', 'Brumes'),
      _item('a1', 'Audio', 'AAA'),
      for (var i = 10; i < 60; i++) _item('m$i', 'Movie', 'Film $i'),
    ];
    await open(tester, size: const Size(1150, 647));
    await tester.tap(find.descendant(of: find.byType(VjodSegmented), matching: find.text('Séries')));
    await settle(tester);
    await removeFromMenu(tester, 'Brumes');
    expect(focused(), 'vjod_poster serveur m10');
    expect(find.text('Film 10').hitTestable(), findsOneWidget);
  });

  testWidgets('retrait refusé : le titre revient, et on le dit', (tester) async {
    seerr.refuses = true;
    await open(tester);
    await removeFromMenu(tester, 'Comète');
    expect(films(tester), contains('Comète'));
    expect(find.textContaining('toujours dans ta liste'), findsOneWidget);
  });

  testWidgets('Seerr muet : les favoris restent, et on dit ce qui manque', (tester) async {
    seerr.down = true;
    await open(tester);
    expect(films(tester), ['Été brûlant', 'Zorro']);
    expect(find.textContaining('Seerr ne répond pas'), findsOneWidget);
    seerr.down = false;
    await tester.tap(find.text('Réessayer'));
    await settle(tester);
    expect(films(tester), contains('Comète'));
    expect(find.textContaining('Seerr ne répond pas'), findsNothing);
  });

  testWidgets('serveur muet : les titres de Seerr restent, et on dit ce qui manque', (tester) async {
    client.itemsApi.down = true;
    await open(tester);
    expect(films(tester), ['Comète', 'Zorro (Seerr)']);
    expect(find.textContaining('le serveur ne les a pas tous donnés'), findsOneWidget);
  });

  testWidgets('tout est muet : une panne, pas une liste vide', (tester) async {
    client.itemsApi.down = true;
    seerr.down = true;
    await open(tester);
    expect(find.text('TA LISTE NE S’OUVRE PAS'), findsOneWidget);
    expect(find.text('TA LISTE EST VIDE'), findsNothing);
  });

  testWidgets('rien de côté : on explique comment faire', (tester) async {
    client.itemsApi.favorites = [];
    seerr.wished = const [];
    await open(tester);
    expect(find.text('TA LISTE EST VIDE'), findsOneWidget);
    expect(find.text('Voir les films'), findsOneWidget);
  });

  testWidgets('mode enfant : rien de Seerr', (tester) async {
    await GetIt.instance<UserPreferences>().set(UserPreferences.kidsModeEnabled, true);
    await open(tester);
    expect(films(tester), ['Été brûlant', 'Zorro']);
    expect(find.textContaining('Seerr'), findsNothing);
  });

  testWidgets('un favori retiré depuis sa fiche s’en va d’ici', (tester) async {
    await open(tester);
    userDataSync.publish('f2', {'IsFavorite': false});
    await settle(tester);
    expect(films(tester), isNot(contains('Été brûlant')));
  });

  testWidgets('de retour d’une fiche, la liste est relue sans se vider', (tester) async {
    await open(tester);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
    unawaited(navigator.push(MaterialPageRoute<void>(builder: (_) => const SizedBox())));
    await settle(tester);
    seerr.wished = const [SeerrDiscoverItem(id: 99, mediaType: 'movie', title: 'Aurore')];
    navigator.pop();
    await tester.pump();
    expect(films(tester), isNotEmpty);
    await settle(tester);
    expect(films(tester), ['Aurore', 'Été brûlant', 'Zorro']);
  });

  testWidgets('télécommande : des films aux séries, et l’affiche retirée passe la main', (tester) async {
    tele();
    await open(tester, size: const Size(1150, 647));
    expect(focused(), 'my_list_back');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await settle(tester);
    expect(focused(), 'vjod_poster seerr movie 50');
    // Appui long sur la télécommande.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(seconds: 1));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(seerr.removed, ['movie 50']);
    expect(focused(), 'vjod_poster serveur f2');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await settle(tester);
    expect(focused(), startsWith('vjod_poster seerr tv'));
  });

  for (final (name, size, text, language) in [
    ('Fold fermé', const Size(344, 850), 1.0, 'fr'),
    ('Fold fermé, gros texte, russe', const Size(344, 850), 1.6, 'ru'),
    ('Fold ouvert, gros texte', const Size(704, 845), 1.6, 'fr'),
    ('télé, gros texte', const Size(1150, 647), 1.6, 'fr'),
  ]) {
    testWidgets('$name : rien ne déborde, liste pleine, vide ou en panne', (tester) async {
      if (name.startsWith('télé')) tele();
      await open(tester, size: size, text: text, language: language);
      expect(tester.takeException(), isNull);
      expect(find.byType(VjodFilmFrame), findsWidgets);
      client.itemsApi.favorites = [];
      seerr.wished = const [];
      await tester.pumpWidget(const SizedBox());
      await open(tester, size: size, text: text, language: language);
      expect(tester.takeException(), isNull);
      seerr.down = true;
      client.itemsApi.down = true;
      await tester.pumpWidget(const SizedBox());
      await open(tester, size: size, text: text, language: language);
      expect(tester.takeException(), isNull);
    });
  }
}
