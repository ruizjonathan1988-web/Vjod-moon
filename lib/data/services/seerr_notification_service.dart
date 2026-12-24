import 'dart:async';
import 'dart:convert';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:get_it/get_it.dart';

import '../../auth/repositories/user_repository.dart';
import '../../preference/user_preferences.dart';
import '../../ui/navigation/app_router.dart';
import '../../ui/navigation/deep_link_navigator.dart';
import '../../ui/widgets/floating_notification.dart';
import '../../util/platform_detection.dart';
import 'local_notification_bootstrap.dart';

/// The id of a phone notification. Android replaces a notification by another
/// with the same id: two alerts leading to the same screen need their own
/// [key]. Without one, the route is the id, as before.
int notificationId(String route, {String? key}) => (key ?? route).hashCode;

/// How long a banner waits for the one before it to leave (they all show in
/// the same corner). [freeAt]: when that corner is free again.
Duration bannerDelay(DateTime? freeAt, DateTime now) =>
    freeAt == null || !freeAt.isAfter(now) ? Duration.zero : freeAt.difference(now);

class SeerrNotificationService {
  DateTime? _bannerFreeAt;

  Future<void> initialize() async {
    await LocalNotificationBootstrap.instance.initialize();
    LocalNotificationBootstrap.instance.attachMainIsolateActionHandler();
  }

  void show(
    String title,
    String body,
    String route, {
    String? requestId,
    bool isRequest = false,
    String? key,
    bool phone = true,
  }) {
    final target = route.trim();
    final asRequest = isRequest && requestId != null && requestId.isNotEmpty;

    // Mobile shows the OS notification alongside the in-app banner; other
    // platforms only get the banner.
    // [phone] false: the person cut this kind of alert on the phone.
    if (PlatformDetection.isMobile && phone) {
      _showLocal(title, body, target, requestId: asRequest ? requestId : null, key: key);
    }
    _queueBanner(title, body, target);
  }

  Future<void> _showLocal(
    String title,
    String body,
    String route, {
    String? requestId,
    String? key,
  }) async {
    final isRequest = requestId != null && requestId.isNotEmpty;
    // Request notifications get a stable id from the request so an approve/deny
    // action can later cancel the exact notification.
    final id = isRequest ? requestId.hashCode : notificationId(route, key: key);
    final payload = isRequest
        ? jsonEncode({'route': route, 'requestId': requestId, 'kind': 'request'})
        : route;

    final androidActions = isRequest
        ? const <AndroidNotificationAction>[
            AndroidNotificationAction(
              'approve',
              'Approve',
              showsUserInterface: false,
              cancelNotification: true,
            ),
            AndroidNotificationAction(
              'decline',
              'Deny',
              showsUserInterface: false,
              cancelNotification: true,
            ),
          ]
        : const <AndroidNotificationAction>[];

    try {
      await LocalNotificationBootstrap.instance.plugin.show(
        id: id,
        title: title.isNotEmpty ? title : seerrNotificationChannelName,
        body: body,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            seerrNotificationChannelId,
            seerrNotificationChannelName,
            channelDescription: seerrNotificationChannelDesc,
            importance: Importance.defaultImportance,
            priority: Priority.defaultPriority,
            autoCancel: true,
            actions: androidActions,
          ),
          iOS: DarwinNotificationDetails(
            // Without these, iOS shows nothing while the app is foreground.
            presentAlert: true,
            presentBadge: true,
            presentSound: true,
            categoryIdentifier:
                isRequest ? seerrRequestCategoryId : null,
          ),
          macOS: DarwinNotificationDetails(
            presentAlert: true,
            presentBadge: true,
            presentSound: true,
            categoryIdentifier:
                isRequest ? seerrRequestCategoryId : null,
          ),
          linux: const LinuxNotificationDetails(),
        ),
        payload: payload,
      );
    } catch (_) {}
  }

  /// One banner at a time: several alerts at once would cover each other.
  void _queueBanner(String title, String body, String route) {
    final now = DateTime.now();
    final wait = bannerDelay(_bannerFreeAt, now);
    _bannerFreeAt = now.add(wait + FloatingNotification.displayDuration + const Duration(milliseconds: 300));
    if (wait == Duration.zero) {
      _showBanner(title, body, route);
    } else {
      // Une alerte en attente ne suit pas sur un autre profil.
      final profile = _profile;
      Timer(wait, () {
        if (_profile == profile) _showBanner(title, body, route);
      });
    }
  }

  static (String?, bool) get _profile {
    final getIt = GetIt.instance;
    return (
      getIt.isRegistered<UserRepository>() ? getIt<UserRepository>().currentUser?.id : null,
      getIt.isRegistered<UserPreferences>() && getIt<UserPreferences>().get(UserPreferences.kidsModeEnabled),
    );
  }

  void _showBanner(String title, String body, String route) {
    final context = appRouter.routerDelegate.navigatorKey.currentContext;
    if (context == null || !context.mounted) return;
    FloatingNotification.show(
      context,
      title,
      body,
      route.isEmpty ? null : () => navigateWhenReady(route),
    );
  }

  Future<void> handleColdStart() async {
    final route = await LocalNotificationBootstrap.instance.getLaunchRoute();
    if (route == null) return;
    navigateWhenReady(route);
  }
}
