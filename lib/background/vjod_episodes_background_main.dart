import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:server_core/server_core.dart';

import '../data/services/local_notification_bootstrap.dart';
import '../data/services/vjod/vjod_alerts.dart';
import '../di/injection.dart';
import '../di/modules/server_module.dart';
import '../util/vjod_reminders.dart';
import '../playback/headless_session_bootstrap.dart';
import '../ui/navigation/destinations.dart';

/// VJOD 5.55 : la tâche de fond d'Android (VJOD fermé) : retrouve la
/// connexion enregistrée, cherche les nouveaux épisodes des séries suivies
/// et les annonce, puis prévient la tâche qu'elle a fini.
Future<void> vjodEpisodesBackgroundMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('org.moonfin.androidtv/vjod_episodes');
  var ok = false;
  try {
    await configureBackgroundDependencies(offline: true);
    MediaServerClient? client;
    try {
      client = await HeadlessSessionBootstrap().restoreClientOrThrow(ignoreDisabledLoginBehavior: true);
    } catch (e) {
      debugPrint('[VJOD épisodes] pas de session ($e)');
    }
    if (client != null) {
      setActiveServerClient(client, background: true);
      final alerts = await VjodAlerts.newEpisodesSinceLastTime(client, client.userId ?? '');
      if (alerts.isNotEmpty) {
        await LocalNotificationBootstrap.instance.initialize();
        final split = splitEpisodeAlerts(alerts);
        for (final a in [
          for (final a in split.shown)
            (
              key: 'ep:${a.seriesId}',
              title: a.title,
              body: a.body,
              route: Destinations.item(a.episodeId.isEmpty ? a.seriesId : a.episodeId),
            ),
          if (split.others case final others?)
            (key: 'ep:autres', title: otherEpisodesTitle, body: others, route: Destinations.home),
        ]) {
          await LocalNotificationBootstrap.instance.plugin.show(
            id: a.key.hashCode & 0x7fffffff,
            title: a.title,
            body: a.body,
            notificationDetails: const NotificationDetails(
              android: AndroidNotificationDetails(
                'vjod_episodes',
                'Nouveaux épisodes',
                channelDescription: 'Un épisode d’une série que tu suis est arrivé',
                importance: Importance.defaultImportance,
                priority: Priority.defaultPriority,
                autoCancel: true,
              ),
            ),
            payload: a.route,
          );
        }
      }
      ok = true;
    }
  } catch (e) {
    debugPrint('[VJOD épisodes] échec : $e');
  }
  try {
    await channel.invokeMethod('done', {'ok': ok});
  } catch (_) {}
}
