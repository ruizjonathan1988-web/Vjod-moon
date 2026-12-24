// Parcourir : le tri proposé est celui qu'on voit, et la suite de la liste ne
// se redemande pas sans fin.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin/data/repositories/seerr_repository.dart';
import 'package:moonfin/data/services/seerr/for_you_service.dart';
import 'package:moonfin/data/services/seerr/seerr_api_models.dart';
import 'package:moonfin/data/services/vjod/vjod_collection_service.dart';
import 'package:moonfin/data/services/vjod/vjod_collections.dart';
import 'package:moonfin/data/viewmodels/seerr_browse_view_model.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/ui/screens/seerr/seerr_browse_screen.dart';
import 'package:moonfin/ui/widgets/media_card.dart';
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
      case #keywordId:
        return Future<int?>.value(9);
      case #getGenreSliderMovies || #getGenreSliderTv:
        return Future.value(<SeerrGenre>[]);
      case #getLanguages:
        return Future.value(<SeerrLanguage>[]);
      case #discoverMovies || #discoverTv:
        asked.add(call.namedArguments);
        final page = call.namedArguments[#page] as int? ?? 1;
        return Future<SeerrDiscoverPage>.sync(() => answer(page));
    }
    return super.noSuchMethod(call);
  }
}

class _Jellyfin extends Fake implements MediaServerClient {}

SeerrDiscoverPage _one(int page, {int of = 1, int? status}) =>
    SeerrDiscoverPage(
      page: page,
      totalPages: of,
      results: [
        SeerrDiscoverItem(
          id: page,
          title: 'Film $page',
          mediaInfo: status == null ? null : SeerrMediaInfo(status: status),
        ),
      ],
    );

void main() {
  late _Seerr seerr;

  setUp(() async {
    await setUpBottomNav();
    ForYouService.instance.reset();
    VjodCollectionService.clearCache();
    seerr = _Seerr()..answer = _one;
    GetIt.instance
      ..registerLazySingletonAsync<SeerrRepository>(() async => seerr)
      ..registerSingleton<MediaServerClient>(_Jellyfin());
  });

  tearDown(() async {
    ForYouService.instance.reset();
    await tearDownBottomNav();
  });

  Future<void> wait(WidgetTester tester, [int tenths = 20]) async {
    // La police des essais, plus haute que la vraie, déborde des cartes.
    final report = FlutterError.onError;
    FlutterError.onError = (details) {
      if (!'${details.exception}'.contains('overflowed')) report?.call(details);
    };
    try {
      for (var i = 0; i < tenths; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    } finally {
      FlutterError.onError = report;
    }
  }

  Future<AppLocalizations> open(WidgetTester tester, Widget screen) async {
    usePhoneView(tester, size: const Size(1400, 1600));
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('fr'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: screen,
      ),
    );
    await wait(tester);
    return AppLocalizations.of(tester.element(find.byType(Scaffold).first));
  }

  testWidgets('dans une collection, aucun tri n’est coché avant d’en choisir '
      'un, et « Popularité » trie par popularité', (tester) async {
    final collection = vjodCollections.firstWhere(
      (c) => c.query.mediaType == 'movie' && !c.readyOnly,
    );
    await open(
      tester,
      SeerrBrowseScreen(
        mediaType: 'movie',
        filterType: vjodFilterType,
        filterId: collection.id,
      ),
    );
    await tester.tap(find.byIcon(Icons.sort).first);
    await wait(tester, 5);
    expect(find.byIcon(Icons.arrow_downward), findsNothing);
    final before = seerr.asked.length;
    await tester.tap(find.text('Popularity'));
    await wait(tester);
    expect(seerr.asked.length, greaterThan(before));
    expect(
      seerr.asked.skip(before).map((a) => a[#sortBy]),
      everyElement('popularity.desc'),
    );

    // Choisi, il est coché, et un second appui l'inverse.
    await tester.tap(find.byIcon(Icons.sort).first);
    await wait(tester, 5);
    expect(find.byIcon(Icons.arrow_downward), findsOneWidget);
    await tester.tap(find.text('Popularity'));
    await wait(tester);
    expect(seerr.asked.last[#sortBy], 'popularity.asc');
  });

  testWidgets('la suite en panne : dit une fois, et « Réessayer » la lit', (
    tester,
  ) async {
    seerr.answer = (page) =>
        page <= 6 ? _one(page, of: 7) : throw StateError('coupure');
    final l10n = await open(tester, const SeerrBrowseScreen(mediaType: 'movie'));
    expect(find.byType(MediaCard), findsNWidgets(6));
    expect(seerr.asked, hasLength(7));
    expect(find.text(l10n.retry), findsOneWidget);

    seerr.answer = (page) => _one(page, of: 7);
    await tester.tap(find.text(l10n.retry));
    await wait(tester);
    expect(find.byType(MediaCard), findsNWidgets(7));
    expect(find.text(l10n.retry), findsNothing);
  });

  testWidgets('la suite en panne sur une longue liste : défiler ne la '
      'redemande pas', (tester) async {
    seerr.answer = (page) => page == 1
        ? SeerrDiscoverPage(
            page: 1,
            totalPages: 3,
            results: [
              for (var i = 0; i < 80; i++)
                SeerrDiscoverItem(id: i + 1, title: 'Film $i'),
            ],
          )
        : throw StateError('coupure');
    final l10n = await open(tester, const SeerrBrowseScreen(mediaType: 'movie'));
    final grid = find.byType(CustomScrollView);
    for (var i = 0; i < 6; i++) {
      await tester.drag(grid, const Offset(0, -900));
      await wait(tester, 3);
    }
    expect(find.text(l10n.retry), findsOneWidget);
    expect(seerr.asked, hasLength(2));
    await tester.drag(grid, const Offset(0, 200));
    await wait(tester, 3);
    await tester.drag(grid, const Offset(0, -200));
    await wait(tester, 3);
    expect(seerr.asked, hasLength(2));
  });

  testWidgets('presque rien ne convient : la lecture s’arrête et propose la '
      'suite', (tester) async {
    // Un seul film demandé, au début d'un très long catalogue.
    seerr.answer = (page) => _one(page, of: 500, status: page == 1 ? 2 : null);
    final l10n = await open(tester, const SeerrBrowseScreen(mediaType: 'movie'));
    await tester.tap(find.text(l10n.seerrRequestedStatus).first);
    final before = seerr.asked.length;
    await wait(tester, 40);
    expect(find.byType(MediaCard), findsOneWidget);
    // Six pages d'abord, puis cinq fois six.
    expect(seerr.asked.length - before, lessThanOrEqualTo(36));
    final read = seerr.asked.length;
    await tester.tap(find.text(l10n.showMore));
    await wait(tester);
    expect(seerr.asked.length, read + 6);
  });

  test('« Demandés » ne garde pas une demande annulée', () async {
    seerr.answer = (page) => _one(page, status: SeerrMediaStatus.pending);
    ForYouService.instance.forgetRequested('movie', 1);
    final vm = SeerrBrowseViewModel(seerr, mediaType: 'movie');
    addTearDown(vm.dispose);
    vm.setFilter(SeerrBrowseFilter.requested);
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(vm.state.isLoading, isFalse);
    expect(vm.state.items, isEmpty);
  });
}
