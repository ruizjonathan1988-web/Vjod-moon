// Demandes et Problèmes : un refus est dit, un commentaire refusé reste dans
// son champ, et la liste relue garde sa longueur.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin/data/repositories/seerr_repository.dart';
import 'package:moonfin/data/services/seerr/for_you_service.dart';
import 'package:moonfin/data/services/seerr/seerr_api_models.dart';
import 'package:moonfin/data/services/seerr/seerr_error.dart';
import 'package:moonfin/data/viewmodels/seerr_requests_view_model.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/seerr_preferences.dart';
import 'package:moonfin/ui/screens/seerr/seerr_requests_screen.dart';
import 'package:server_core/server_core.dart';

import '../../widgets/bottom_nav/bottom_nav_fakes.dart';

const _issue = SeerrIssue(id: 3, issueType: 1, status: 1);

class _Seerr extends Fake implements SeerrRepository {
  bool refuses = true;
  int comments = 0;
  int total = 1;

  /// Les demandes refusées il y a longtemps, que « Toutes » cache.
  Set<int> oldDeclined = {};

  /// Les demandes du titre, telles que sa fiche les donne.
  List<SeerrRequest> ofTitle = [];

  /// Retient la réponse aux demandes, tant qu'il est là.
  Completer<void>? hold;

  Future<T> _answer<T>(T value) => refuses
      ? Future.error(
          const SeerrRequestException(
            SeerrRequestErrorKind.unknown,
            'Radarr ne répond pas',
          ),
        )
      : Future.value(value);

  @override
  bool get isAvailable => true;

  @override
  Future<void> ensureInitialized({bool force = false}) async {}

  @override
  Future<SeerrUser> getCurrentUser() async =>
      const SeerrUser(id: 1, permissions: 2);

  @override
  void invalidateBadgeCount() {}

  SeerrRequest _request(int id) => SeerrRequest(
    id: id,
    status: oldDeclined.contains(id)
        ? SeerrRequest.statusDeclined
        : SeerrRequest.statusPending,
    updatedAt: '2020-01-01T00:00:00.000Z',
    type: 'movie',
    media: SeerrMedia(id: id, tmdbId: id, title: 'Film $id', posterPath: '/a.jpg'),
  );

  @override
  dynamic noSuchMethod(Invocation call) {
    final named = call.namedArguments;
    switch (call.memberName) {
      case #getRequests:
        final from = named[#offset] as int? ?? 0;
        final to = from + (named[#limit] as int? ?? 50);
        return (hold?.future ?? Future<void>.value()).then(
          (_) => SeerrRequestListResponse(
            results: [
              for (var i = from; i < to && i < total; i++) _request(i + 1),
            ],
          ),
        );
      case #approveRequest || #declineRequest:
        return _answer<void>(null);
      case #getRequest:
        return Future.value(_request(1));
      case #getMovieDetails:
        return Future.value(
          SeerrMovieDetails(
            id: 1,
            title: 'Film 1',
            mediaInfo: SeerrMediaInfo(status: 2, requests: ofTitle),
          ),
        );
      case #getIssues:
        return Future.value(const SeerrIssueListResponse(results: [_issue]));
      case #getIssue:
        return Future.value(_issue);
      case #commentOnIssue:
        comments++;
        return _answer(_issue);
    }
    return Future<Never>.error(StateError('${call.memberName}'));
  }
}

class _Jellyfin extends Fake implements MediaServerClient {}

void main() {
  late _Seerr seerr;

  setUp(() async {
    await setUpBottomNav();
    seerr = _Seerr();
    GetIt.instance
      ..registerLazySingletonAsync<SeerrRepository>(() async => seerr)
      ..registerSingleton<MediaServerClient>(_Jellyfin());
  });

  tearDown(tearDownBottomNav);

  Future<void> wait(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(WidgetTester tester, {int tab = 0}) async {
    // Large : la police des essais est bien plus large que la vraie.
    usePhoneView(tester, size: const Size(1000, 1000));
    await tester.pumpWidget(
      MaterialApp(
        // L'appli enveloppe ses pages de la même façon : ses messages passent
        // au-dessus de tout.
        builder: (_, child) =>
            Overlay(initialEntries: [OverlayEntry(builder: (_) => child!)]),
        locale: const Locale('fr'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SeerrRequestsScreen(initialTab: tab),
      ),
    );
    await wait(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  }

  testWidgets('« Approuver » refusé : c’est dit', (tester) async {
    await open(tester);
    await tester.tap(find.text('Approuver').first);
    await wait(tester);
    expect(find.text('Seerr ne l’a pas fait'), findsOneWidget);
    expect(find.text('Radarr ne répond pas'), findsOneWidget);
    await close(tester);
  });

  testWidgets('un commentaire refusé reste dans le champ, et c’est dit', (
    tester,
  ) async {
    await open(tester, tab: 1);
    await tester.tap(find.text('VIDÉO').first);
    await wait(tester);
    await tester.enterText(find.byType(TextField), 'Le son est décalé');
    await tester.tap(find.byIcon(Icons.send));
    await wait(tester);
    expect(seerr.comments, 1);
    expect(find.text('Radarr ne répond pas'), findsOneWidget);
    expect(find.text('Le son est décalé'), findsOneWidget);

    seerr.refuses = false;
    await tester.tap(find.byIcon(Icons.send));
    await wait(tester);
    expect(seerr.comments, 2);
    expect(find.text('Le son est décalé'), findsNothing);
    await close(tester);
  });

  test('60 demandes affichées, relues au retour d’une fiche : 60', () async {
    seerr.total = 75;
    final vm = SeerrRequestsViewModel(seerr);
    addTearDown(vm.dispose);
    await vm.load();
    await vm.loadMore();
    await vm.loadMore();
    expect(vm.state.requests, hasLength(60));
    await vm.refresh();
    expect(vm.state.requests, hasLength(60));
    expect(vm.state.hasMore, isTrue);
  });

  testWidgets('vingt vieux refus en tête : les autres demandes s’affichent', (
    tester,
  ) async {
    await GetIt.instance<SeerrPreferences>().setRequestsFilter('all');
    seerr
      ..total = 22
      ..oldDeclined = {for (var i = 1; i <= 20; i++) i};
    await open(tester);
    expect(find.text('Film 21'), findsWidgets);
    expect(find.text('Film 22'), findsWidgets);
    await close(tester);
  });

  test('de vieux refus cachés ne bloquent pas la suite de la liste', () async {
    seerr
      ..total = 75
      ..oldDeclined = {for (var i = 5; i <= 50; i++) i};
    final vm = SeerrRequestsViewModel(seerr);
    addTearDown(vm.dispose);
    await vm.load();
    await vm.setFilter(SeerrRequestFilter.all);
    while (vm.state.hasMore) {
      final before = vm.state.requests.length;
      await vm.loadMore();
      if (vm.state.hasMore) {
        expect(vm.state.requests.length, greaterThan(before));
      }
    }
    expect(vm.state.requests, hasLength(75 - 46));
  });

  test('demande refusée par le gérant : plus « Demandé » nulle part', () async {
    final service = ForYouService.instance..reset();
    addTearDown(service.reset);
    service.markRequested('movie', 1);
    final vm = SeerrRequestsViewModel(seerr);
    addTearDown(vm.dispose);
    await vm.load();

    expect(await vm.declineRequest(1), isNotNull);
    expect(service.shownStatus(null, 'movie', 1), SeerrMediaStatus.pending);

    // Une autre demande du titre, absente de la liste : il reste demandé.
    seerr
      ..refuses = false
      ..ofTitle = [
        const SeerrRequest(
          id: 9,
          status: SeerrRequest.statusApproved,
          type: 'movie',
        ),
      ];
    expect(await vm.declineRequest(1), isNull);
    await pumpEventQueue();
    expect(service.shownStatus(null, 'movie', 1), SeerrMediaStatus.pending);

    seerr.ofTitle = [];
    expect(await vm.declineRequest(1), isNull);
    await pumpEventQueue();
    expect(service.shownStatus(null, 'movie', 1), isNull);
  });

  test('filtre changé, première page en panne : la suite n’est pas lue '
      'sans elle', () async {
    seerr.total = 75;
    final vm = SeerrRequestsViewModel(seerr);
    addTearDown(vm.dispose);
    await vm.load();
    await vm.loadMore();
    seerr.hold = Completer<void>()..future.ignore();
    seerr.hold!.completeError(StateError('coupure'));
    await vm.setFilter(SeerrRequestFilter.approved);
    seerr.hold = null;
    expect(vm.state.error, isNotNull);

    await vm.loadMore();
    expect(vm.state.error, isNotNull);
    expect(vm.state.requests, isEmpty);
    await vm.load();
    expect(vm.state.requests.first.id, 1);
  });

  test('défiler pendant une relecture : ni doublon ni trou', () async {
    seerr.total = 75;
    final vm = SeerrRequestsViewModel(seerr);
    addTearDown(vm.dispose);
    await vm.load();
    final reread = seerr.hold = Completer<void>();
    final refresh = vm.refresh();
    await pumpEventQueue();
    final late = seerr.hold = Completer<void>();
    final first = vm.loadMore();
    reread.complete();
    await refresh;
    final second = vm.loadMore();
    late.complete();
    await Future.wait([first, second]);
    await vm.loadMore();
    final ids = [for (final r in vm.state.requests) r.id];
    expect(ids, [for (var i = 1; i <= ids.length; i++) i]);
  });

  test('changer de filtre pendant la lecture : pas de mélange', () async {
    seerr.total = 75;
    final vm = SeerrRequestsViewModel(seerr);
    addTearDown(vm.dispose);
    await vm.load();
    final late = seerr.hold = Completer<void>();
    final more = vm.loadMore();
    await pumpEventQueue();
    seerr.hold = null;
    await vm.setFilter(SeerrRequestFilter.approved);
    late.complete();
    await more;
    expect(vm.state.requests, hasLength(20));
    expect(vm.state.isLoadingMore, isFalse);
    await vm.loadMore();
    expect(vm.state.requests, hasLength(40));
  });
}
