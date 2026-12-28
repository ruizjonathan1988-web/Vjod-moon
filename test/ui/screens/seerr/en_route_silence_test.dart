import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin/data/repositories/seerr_repository.dart';
import 'package:moonfin/data/services/seerr/seerr_api_models.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/preference_constants.dart';
import 'package:moonfin/ui/screens/seerr/en_route_screen.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:server_core/server_core.dart';

import '../../widgets/bottom_nav/bottom_nav_fakes.dart';

class _Jellyfin extends Fake implements MediaServerClient {}

/// Un Seerr avec un film en téléchargement, qui se tait quand [down].
class _Seerr extends Fake implements SeerrRepository {
  bool down = false;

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
        if (down) {
          return Future<SeerrRequestListResponse>.error(StateError('coupure'));
        }
        return Future.value(
          const SeerrRequestListResponse(
            results: [
              SeerrRequest(
                id: 1,
                status: SeerrRequest.statusApproved,
                type: 'movie',
                media: SeerrMedia(
                  id: 1,
                  title: 'Film attendu',
                  downloadStatus: [SeerrDownloadingItem()],
                ),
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

  setUp(() async {
    await setUpBottomNav();
    seerr = _Seerr();
    GetIt.instance
      ..registerLazySingletonAsync<SeerrRepository>(() async => seerr)
      ..registerSingleton<MediaServerClient>(_Jellyfin());
  });

  tearDown(tearDownBottomNav);

  /// [times] lectures de la page, une toutes les huit secondes.
  Future<void> reads(WidgetTester tester, int times) async {
    for (var i = 0; i < times; i++) {
      await tester.pump(const Duration(seconds: 8));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('Seerr muet : la liste reste, avec l\'heure à laquelle elle a été lue', (
    tester,
  ) async {
    usePhoneView(tester);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('fr'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const EnRouteScreen(),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final silent = find.textContaining('Seerr ne répond pas : liste de ');
    expect(find.text('Film attendu'), findsOneWidget);
    expect(silent, findsNothing);

    // Un raté ou deux se rattrapent tout seuls : rien à dire.
    seerr.down = true;
    await reads(tester, 2);
    expect(silent, findsNothing);

    await reads(tester, 1);
    expect(silent, findsOneWidget);
    expect(find.text('Film attendu'), findsOneWidget);

    seerr.down = false;
    await reads(tester, 1);
    expect(silent, findsNothing);
    expect(find.text('Film attendu'), findsOneWidget);
  });

  testWidgets('Seerr muet dès l’ouverture : « Réessayer » redemande la liste', (tester) async {
    usePhoneView(tester);
    seerr.down = true;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('fr'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const EnRouteScreen(),
      ),
    );
    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await settle();
    expect(find.text('Impossible de joindre Seerr pour le moment.'), findsOneWidget);
    await tester.tap(find.text('Réessayer'));
    await settle();
    expect(find.text('Réessayer'), findsOneWidget, reason: 'toujours muet');

    seerr.down = false;
    await tester.tap(find.text('Réessayer'));
    await settle();
    expect(find.text('Film attendu'), findsOneWidget);
    expect(find.text('Réessayer'), findsNothing);
  });

  testWidgets('télécommande : la sélection reste dans la page après « Réessayer »', (tester) async {
    PlatformDetection.setInterfaceLayout(InterfaceLayout.tv);
    addTearDown(() => PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic));
    tester.view.physicalSize = const Size(1150, 647);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    seerr.down = true;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('fr'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const EnRouteScreen(),
      ),
    );
    Future<String?> settled() async {
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      return FocusManager.instance.primaryFocus?.debugLabel;
    }

    await settled();
    // Un tour dans la barre, puis retour sur le bouton.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await settled();
    tester.widgetList<Focus>(find.byType(Focus)).firstWhere((f) => f.focusNode?.debugLabel == 'enRouteRetry').focusNode!.requestFocus();
    expect(await settled(), 'enRouteRetry');
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    expect(await settled(), 'enRouteRetry', reason: 'toujours muet');
    seerr.down = false;
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    expect(await settled(), 'enRouteFirst');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });
}
