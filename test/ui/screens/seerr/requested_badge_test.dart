// Un titre demandé depuis sa fiche : au retour, son affiche dit « Demandé ».
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin/data/repositories/seerr_repository.dart';
import 'package:moonfin/data/services/seerr/for_you_service.dart';
import 'package:moonfin/data/services/seerr/seerr_api_models.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/ui/screens/seerr/bientot_screen.dart';
import 'package:moonfin/ui/screens/seerr/seerr_browse_screen.dart';
import 'package:moonfin/ui/screens/seerr/seerr_collection_screen.dart';
import 'package:moonfin/ui/widgets/media_card.dart';
import 'package:server_core/server_core.dart';

import '../../widgets/bottom_nav/bottom_nav_fakes.dart';

const _film = SeerrDiscoverItem(id: 5, title: 'Dune', releaseDate: '2099-01-02');

class _Seerr extends Fake implements SeerrRepository {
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
      case #discoverMovies || #getUpcomingMovies:
        return Future.value(const SeerrDiscoverPage(results: [_film]));
      case #getUpcomingTv:
        return Future.value(const SeerrDiscoverPage());
      case #getCollection || #getCollectionDetails:
        return Future.value(
          const SeerrCollection(id: 1, name: 'Saga', parts: [_film]),
        );
    }
    return super.noSuchMethod(call);
  }
}

class _Jellyfin extends Fake implements MediaServerClient {}

void main() {
  setUp(() async {
    await setUpBottomNav();
    ForYouService.instance.reset();
    GetIt.instance
      ..registerLazySingletonAsync<SeerrRepository>(() async => _Seerr())
      ..registerSingleton<MediaServerClient>(_Jellyfin());
  });

  tearDown(() async {
    ForYouService.instance.reset();
    await tearDownBottomNav();
  });

  Future<void> open(WidgetTester tester, Widget screen) async {
    usePhoneView(tester);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('fr'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: screen,
      ),
    );
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      // La police des essais, plus haute que la vraie, déborde des cartes.
      final error = tester.takeException();
      if (error != null) expect('$error', contains('overflowed'));
    }
  }

  testWidgets('Bientôt', (tester) async {
    await open(tester, const BientotScreen());
    expect(find.text('Demandé'), findsNothing);
    ForYouService.instance.markRequested('movie', 5);
    await tester.pump();
    expect(find.text('Demandé'), findsOneWidget);
    // Une série au même numéro n'y est pour rien.
    ForYouService.instance.forgetRequested('movie', 5);
    ForYouService.instance.markRequested('tv', 5);
    await tester.pump();
    expect(find.text('Demandé'), findsNothing);
  });

  for (final (name, screen) in [
    ('Parcourir', const SeerrBrowseScreen(mediaType: 'movie')),
    ('Saga', const SeerrCollectionScreen(collectionId: '1')),
  ]) {
    testWidgets(name, (tester) async {
      await open(tester, screen);
      int? status() =>
          tester.widget<MediaCard>(find.byType(MediaCard).first).seerrStatus;
      expect(status(), isNull);
      ForYouService.instance.markRequested('movie', 5);
      await tester.pump();
      expect(status(), SeerrMediaStatus.pending);
    });
  }
}
