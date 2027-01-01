import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/data/services/background_service.dart';
import 'package:moonfin/data/services/vjod/vjod_collections.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/preference_constants.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/navigation/destinations.dart';
import 'package:moonfin/ui/navigation/tab_scroll_memory.dart';
import 'package:moonfin/ui/screens/browse/all_genres_screen.dart';
import 'package:moonfin/ui/screens/vjod/explorer_screen.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_rayon_tile.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:moonfin/util/vjod_rayon_art.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../bottom_nav/bottom_nav_fakes.dart';

class _Client extends Mock implements MediaServerClient {}

class _Items extends Mock implements ItemsApi {}

class _Images extends Mock implements ImageApi {}

void main() {
  test('les collections « [Smart] » du serveur ne répètent pas Explorer', () {
    final mars = DateTime(2027, 3, 10);
    expect(repeatsExplorer('Feel good [Smart]', mars), isTrue);
    expect(repeatsExplorer('Feel good', mars), isTrue);
    final theme = vjodCollections.firstWhere((c) => c.months.isEmpty).title(true);
    expect(repeatsExplorer('$theme [Smart]', mars), isTrue);
    expect(repeatsExplorer('28… plus tard - Saga', mars), isFalse);
    expect(repeatsExplorer('Ma liste [Smart]', mars), isFalse);
    // Hors saison, le rayon n'est pas là : la collection reste.
    final saison = vjodCollections.firstWhere((c) => c.months.contains(10));
    expect(repeatsExplorer('${saison.title(true)} [Smart]', mars), isFalse);
    expect(repeatsExplorer('${saison.title(true)} [Smart]', DateTime(2027, 10, 10)), isTrue);
    expect(serverCollectionName('Ma liste [Smart]'), 'Ma liste');
  });

  group('les dessins', () {
    test('chaque rayon sans logo a le sien, et le fichier est là', () {
      for (final c in vjodCollections) {
        if (c.family == VjodFamily.platforms || c.family == VjodFamily.studios) continue;
        final art = vjodCollectionArt(c.id);
        expect(art, isNotNull, reason: 'pas de dessin pour ${c.id}');
        expect(File(art!).existsSync(), isTrue, reason: '$art manque');
      }
      expect(File(vjodAllGenresArt).existsSync(), isTrue);
      expect(File(vjodBooksMusicArt).existsSync(), isTrue);
    });

    test('un genre trouve son dessin en français comme en anglais', () {
      for (final nom in const [
        'Action', 'Adventure', 'Animation', 'Comedy', 'Drama', 'Romance', 'Crime',
        'Thriller', 'Science Fiction', 'Fantasy', 'Horror', 'Mystery', 'Documentary',
        'History', 'War', 'Western', 'Family', 'Music', 'Comédie', 'Policier', 'Suspense',
        'Action & Adventure', 'Sci-Fi & Fantasy', 'War & Politics',
      ]) {
        final art = vjodGenreArt(nom);
        expect(art, isNotNull, reason: 'pas de dessin pour $nom');
        expect(File(art!).existsSync(), isTrue, reason: '$art manque');
      }
      expect(vjodGenreArt('Téléréalité'), isNull);
    });

    test('aucun dessin livré ne sert à rien', () {
      final servis = {
        vjodAllGenresArt,
        vjodBooksMusicArt,
        for (final c in vjodCollections) ?vjodCollectionArt(c.id),
        for (final g in const [
          'Action', 'Aventure', 'Animation', 'Comédie', 'Romance', 'Fantastique', 'Mystère',
          'Documentaire', 'Histoire', 'Guerre', 'Western', 'Musique', 'Science', 'Voyage',
        ])
          ?vjodGenreArt(g),
      };
      final livres = {
        for (final f in Directory('assets/explorer').listSync()) f.path.replaceAll(r'\', '/'),
      };
      expect(livres.difference(servis), isEmpty);
    });
  });

  test('le rayon du moment suit la saison, puis change chaque jour', () {
    expect(vjodRayonDuMoment(DateTime(2026, 12, 24)).id, 'christmas');
    expect(vjodRayonDuMoment(DateTime(2026, 10, 31)).id, 'halloween');
    final semaine = {
      for (var j = 1; j <= 7; j++) vjodRayonDuMoment(DateTime(2027, 3, j)).id,
    };
    expect(semaine.length, greaterThan(4));
    expect(vjodRayonDuMoment(DateTime(2027, 3, 2, 8)).id, vjodRayonDuMoment(DateTime(2027, 3, 2, 23)).id);
  });

  Future<void> pose(WidgetTester tester, Widget tuile) => tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: Align(alignment: Alignment.topLeft, child: tuile)),
    ),
  );

  testWidgets('un nom très long ne déborde pas, et la tuile garde sa taille', (tester) async {
    await pose(
      tester,
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
        child: VjodRayonTile(
          width: 160,
          height: 96,
          scale: 0.9,
          title: 'Le meilleur du cinéma français des origines à nos jours',
          subtitle: 'Le rayon du moment',
          art: vjodAllGenresArt,
          onTap: () {},
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    // L'anneau de sélection est compris dedans : la rangée ne le coupe pas.
    expect(tester.getSize(find.byType(VjodRayonTile)), const Size(160, 96));
  });

  testWidgets('OK ouvre le rayon, et son nom est annoncé', (tester) async {
    final poignee = tester.ensureSemantics();
    var ouvert = 0;
    await pose(
      tester,
      VjodRayonTile(width: 240, height: 140, scale: 1, title: 'Zombies', autofocus: true, onTap: () => ouvert++),
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    expect(ouvert, 1);
    await tester.tap(find.byType(VjodRayonTile));
    expect(ouvert, 2);
    expect(find.bySemanticsLabel('Zombies'), findsOneWidget);
    poignee.dispose();
  });

  for (final tele in [true, false]) {
    testWidgets(tele ? 'la télécommande arrive sur le premier genre, pas sur la maison' : 'au doigt, aucun genre n’est encadré d’avance', (tester) async {
    PlatformDetection.setTvMode(tele);
    addTearDown(() => PlatformDetection.setTvMode(false));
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
    final items = _Items();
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
      // Le serveur répond après la première image de l'écran.
    ).thenAnswer((_) => Future.delayed(const Duration(milliseconds: 400), () => {
      'TotalRecordCount': 2,
      'Items': [
        for (final nom in ['Action', 'Drama'])
          {'Id': nom, 'Name': nom, 'Type': 'Genre', 'MovieCount': 3, 'SeriesCount': 0},
      ],
    }));
    GetIt.instance
      ..registerSingleton<UserPreferences>(UserPreferences(store))
      ..registerSingleton<BackgroundService>(BackgroundService())
      ..registerSingleton<MediaServerClient>(client);
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(
      locale: Locale('fr'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: AllGenresScreen(),
    ));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Action'), findsOneWidget);
    final choisi = FocusManager.instance.primaryFocus!.context!;
    expect(
      find.descendant(of: find.byWidget(choisi.widget), matching: find.text('Action')),
      tele ? findsOneWidget : isNot(findsOneWidget),
    );
  });
  }

  for (final (famille, titre) in [
    (VjodFamily.themes, 'Thèmes'),
    (VjodFamily.studios, 'Studios'),
    (VjodFamily.world, 'Tour du monde'),
  ]) {
    testWidgets('Explorer s’ouvre sur « $titre » quand on le demande', (tester) async {
      final (:prefs, playback: _) = await setUpBottomNav();
      await prefs.set(UserPreferences.navbarPosition, NavbarPosition.left);
      ThemeRegistry.setActiveById(ThemeRegistry.vjodId);
      PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
      PlatformDetection.setTvMode(true);
      TabScrollMemory.clear();
      // La page avait été laissée ailleurs.
      TabScrollMemory.remember('explorer', 300);
      addTearDown(() async {
        PlatformDetection.setTvMode(false);
        ThemeRegistry.setActiveById(ThemeRegistry.moonfinId);
        TabScrollMemory.clear();
        await tearDownBottomNav();
      });
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final router = GoRouter(
        initialLocation: ExplorerScreen.routeFor(famille),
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
      final y = tester.getTopLeft(find.text(titre)).dy;
      expect(y, inInclusiveRange(50, 640));
      // La sélection est dans cette famille, juste sous son titre.
      final choisi = FocusManager.instance.primaryFocus!.context!.findRenderObject()! as RenderBox;
      final haut = choisi.localToGlobal(Offset.zero).dy;
      expect(haut, inInclusiveRange(y, y + 90));
      expect(haut + choisi.size.height, lessThanOrEqualTo(721));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    });
  }
}
