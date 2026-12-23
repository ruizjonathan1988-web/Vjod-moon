import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moonfin/data/repositories/seerr_repository.dart';
import 'package:moonfin/data/services/seerr/seerr_api_models.dart';
import 'package:moonfin/data/services/vjod/ma_tv.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/seerr_preferences.dart';
import 'package:moonfin/ui/screens/seerr/bientot_screen.dart';
import 'package:moonfin/ui/screens/vjod/catalogue_screen.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_widgets.dart';

import '../../widgets/bottom_nav/bottom_nav_fakes.dart';

/// Un Seerr qui a un film en tête ([hasTitle]), et un film et une série qui
/// sortent bientôt ; [upcomingDown] : les films à venir ne répondent pas.
class _Seerr extends Fake implements SeerrRepository {
  bool hasTitle = true;
  bool upcomingDown = false;

  @override
  bool get isAvailable => true;

  @override
  Future<void> ensureInitialized({bool force = false}) async {}

  @override
  dynamic noSuchMethod(Invocation call) {
    final first = (call.namedArguments[#page] ?? 1) == 1;
    switch (call.memberName) {
      case #discoverMovies:
        return Future.value(
          SeerrDiscoverPage(
            results: [
              if (first && hasTitle)
                const SeerrDiscoverItem(id: 1, title: 'Film en tête'),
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
              if (first)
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
              if (first)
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

void main() {
  late _Seerr seerr;
  late bool maTvDown;

  setUp(() async {
    await setUpBottomNav();
    seerr = _Seerr();
    GetIt.instance.registerLazySingletonAsync<SeerrRepository>(
      () async => seerr,
    );
    MaTvClient.forgetCache();
    maTvDown = false;
  });

  tearDown(tearDownBottomNav);

  Future<http.Response> maTv(http.Request request) async {
    if (maTvDown) return http.Response('', 500);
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
      '/tv/api/cats' => {'cats': <Object>[]},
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
  ]) async {
    usePhoneView(tester);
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

  Future<void> pick(WidgetTester tester, String filter) async {
    await tester.tap(
      find.descendant(
        of: find.byType(VjodSegmented),
        matching: find.text(filter),
      ),
    );
    await settle(tester);
  }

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
    expect(find.text('Film à venir'), findsOneWidget);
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
}
