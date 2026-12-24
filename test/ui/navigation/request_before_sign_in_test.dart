// « Ok Google, mets Coco sur VJOD » alors que personne n'est connecté : la
// demande attend la connexion, et VJOD le dit au lieu de l'oublier en silence.
// En plein jeu, elle ne ferme pas la partie.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/auth/models/user.dart';
import 'package:moonfin/auth/repositories/session_repository.dart';
import 'package:moonfin/auth/repositories/user_repository.dart';
import 'package:moonfin/data/services/connectivity_service.dart';
import 'package:moonfin/data/services/seerr_notification_service.dart';
import 'package:moonfin/data/services/vjod/vjod_alerts.dart';
import 'package:moonfin/di/providers.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/navigation/app_router.dart';
import 'package:moonfin/ui/navigation/deep_link_navigator.dart';
import 'package:moonfin/ui/navigation/destinations.dart';
import 'package:moonfin/ui/widgets/offline_banner.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Session extends Fake implements SessionRepository {
  @override
  String? activeUserId;
}

class _Online extends Fake implements ConnectivityService {
  @override
  bool get canReachServer => true;
}

/// Coco passe sur la télé du salon, avec le compte de ce téléphone.
class _LivingRoom extends Fake implements SessionApi {
  final asked = <String>[];

  @override
  Future<List<Map<String, dynamic>>> getSessions({
    String? controllableByUserId,
    int? activeWithinSeconds,
  }) async => [
    {
      'Id': 'salon',
      'UserId': 'jon',
      'DeviceId': 'tele',
      'DeviceName': 'Salon',
      'NowPlayingItem': {'Id': 'coco', 'Type': 'Movie', 'Name': 'Coco'},
    },
  ];

  @override
  Future<void> sendPlayStateCommand(
    String sessionId,
    String command, {
    int? seekPositionTicks,
  }) async => asked.add('$sessionId $command');
}

class _Server extends Fake implements MediaServerClient {
  _Server(this.sessionApi);

  @override
  final SessionApi sessionApi;

  @override
  DeviceInfo get deviceInfo => const DeviceInfo(
    id: 'telephone',
    name: 'Téléphone',
    appName: 'VJOD',
    appVersion: '0',
  );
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
  Future<void> open(
    WidgetTester tester, {
    Widget screen = const SizedBox.expand(),
    bool serverAnswers = true,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          isOnlineProvider.overrideWithValue(true),
          activeServerReachableProvider.overrideWithValue(serverAnswers),
        ],
        child: MaterialApp(
          navigatorKey: appRouter.routerDelegate.navigatorKey,
          // The app wraps its navigator in an overlay the same way.
          builder: (_, child) =>
              Overlay(initialEntries: [OverlayEntry(builder: (_) => child!)]),
          locale: const Locale('fr'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: screen),
        ),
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

  group('en plein jeu', () {
    final zelda = Destinations.gamePlayerOf('jeux', 'zelda', core: 'snes');

    String onScreen() => appRouter
        .routerDelegate
        .currentConfiguration
        .matches
        .last
        .matchedLocation;

    Future<void> play(WidgetTester tester, String game) async {
      await signIn(tester);
      unawaited(appRouter.push(game));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      expect(onScreen(), Uri.parse(game).path);
      // L'adresse reste celle de la page d'en dessous.
      expect(shown(), Destinations.home);
    }

    /// Rien n'a bougé, et c'est dit.
    Future<void> expectStillPlaying(WidgetTester tester, String game) async {
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 400));
      expect(onScreen(), Uri.parse(game).path);
      expect(find.textContaining('Un jeu est ouvert'), findsOneWidget);
    }

    for (final (where, game) in [
      ('du serveur', zelda),
      ('de l\'appareil', Destinations.localGamePlayerOf('mario')),
    ]) {
      testWidgets('jeu $where : la partie reste ouverte, puis Coco se lance '
          'une fois le jeu quitté', (tester) async {
        await open(tester);
        await play(tester, game);
        navigateWhenReady(coco);
        await expectStillPlaying(tester, game);

        appRouter.go(Destinations.home);
        await tester.pump(const Duration(milliseconds: 100));
        navigateWhenReady(coco);
        await tester.pump(const Duration(milliseconds: 100));
        expect(shown(), coco);
        await settle(tester);
      });
    }

    testWidgets('bandeau d\'alerte touché : la partie reste ouverte', (
      tester,
    ) async {
      await open(tester);
      await play(tester, zelda);
      SeerrNotificationService().show(
        'Coco est prêt',
        'Touche pour le voir',
        coco,
        phone: false,
      );
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Coco est prêt'));
      await expectStillPlaying(tester, zelda);
      await settle(tester);
    });

    testWidgets('« Regarder ici » touché : la partie reste ouverte et la télé '
        'continue ; le jeu quitté, le bandeau revient', (tester) async {
      final livingRoom = _LivingRoom();
      final user = PrivateUser(
        id: 'jon',
        name: 'Jon',
        serverId: 's',
        accessToken: '',
        lastUsed: DateTime(2026),
      );
      GetIt.instance
        ..registerSingleton<MediaServerClient>(_Server(livingRoom))
        ..registerSingleton<UserRepository>(
          UserRepository()..setCurrentUser(user),
        );
      final banner = find.text('Sur Salon : Coco');
      Future<void> tapBanner() async {
        await VjodAlerts.watchHerePass();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(banner);
      }

      await open(tester);
      await play(tester, zelda);
      await tapBanner();
      await expectStillPlaying(tester, zelda);
      await tester.pump(const Duration(seconds: 3));
      expect(onScreen(), Uri.parse(zelda).path);
      expect(livingRoom.asked, isEmpty);

      appRouter.go(Destinations.home);
      await tester.pump(const Duration(seconds: 8));
      await tester.pumpAndSettle();
      expect(banner, findsNothing);
      await tapBanner();
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 100));
      expect(livingRoom.asked, ['salon Pause']);
      expect(shown(), Destinations.item('coco', autoPlay: true));
      await settle(tester);
    });

    testWidgets('« Changer de serveur » touché : la partie reste ouverte', (
      tester,
    ) async {
      await open(tester, screen: const OfflineBanner(), serverAnswers: false);
      await play(tester, zelda);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Changer de serveur'));
      await expectStillPlaying(tester, zelda);
      await settle(tester);
    });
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
