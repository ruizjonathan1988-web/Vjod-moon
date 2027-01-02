// Un rayon d'Explorer prend le style des onglets Films et Séries.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin/data/repositories/seerr_repository.dart';
import 'package:moonfin/data/services/seerr/for_you_service.dart';
import 'package:moonfin/data/services/seerr/seerr_api_models.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/ui/navigation/route_lifecycle_observer.dart';
import 'package:moonfin/ui/screens/seerr/seerr_browse_screen.dart';
import 'package:moonfin/ui/widgets/overlay_sheet.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_shelf.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:server_core/server_core.dart';

import '../../widgets/bottom_nav/bottom_nav_fakes.dart';

class _Seerr extends Fake implements SeerrRepository {
  final asked = <Map<Symbol, dynamic>>[];
  late SeerrDiscoverPage Function(int page) answer;

  @override
  bool get isAvailable => true;

  @override
  Future<void> ensureInitialized({bool force = false}) async {}

  @override
  Future<SeerrUser> getCurrentUser() async => const SeerrUser(id: 1);

  @override
  dynamic noSuchMethod(Invocation call) {
    switch (call.memberName) {
      case #getRequests:
        return Future.value(const SeerrRequestListResponse(results: []));
      case #getGenreSliderMovies || #getGenreSliderTv:
        return Future.value(<SeerrGenre>[]);
      case #getLanguages:
        return Future.value(<SeerrLanguage>[]);
      case #discoverMovies || #discoverTv:
        asked.add(call.namedArguments);
        return Future<SeerrDiscoverPage>.sync(() => answer(call.namedArguments[#page] as int? ?? 1));
    }
    return super.noSuchMethod(call);
  }
}

class _Jellyfin extends Fake implements MediaServerClient {}

SeerrDiscoverPage _twelve(int page, {int of = 1}) => SeerrDiscoverPage(
  page: page,
  totalPages: of,
  results: [
    for (var i = 1; i <= 12; i++)
      SeerrDiscoverItem(
        id: page * 100 + i,
        title: 'Titre ${page * 100 + i}',
        releaseDate: '2020-01-01',
        voteAverage: 7.5,
        mediaInfo: i == 1
            ? const SeerrMediaInfo(status: SeerrMediaStatus.available)
            : i == 2
            ? const SeerrMediaInfo(status: SeerrMediaStatus.pending)
            : null,
      ),
  ],
);

void main() {
  late _Seerr seerr;

  // La police des essais, bien plus large, ferait déborder ce qui tient.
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

  /// `setUpBottomNav` impose le téléphone : il faut demander la télé.
  void tele() {
    PlatformDetection.setTvMode(true);
    PlatformDetection.setInterfaceLayout(InterfaceLayout.tv);
    expect(PlatformDetection.isTV, isTrue);
  }

  setUp(() async {
    await setUpBottomNav();
    ThemeRegistry.setActiveById(ThemeRegistry.vjodId);
    ForYouService.instance.reset();
    seerr = _Seerr()..answer = _twelve;
    GetIt.instance
      ..registerLazySingletonAsync<SeerrRepository>(() async => seerr)
      ..registerSingleton<MediaServerClient>(_Jellyfin());
  });

  tearDown(() async {
    PlatformDetection.setTvMode(false);
    ForYouService.instance.reset();
    await tearDownBottomNav();
    ThemeRegistry.setActiveById('moonfin');
  });

  Future<void> settle(WidgetTester tester, [int times = 12]) async {
    for (var i = 0; i < times; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(1150, 647),
    String type = 'movie',
    String name = 'Films de Noël',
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
      navigatorObservers: [routeLifecycleObserver],
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(text)),
        child: child!,
      ),
      home: SeerrBrowseScreen(mediaType: type, filterName: name),
    ));
    await settle(tester);
  }

  String? focused() => FocusManager.instance.primaryFocus?.debugLabel;

  for (final type in ['movie', 'tv']) {
    testWidgets('$type : les affiches de l’onglet, et d’où vient chaque titre', (tester) async {
      await open(tester, type: type, size: const Size(1150, 900));
      Finder posters() => find.byType(type == 'tv' ? VjodShelfPoster : VjodFilmFrame);
      expect(posters(), findsWidgets);
      expect(find.text('Demandé'), findsWidgets);
      expect(find.text('★ 7,5 · 2020'), findsWidgets);
      bool dimmed(int i) => type == 'tv'
          ? tester.widget<VjodShelfPoster>(posters().at(i)).dimmed
          : tester.widget<VjodFilmFrame>(posters().at(i)).dimmed;
      expect([dimmed(0), dimmed(1), dimmed(2)], [false, true, true]);
    });
  }

  testWidgets('télécommande : du bouton Retour aux affiches, et retour', (tester) async {
    tele();
    await open(tester);
    expect(focused(), 'vjod_browse_back');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await settle(tester);
    expect(focused(), startsWith('vjod_poster'));
    final first = focused();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await settle(tester);
    expect(focused(), startsWith('vjod_poster'));
    expect(focused(), isNot(first));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await settle(tester);
    expect(focused(), first);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await settle(tester);
    expect(focused(), isNot(startsWith('vjod_poster')));
  });

  testWidgets('la suite arrive avant la fin, et la sélection ne bouge pas', (tester) async {
    tele();
    seerr.answer = (page) => _twelve(page, of: 3);
    await open(tester);
    final before = seerr.asked.length;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await settle(tester);
    expect(seerr.asked.length, greaterThan(before));
    expect(focused(), startsWith('vjod_poster 1'));
  });

  testWidgets('trier relit la liste dans l’ordre choisi, et le dit', (tester) async {
    await open(tester);
    await tester.tap(find.textContaining('Trier'));
    await settle(tester);
    await tester.tap(find.text('De A à Z'));
    await settle(tester);
    expect(seerr.asked.last[#sortBy], 'original_title.asc');
    expect(find.text('Trier : De A à Z'), findsOneWidget);
  });

  testWidgets('une lettre choisie dans « Plus » se voit, et s’enlève', (tester) async {
    await open(tester);
    await tester.tap(find.text('Plus'));
    await settle(tester);
    await tester.tap(find.text('Première lettre du titre'));
    await settle(tester);
    await tester.tap(find.text('A'));
    await settle(tester);
    expect(find.text('Plus : A'), findsOneWidget);
    // Aucun « Titre… » ne commence par A.
    expect(find.text('TOUT VOIR'), findsNothing);
    await tester.tap(find.text('Tout voir'));
    await settle(tester);
    expect(find.text('Plus'), findsOneWidget);
    expect(find.byType(VjodFilmFrame), findsWidgets);
  });

  testWidgets('« Demandé » et la première lettre s’enlèvent d’un seul appui', (tester) async {
    seerr.answer = (page) => SeerrDiscoverPage(
      page: 1,
      totalPages: 1,
      results: const [SeerrDiscoverItem(id: 1, title: 'Alpha')],
    );
    await open(tester);
    await tester.tap(find.text('Demandé'));
    await settle(tester);
    expect(find.byType(VjodFilmFrame), findsNothing);
    final before = seerr.asked.length;
    await tester.tap(find.text('Tout voir'));
    await settle(tester);
    expect(seerr.asked.length, before + 1);
    expect(find.byType(VjodFilmFrame), findsOneWidget);
  });

  testWidgets('service muet : on le dit, et « Réessayer » relit', (tester) async {
    tele();
    seerr.answer = (page) => throw StateError('coupure');
    await open(tester);
    expect(find.text('CE RAYON NE S’OUVRE PAS'), findsOneWidget);
    seerr.answer = _twelve;
    await tester.tap(find.text('Réessayer'));
    await settle(tester);
    expect(find.byType(VjodFilmFrame), findsWidgets);
    expect(focused(), 'vjod_browse_back');
  });

  testWidgets('la suite en panne : les affiches restent, et « Réessayer » la lit', (tester) async {
    seerr.answer = (page) => page == 1 ? _twelve(1, of: 2) : throw StateError('coupure');
    await open(tester, size: const Size(700, 1600));
    for (var i = 0; i < 4 && find.text('Réessayer').evaluate().isEmpty; i++) {
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
      await settle(tester);
    }
    expect(find.text('Réessayer'), findsOneWidget);
    seerr.answer = (page) => _twelve(page, of: 2);
    await tester.ensureVisible(find.text('Réessayer'));
    await tester.tap(find.text('Réessayer'));
    await settle(tester);
    expect(find.text('Réessayer'), findsNothing);
  });

  testWidgets('télécommande : « Réessayer » sous la liste garde la sélection', (tester) async {
    tele();
    seerr.answer = (page) => page == 1 ? _twelve(1, of: 2) : throw StateError('coupure');
    await open(tester);
    for (var i = 0; i < 6 && focused() != 'vjod_browse_more'; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await settle(tester);
    }
    expect(focused(), 'vjod_browse_more');
    final before = seerr.asked.length;
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(seerr.asked.length, before + 1);
    expect(focused(), 'vjod_browse_more');
  });

  testWidgets('télécommande : Retour remonte en haut, sur la première affiche', (tester) async {
    tele();
    await open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await settle(tester);
    final first = focused();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await settle(tester);
    expect(InlineBackInterceptor.handleBack(), isTrue);
    await settle(tester);
    expect(focused(), first);
  });

  for (final (name, size, text, language) in [
    ('Fold fermé', const Size(344, 850), 1.0, 'fr'),
    ('Fold fermé, gros texte, russe', const Size(344, 850), 1.6, 'ru'),
    ('Fold ouvert, gros texte', const Size(704, 845), 1.6, 'fr'),
    ('télé', const Size(1150, 647), 1.0, 'fr'),
    ('télé, gros texte, russe', const Size(1150, 647), 1.6, 'ru'),
    ('télé, très gros texte', const Size(1280, 720), 2.0, 'fr'),
  ]) {
    for (final type in ['movie', 'tv']) {
      testWidgets('$name, $type : rien ne déborde, même avec un long nom', (tester) async {
        if (name.startsWith('télé')) tele();
        await open(
          tester,
          size: size,
          type: type,
          name: 'Les films de super-héros à revoir en famille',
          text: text,
          language: language,
        );
        expect(tester.takeException(), isNull);
        expect(find.text('Titre 101'), findsOneWidget);
        // Le titre reste lisible.
        final title = find.textContaining('SUPER-HÉROS');
        expect(tester.getRect(title).height, greaterThan(14));
      });
    }
  }
}
