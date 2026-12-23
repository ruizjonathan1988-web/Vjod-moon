// VJOD fermé, on touche « C'est parti : PSG – OM » : l'écran du match s'ouvre,
// même si l'alerte est lue avant que la session soit retrouvée.
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/auth/repositories/session_repository.dart';
import 'package:moonfin/data/services/connectivity_service.dart';
import 'package:moonfin/data/services/seerr_notification_service.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/navigation/app_router.dart';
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
  testWidgets('une alerte touchée avant la session ouvre le match, pas l’Accueil', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    const channel = MethodChannel('dexterous.com/flutter/local_notifications');
    final match = '${Destinations.sport}?watch=m1';
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'getNotificationAppLaunchDetails') return null;
      return {
        'notificationLaunchedApp': true,
        'notificationResponse': {
          'notificationId': 1,
          'actionId': null,
          'input': null,
          'notificationResponseType': 0,
          'payload': match,
        },
      };
    });
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    final session = _Session();
    GetIt.instance
      ..registerSingleton<UserPreferences>(UserPreferences(store))
      ..registerSingleton<SessionRepository>(session)
      ..registerSingleton<ConnectivityService>(_Online());

    // Le vrai routeur et ses redirections, sans dessiner les écrans.
    await tester.pumpWidget(const SizedBox());
    final context = tester.element(find.byType(SizedBox));
    Future<void> follow() async {
      final config = await appRouter.routeInformationParser
          .parseRouteInformationWithDependencies(appRouter.routeInformationProvider.value, context);
      await appRouter.routerDelegate.setNewRoutePath(config);
    }

    appRouter.routeInformationProvider.addListener(follow);
    addTearDown(() => appRouter.routeInformationProvider.removeListener(follow));
    await follow();
    String shown() => appRouter.routerDelegate.currentConfiguration.uri.toString();
    expect(shown(), Destinations.startup);

    await SeerrNotificationService().handleColdStart();
    await tester.pump();
    expect(shown(), Destinations.startup, reason: 'la session n’est pas encore là');

    session.activeUserId = 'jon';
    appRouter.go(Destinations.home);
    for (var i = 0; i < 4; i++) {
      // Un vrai changement d’écran dessine une image : ici on la demande.
      tester.binding.scheduleFrame();
      await tester.pump(const Duration(milliseconds: 100));
    }
    final arrived = shown();

    await tester.pump(const Duration(minutes: 6));
    debugDefaultTargetPlatformOverride = null;
    await GetIt.instance.reset();
    expect(arrived, match);
  });
}
