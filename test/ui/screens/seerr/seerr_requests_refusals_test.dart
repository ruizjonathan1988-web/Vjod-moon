// Demandes et Problèmes : un refus est dit, un commentaire refusé reste dans
// son champ, et la liste relue garde sa longueur.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin/data/repositories/seerr_repository.dart';
import 'package:moonfin/data/services/seerr/seerr_api_models.dart';
import 'package:moonfin/data/services/seerr/seerr_error.dart';
import 'package:moonfin/data/viewmodels/seerr_requests_view_model.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/ui/screens/seerr/seerr_requests_screen.dart';
import 'package:server_core/server_core.dart';

import '../../widgets/bottom_nav/bottom_nav_fakes.dart';

const _issue = SeerrIssue(id: 3, issueType: 1, status: 1);

class _Seerr extends Fake implements SeerrRepository {
  bool refuses = true;
  int comments = 0;
  int total = 1;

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
    status: SeerrRequest.statusPending,
    type: 'movie',
    media: SeerrMedia(id: id, title: 'Film $id', posterPath: '/a.jpg'),
  );

  @override
  dynamic noSuchMethod(Invocation call) {
    final named = call.namedArguments;
    switch (call.memberName) {
      case #getRequests:
        final from = named[#offset] as int? ?? 0;
        final to = from + (named[#limit] as int? ?? 50);
        return Future.value(
          SeerrRequestListResponse(
            results: [
              for (var i = from; i < to && i < total; i++) _request(i + 1),
            ],
          ),
        );
      case #approveRequest:
        return _answer<void>(null);
      case #getRequest:
        return Future.value(_request(1));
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
}
