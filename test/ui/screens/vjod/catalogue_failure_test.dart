import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moonfin/data/repositories/seerr_repository.dart';
import 'package:moonfin/data/services/seerr/for_you_service.dart';
import 'package:moonfin/data/services/seerr/seerr_api_models.dart';
import 'package:moonfin/data/services/vjod/ma_tv.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/preference_constants.dart';
import 'package:moonfin/preference/seerr_preferences.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/screens/seerr/bientot_screen.dart';
import 'package:moonfin/ui/screens/vjod/catalogue_screen.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_shelf.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_widgets.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:server_core/server_core.dart';

import '../../widgets/bottom_nav/bottom_nav_fakes.dart';

/// Un Seerr qui a un film en tête ([hasTitle]), et un film et une série qui
/// sortent bientôt ; [upcomingDown] : les films à venir ne répondent pas.
class _Seerr extends Fake implements SeerrRepository {
  bool hasTitle = true;
  bool upcomingDown = false;

  /// Seerr répond, mais n'annonce rien.
  bool upcomingEmpty = false;

  /// La suite de la liste (« Voir plus ») ne répond pas ; a un film de plus.
  bool moreDown = false;
  bool hasMore = false;
  int moreOnServer = 0;
  int toAsk = 0;

  /// Ces films-là sont déjà sur le serveur : de grandes affiches.
  bool ready = false;
  bool asked = false;

  @override
  bool get isAvailable => true;

  @override
  Future<void> ensureInitialized({bool force = false}) async {}

  @override
  dynamic noSuchMethod(Invocation call) {
    final first = (call.namedArguments[#page] ?? 1) == 1;
    switch (call.memberName) {
      case #discoverMovies:
        if (!first && moreDown) {
          return Future<SeerrDiscoverPage>.error(StateError('coupure'));
        }
        return Future.value(
          SeerrDiscoverPage(
            results: [
              if (first && hasTitle)
                SeerrDiscoverItem(
                  id: 1,
                  title: 'Film en tête',
                  mediaInfo: asked ? const SeerrMediaInfo(status: 2) : null,
                ),
              if (first)
                for (var i = 0; i < toAsk; i++)
                  SeerrDiscoverItem(
                    id: 500 + i,
                    title: 'Film demandable $i',
                    mediaInfo: ready ? const SeerrMediaInfo(status: 5) : null,
                  ),
              if (!first && hasMore)
                const SeerrDiscoverItem(id: 4, title: 'Film de la suite'),
              if (!first)
                for (var i = 0; i < moreOnServer; i++)
                  SeerrDiscoverItem(
                    id: 100 + i,
                    title: 'Film du serveur $i',
                    mediaInfo: const SeerrMediaInfo(status: 5),
                  ),
            ],
          ),
        );
      case #discoverTv:
        return Future.value(
          SeerrDiscoverPage(
            results: [
              if (first)
                for (var i = 0; i < 12; i++)
                  SeerrDiscoverItem(id: 900 + i, name: 'Série $i'),
            ],
          ),
        );
      case #getUpcomingMovies:
        if (upcomingDown) {
          return Future<SeerrDiscoverPage>.error(StateError('coupure'));
        }
        return Future.value(
          SeerrDiscoverPage(
            results: [
              if (first && !upcomingEmpty)
                const SeerrDiscoverItem(
                  id: 2,
                  title: 'Film à venir',
                  releaseDate: '2099-01-02',
                ),
            ],
          ),
        );
      case #getUpcomingTv:
        return Future.value(
          SeerrDiscoverPage(
            results: [
              if (first && !upcomingEmpty)
                const SeerrDiscoverItem(
                  id: 3,
                  name: 'Série à venir',
                  firstAirDate: '2099-01-01',
                ),
            ],
          ),
        );
    }
    return super.noSuchMethod(call);
  }
}

/// Un Jellyfin qui ne dit rien de Ma TV, et compte les demandes.
class _Jellyfin extends Fake implements MediaServerClient {
  int asked = 0;

  @override
  ItemsApi get itemsApi {
    asked++;
    throw StateError('rien');
  }
}

/// Une chaîne qui passe le film [title] en ce moment.
Map<String, Object> _channel(String id, String title) {
  final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  return {
    'id': id,
    'num': 1,
    'name': 'Ciné $id',
    'now': {'t': title, 's': now - 600, 'e': now + 6000, 'c': 'Film'},
  };
}

void main() {
  late _Seerr seerr;
  late bool maTvDown;

  /// Les chaînes de Ma TV ; aucune catégorie tant qu'il n'y en a pas.
  late List<Map<String, Object>> channels;
  late bool replayDown;
  late int replayAsked;

  setUp(() async {
    await setUpBottomNav();
    seerr = _Seerr();
    GetIt.instance.registerLazySingletonAsync<SeerrRepository>(
      () async => seerr,
    );
    MaTvClient.forgetCache();
    ForYouService.instance.reset();
    maTvDown = false;
    channels = [];
    replayDown = false;
    replayAsked = 0;
  });

  tearDown(tearDownBottomNav);

  Future<http.Response> maTv(http.Request request) async {
    final isReplay = request.url.path == '/tv/api/replay/page';
    if (isReplay) replayAsked++;
    if (maTvDown || (isReplay && replayDown)) return http.Response('', 500);
    final body = switch (request.url.path) {
      '/tv/api/replay/page' => {
        'rows': [
          {
            'id': 'cinema',
            'title': 'Cinema',
            'items': [
              {
                'id': 'r1',
                'chan': 'arte',
                'show': 'Le film du replay',
                'cat': 'Cinema',
                'dur': 6000,
              },
            ],
          },
        ],
      },
      '/tv/api/cats' => {
        'cats': [
          if (channels.isNotEmpty)
            {'id': 't:Cinema', 'label': 'Cinéma', 'kind': 'theme', 'n': 2},
        ],
      },
      '/tv/api/chans' => {'chans': channels},
      _ => <String, Object>{},
    };
    return http.Response(
      jsonEncode(body),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(
    WidgetTester tester, [
    Widget screen = const CatalogueScreen(isTv: false),
    Size? size,
  ]) async {
    usePhoneView(tester);
    if (size != null) {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
    }
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('fr'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: screen,
      ),
    );
    await settle(tester);
  }

  /// Choisit un filtre, en vue ou rangé dans « Plus ».
  Future<void> pick(WidgetTester tester, String filter) async {
    final shown = find.descendant(
      of: find.byType(VjodSegmented),
      matching: find.text(filter),
    );
    if (shown.evaluate().isNotEmpty) {
      await tester.tap(shown);
    } else {
      await tester.tap(find.text('Plus'));
      await settle(tester);
      await tester.tap(find.text(filter).last);
    }
    await settle(tester);
  }

  Future<void> useMaTv() async {
    await GetIt.instance<SeerrPreferences>().setVjodTvSourcesJson(
      jsonEncode({'url': 'http://ma-tv.test', 'key': 'cle'}),
    );
    // Aucune affiche : elles demanderaient aussi le catalogue de Ma TV.
    seerr.hasTitle = false;
  }

  /// Quatre minutes plus tard : la page relit la télé d'elle-même.
  Future<void> later(WidgetTester tester) async {
    MaTvClient.forgetCache();
    await tester.pump(const Duration(minutes: 4, seconds: 1));
    await settle(tester);
  }

  testWidgets('Séries : cinq de front, la même marge des deux côtés', (
    tester,
  ) => http.runWithClient(() async {
    await GetIt.instance<UserPreferences>().set(
      UserPreferences.navbarPosition,
      NavbarPosition.top,
    );
    await open(
      tester,
      const CatalogueScreen(isTv: true),
      const Size(1000, 1200),
    );
    final cards = find.byType(VjodShelfPoster);
    final art = [
      for (var i = 0; i < cards.evaluate().length; i++)
        tester.getRect(find.descendant(
          of: cards.at(i),
          matching: find.byKey(const ValueKey('affiche')),
        )),
    ];
    final row = art.where((r) => r.top == art.first.top).toList();
    expect(row, hasLength(5));
    expect(1000 - row.last.right, closeTo(row.first.left, 0.5));
    await tester.pumpWidget(const SizedBox());
  }, () => MockClient(maTv)));

  testWidgets('Ma TV qui ne répond pas ne passe pas pour une soirée sans film', (
    tester,
  ) => http.runWithClient(() async {
    await GetIt.instance<SeerrPreferences>().setVjodTvSourcesJson(
      jsonEncode({'url': 'http://ma-tv.test', 'key': 'cle'}),
    );
    // Aucune affiche : elles demanderaient aussi le catalogue de Ma TV.
    seerr.hasTitle = false;
    maTvDown = true;
    await open(tester);
    await pick(tester, 'Télé et replay');
    expect(find.text('Ma TV ne répond pas pour le moment.'), findsOneWidget);

    maTvDown = false;
    await tester.tap(find.text('Réessayer'));
    await settle(tester);
    expect(find.text('Ma TV ne répond pas pour le moment.'), findsNothing);
    expect(find.text('Le film du replay'), findsWidgets);
  }, () => MockClient(maTv)));

  testWidgets('« Bientôt » est redemandé quand on revient sur le filtre', (
    tester,
  ) => http.runWithClient(() async {
    seerr.upcomingDown = true;
    await open(tester);
    await pick(tester, 'Bientôt');
    expect(find.text('Réessayer'), findsOneWidget);

    seerr.upcomingDown = false;
    await pick(tester, 'Tout');
    await pick(tester, 'Bientôt');
    expect(find.text('Film à venir'), findsWidgets);
    expect(find.text('Réessayer'), findsNothing);
  }, () => MockClient(maTv)));

  testWidgets('une page en échec ne vide plus le calendrier de Bientôt', (
    tester,
  ) => http.runWithClient(() async {
    seerr.upcomingDown = true;
    await open(tester, const BientotScreen());
    expect(find.text('Série à venir'), findsOneWidget);
    expect(find.text('Film à venir'), findsNothing);

    seerr.upcomingDown = false;
    await tester.tap(find.text('Réessayer'));
    await settle(tester);
    expect(find.text('Film à venir'), findsOneWidget);
    expect(find.text('Réessayer'), findsNothing);
  }, () => MockClient(maTv)));

  testWidgets('rien à venir : c’est dit, dans le calendrier et dans Films', (
    tester,
  ) => http.runWithClient(() async {
    seerr.upcomingEmpty = true;
    await open(tester, const BientotScreen());
    expect(find.text('Rien à venir pour le moment.'), findsOneWidget);
    expect(find.text('Réessayer'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await open(tester);
    await pick(tester, 'Bientôt');
    expect(find.text('Rien à venir pour le moment.'), findsOneWidget);
    expect(find.text('Tout le calendrier'), findsOneWidget);
  }, () => MockClient(maTv)));

  testWidgets('« Voir plus » sans réponse le dit, garde la liste et repart', (
    tester,
  ) => http.runWithClient(() async {
    await open(tester);
    seerr.moreDown = true;
    await tester.ensureVisible(find.text('Voir plus'));
    await tester.tap(find.text('Voir plus'));
    await settle(tester);
    expect(
      find.text('Impossible de joindre Seerr pour le moment.'),
      findsOneWidget,
    );
    expect(find.text('Voir plus'), findsNothing);
    expect(find.text('Film en tête'), findsWidgets);

    seerr
      ..moreDown = false
      ..hasMore = true;
    await tester.ensureVisible(find.text('Réessayer'));
    await tester.tap(find.text('Réessayer'));
    await settle(tester);
    expect(find.text('Réessayer'), findsNothing);
    expect(find.text('Film de la suite'), findsWidgets);
  }, () => MockClient(maTv)));

  // Les films du serveur se rangent au-dessus : l'affiche choisie part trop
  // loin de l'écran pour être construite.
  testWidgets('la télécommande garde une affiche quand la sienne part au loin', (
    tester,
  ) => http.runWithClient(() async {
    PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
    PlatformDetection.setTvMode(true);
    addTearDown(() => PlatformDetection.setTvMode(false));
    await GetIt.instance<UserPreferences>().set(
      UserPreferences.navbarPosition,
      NavbarPosition.left,
    );
    seerr
      ..toAsk = 60
      ..moreOnServer = 200;
    await open(tester, const CatalogueScreen(isTv: false), const Size(960, 540));
    final more = tester
        .widget<VjodFocusable>(
          find.ancestor(
            of: find.text('Voir plus', skipOffstage: false),
            matching: find.byType(VjodFocusable, skipOffstage: false),
          ),
        )
        .onTap!;
    for (var i = 0; i < 5; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await settle(tester);
    }
    // Cinq rangées plus bas, sans sauter jusqu'à « Voir plus ».
    expect(FocusManager.instance.primaryFocus!.debugLabel, 'affiche 524');
    more();
    await settle(tester);
    final focus = FocusManager.instance.primaryFocus!;
    expect(
      focus.context!.findAncestorWidgetOfExactType<VjodFilmFrame>(),
      isNotNull,
    );
    expect(focus.rect.top, inInclusiveRange(0, 540));
  }, () => MockClient(maTv)));

  for (final width in [344.0, 360.0, 390.0, 390.4, 412.0, 467.0]) {
    testWidgets('téléphone de $width : trois affiches par ligne, sans trou au milieu', (
      tester,
    ) => http.runWithClient(() async {
      seerr
        ..toAsk = 9
        ..ready = true;
      await open(tester, const CatalogueScreen(isTv: false), Size(width, 850));
      final posters = find.byType(VjodFilmFrame);
      final tops = tester.getTopLeft(posters.first).dy;
      final line = [
        for (final e in posters.evaluate())
          tester.getRect(find.byWidget(e.widget)),
      ].where((r) => r.top == tops).toList();
      expect(line, hasLength(3));
      expect(line[1].left - line[0].right, lessThan(line[0].width / 2));
      expect(tester.takeException(), isNull);
    }, () => MockClient(maTv)));
  }

  testWidgets('une demande faite sur la fiche se voit sur l’affiche au retour', (
    tester,
  ) => http.runWithClient(() async {
    await open(tester);
    await pick(tester, 'Bientôt');
    Finder on(String label) => find.descendant(
      of: find.byType(VjodFilmFrame),
      matching: find.text(label),
    );
    expect(on('À demander'), findsOneWidget);

    // La fiche s'ouvre par-dessus, le film y est demandé, puis Retour.
    final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
    navigator.push(
      MaterialPageRoute<void>(builder: (_) => const SizedBox.expand()),
    );
    await settle(tester);
    ForYouService.instance.markRequested('movie', 2, requestId: 9);
    navigator.pop();
    await settle(tester);
    expect(on('Demandé'), findsOneWidget);
    expect(on('À demander'), findsNothing);

    // Demande annulée : de nouveau à demander.
    ForYouService.instance.forgetRequest(9);
    await settle(tester);
    expect(on('À demander'), findsOneWidget);
  }, () => MockClient(maTv)));

  testWidgets('demande annulée, dans une liste qui la disait déjà : à demander', (
    tester,
  ) => http.runWithClient(() async {
    seerr.asked = true;
    await open(tester);
    Finder on(String label) => find.descendant(
      of: find.byType(VjodFilmFrame),
      matching: find.text(label),
    );
    expect(on('Demandé'), findsOneWidget);
    ForYouService.instance.forgetRequested('movie', 1);
    await settle(tester);
    expect(on('Demandé'), findsNothing);
  }, () => MockClient(maTv)));

  testWidgets('la télé du moment est relue, sans un mot si Ma TV se tait', (
    tester,
  ) => http.runWithClient(() async {
    await useMaTv();
    channels = [_channel('a', 'Film de 20 h')];
    await open(tester);
    await pick(tester, 'Télé et replay');
    expect(find.text('Film de 20 h'), findsWidgets);

    channels = [_channel('a', 'Film de 22 h')];
    await later(tester);
    expect(find.text('Film de 20 h'), findsNothing);
    expect(find.text('Film de 22 h'), findsWidgets);

    maTvDown = true;
    await later(tester);
    expect(find.text('Film de 22 h'), findsWidgets);
    expect(find.text('Le film du replay'), findsWidgets);
    expect(find.text('Réessayer'), findsNothing);
  }, () => MockClient(maTv)));

  testWidgets('une relecture ne bouge rien sous la télécommande', (
    tester,
  ) => http.runWithClient(() async {
    await useMaTv();
    channels = [_channel('a', 'Film un'), _channel('b', 'Film deux')];
    await open(tester);
    await pick(tester, 'Télé et replay');
    final focus = Focus.of(tester.element(find.text('Film deux').first));
    focus.requestFocus();
    await settle(tester);

    channels = [_channel('c', 'Film trois'), _channel('b', 'Film quatre')];
    await later(tester);
    expect(focus.hasPrimaryFocus, isTrue);
    expect(find.text('Film un'), findsWidgets);
    expect(find.text('Film trois'), findsNothing);
    // La même carte, à la même place, avec ce qui y passe maintenant.
    expect(
      Focus.of(tester.element(find.text('Film quatre').first)),
      same(focus),
    );

    focus.unfocus();
    await later(tester);
    expect(find.text('Film un'), findsNothing);
    expect(find.text('Film trois'), findsWidgets);
  }, () => MockClient(maTv)));

  testWidgets('sous un film, plus rien n\'est demandé, sauf une fois au retour', (
    tester,
  ) => http.runWithClient(() async {
    await useMaTv();
    await open(tester);
    expect(replayAsked, 1);

    final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
    navigator.push(
      MaterialPageRoute<void>(builder: (_) => const SizedBox.expand()),
    );
    await settle(tester);
    for (var i = 0; i < 5; i++) {
      await later(tester);
    }
    expect(replayAsked, 1);

    navigator.pop();
    await settle(tester);
    expect(replayAsked, 2);
  }, () => MockClient(maTv)));

  testWidgets('sans Ma TV dans la maison : pas de panne annoncée, rien de redemandé', (
    tester,
  ) => http.runWithClient(() async {
    final jellyfin = _Jellyfin();
    GetIt.instance.registerSingleton<MediaServerClient>(jellyfin);
    await open(tester);
    expect(find.text('Réessayer'), findsNothing);
    await pick(tester, 'Télé et replay');
    expect(
      find.text(
        'Ma TV n\'est pas configurée sur cet appareil pour le moment.',
      ),
      findsOneWidget,
    );
    expect(find.text('Ma TV ne répond pas pour le moment.'), findsNothing);

    final asked = jellyfin.asked;
    for (var i = 0; i < 5; i++) {
      await later(tester);
    }
    expect(jellyfin.asked, asked);
    expect(replayAsked, 0);
  }, () => MockClient(maTv)));

  testWidgets('le replay muet : les chaînes restent, la liste se dit incomplète', (
    tester,
  ) => http.runWithClient(() async {
    await useMaTv();
    channels = [_channel('a', 'Film du soir')];
    replayDown = true;
    await open(tester);
    await pick(tester, 'Télé et replay');
    expect(find.text('Film du soir'), findsWidgets);
    expect(
      find.text('Ma TV n\'a pas tout donné : liste incomplète.'),
      findsOneWidget,
    );

    replayDown = false;
    await tester.tap(find.text('Réessayer'));
    await settle(tester);
    expect(find.text('Réessayer'), findsNothing);
    expect(find.text('Le film du replay'), findsWidgets);
  }, () => MockClient(maTv)));
}
