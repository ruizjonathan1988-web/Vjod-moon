// « Ok Google, mets Coco sur VJOD » alors que personne n'est connecté : la
// demande attend la connexion, et VJOD le dit au lieu de l'oublier en silence.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/auth/repositories/session_repository.dart';
import 'package:moonfin/data/services/connectivity_service.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/navigation/app_router.dart';
import 'package:moonfin/ui/navigation/deep_link_navigator.dart';
import 'package:moonfin/ui/navigation/destinations.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Session extends Fake implements SessionRepository {
  @override
  String? activeUserId;
}

class _Online extends Fake implements ConnectivityService {
  @override
  bool get canReachServer => true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const coco = '/search?voixcmd=coco&lance=1';
  late _Session session;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    session = _Session();
    GetIt.instance
      ..registerSingleton<UserPreferences>(UserPreferences(store))
      ..registerSingleton<SessionRepository>(session)
      ..registerSingleton<ConnectivityService>(_Online());
  });

  tearDown(() => GetIt.instance.reset());

  String shown() =>
      appRouter.routerDelegate.currentConfiguration.uri.toString();

  /// Le vrai routeur et ses redirections, sans dessiner ses écrans.
  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: appRouter.routerDelegate.navigatorKey,
        // The app wraps its navigator in an overlay the same way.
        builder: (_, child) =>
            Overlay(initialEntries: [OverlayEntry(builder: (_) => child!)]),
        locale: const Locale('fr'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: SizedBox.expand()),
      ),
    );
    final context = appRouter.routerDelegate.navigatorKey.currentContext!;
    Future<void> follow() async {
      final config = await appRouter.routeInformationParser
          .parseRouteInformationWithDependencies(
            appRouter.routeInformationProvider.value,
            context,
          );
      await appRouter.routerDelegate.setNewRoutePath(config);
    }

    appRouter.routeInformationProvider.addListener(follow);
    addTearDown(
      () => appRouter.routeInformationProvider.removeListener(follow),
    );
    appRouter.go(Destinations.startup);
    await follow();
    await tester.pump();
    expect(shown(), Destinations.startup);
  }

  /// L'écran de démarrage rend la main : il faut choisir qui regarde.
  Future<void> askWho(WidgetTester tester) async {
    appRouter.go(Destinations.serverSelect);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(shown(), Destinations.serverSelect);
  }

  Future<void> signIn(WidgetTester tester) async {
    session.activeUserId = 'jon';
    appRouter.go(Destinations.home);
    for (var i = 0; i < 4; i++) {
      tester.binding.scheduleFrame();
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Le temps que les messages s'effacent et que plus rien n'attende.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump(const Duration(minutes: 6));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
  }

  testWidgets('personne de connecté : c\'est dit, puis Coco se lance', (
    tester,
  ) async {
    await open(tester);
    navigateWhenReady(coco);
    await askWho(tester);
    expect(find.textContaining('Connecte-toi'), findsOneWidget);

    await signIn(tester);
    expect(shown(), coco);
    await settle(tester);
    expect(find.textContaining('cinq minutes'), findsNothing);
  });

  testWidgets('connexion longue : Coco est cherché, rien ne part tout seul', (
    tester,
  ) async {
    await open(tester);
    navigateWhenReady(coco);
    await askWho(tester);
    await tester.pump(const Duration(minutes: 2));
    await signIn(tester);
    expect(shown(), '/search?query=coco');
    await settle(tester);
  });

  testWidgets('demande oubliée après cinq minutes : c\'est dit', (
    tester,
  ) async {
    await open(tester);
    navigateWhenReady(coco);
    await askWho(tester);
    await tester.pump(const Duration(minutes: 5));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('cinq minutes'), findsOneWidget);

    await signIn(tester);
    expect(shown(), Destinations.home);
    await settle(tester);
  });

  testWidgets('deux demandes de suite : la dernière gagne', (tester) async {
    await open(tester);
    navigateWhenReady(coco);
    navigateWhenReady('/search?voixcmd=titanic&lance=1');
    await askWho(tester);
    await signIn(tester);
    expect(shown(), '/search?voixcmd=titanic&lance=1');
    await settle(tester);
    expect(shown(), '/search?voixcmd=titanic&lance=1');
  });

  testWidgets('session déjà là au démarrage : rien à dire', (tester) async {
    await open(tester);
    navigateWhenReady(coco);
    await signIn(tester);
    expect(shown(), coco);
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('Connecte-toi'), findsNothing);
    await settle(tester);
  });

  testWidgets('lien inconnu : VJOD le dit', (tester) async {
    await open(tester);
    await signIn(tester);
    unawaited(sayUnknownLink());
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('VJOD ne reconnaît pas ce lien.'), findsOneWidget);
    await settle(tester);
  });
}
