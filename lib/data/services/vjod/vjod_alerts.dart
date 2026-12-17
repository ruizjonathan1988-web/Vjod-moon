import 'dart:async';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:get_it/get_it.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../../preference/user_preferences.dart';
import '../../../ui/navigation/destinations.dart';
import '../../../util/platform_detection.dart';
import '../local_notification_bootstrap.dart';
import '../seerr_notification_service.dart';
import 'ma_tv.dart';
import 'ma_tv_recordings.dart';
import 'ma_tv_sports.dart';

/// Les enregistrements devenus prêts depuis la dernière fois ([shown] : ids
/// déjà annoncés ou déjà prêts au premier passage).
List<MaTvRecording> newlyReadyRecordings(List<MaTvRecording> items, Set<String> shown) => [
  for (final r in items)
    if ((r.status == 'done' || r.status == 'partial') && !shown.contains(r.id)) r,
];

/// VJOD 5.38 : les alertes du téléphone (et un bandeau dans l'appli sur les
/// autres appareils), tant que VJOD est ouvert :
/// - « C'est parti » quand un match suivi ou demandé commence ;
/// - « Enregistrement prêt » quand la seedbox a fini un enregistrement.
/// Les demandes arrivées passent déjà par les alertes de Seerr.
class VjodAlerts {
  VjodAlerts._();

  static bool _started = false;
  static const _shownKey = 'vjod_alerts_recordings_shown';
  static final Map<String, String> _states = <String, String>{};
  static bool _primed = false;

  static void start() {
    if (_started) return;
    _started = true;
    Timer(const Duration(seconds: 30), () => unawaited(check()));
    Timer.periodic(const Duration(minutes: 2), (_) => unawaited(check()));
  }

  static SeerrNotificationService? get _notify {
    final getIt = GetIt.instance;
    return getIt.isRegistered<SeerrNotificationService>() ? getIt<SeerrNotificationService>() : null;
  }

  static bool get _kids {
    final getIt = GetIt.instance;
    return getIt.isRegistered<UserPreferences>() && getIt<UserPreferences>().get(UserPreferences.kidsModeEnabled);
  }

  static Future<void> check() async {
    final notify = _notify;
    final client = MaTvClient();
    if (notify == null || !client.isConfigured || _kids) return;
    await _checkKickOffs(notify, client);
    await _checkRecordings(notify, client);
  }

  static Future<void> _checkKickOffs(SeerrNotificationService notify, MaTvClient client) async {
    try {
      final c = SportsChoices.read();
      if (!c.on || (c.teams.isEmpty && c.reminders.isEmpty)) return;
      final data = await client.sports(kinds: c.kinds, teams: sportServerTeams(c.teams), limit: 120);
      if (data == null) return;
      // Le premier passage ne fait que noter l'état : rien n'a « commencé ».
      final started = _primed
          ? kickOffs(Map.of(_states), data.events, reminders: c.reminders, teams: c.teams)
          : const <SportEvent>[];
      for (final e in data.events) {
        _states[e.id] = e.state;
      }
      _primed = true;
      await _scheduleKickOffs(data.events, c);
      for (final e in started) {
        // Déjà programmée sur le téléphone : elle a sonné toute seule.
        if (_scheduled.contains(e.id)) continue;
        final chan = e.channels.isEmpty ? '' : ' sur ${e.channels.first.name}';
        notify.show('C’est parti : ${e.away.isEmpty ? e.home : '${e.home} – ${e.away}'}', '${e.competition}$chan',
            e.channels.isEmpty ? Destinations.sport : '${Destinations.sport}?watch=${Uri.encodeQueryComponent(e.id)}');
      }
    } catch (_) {
      // Le prochain passage réessaie.
    }
  }

  static const _scheduledKey = 'vjod_alerts_kickoffs_scheduled';
  static Set<String> _scheduled = <String>{};
  static bool _scheduledRead = false;

  static int _kickOffId(String eventId) => ('kick:$eventId').hashCode & 0x7fffffff;

  /// VJOD 5.54 : le coup d'envoi des matchs suivis est programmé sur le
  /// téléphone, l'alerte sonne même si VJOD est fermé ou en veille.
  /// Un match qu'on ne suit plus est déprogrammé.
  static Future<void> _scheduleKickOffs(List<SportEvent> events, SportsChoices c) async {
    if (!PlatformDetection.isMobile) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!_scheduledRead) {
        _scheduled = (prefs.getStringList(_scheduledKey) ?? const <String>[]).toSet();
        _scheduledRead = true;
      }
      final now = DateTime.now();
      final want = kickOffsToSchedule(events, now, reminders: c.reminders, teams: c.teams);
      final wantIds = {for (final e in want) e.id};
      final known = {for (final e in events) e.id: e};
      final plugin = LocalNotificationBootstrap.instance.plugin;
      for (final id in _scheduled.difference(wantIds)) {
        final e = known[id];
        // Encore à venir mais plus suivi : on retire l'alerte.
        if (e != null && e.state == 'pre') await plugin.cancel(id: _kickOffId(id));
      }
      for (final e in want) {
        if (_scheduled.contains(e.id)) continue;
        final chan = e.channels.isEmpty ? '' : ' sur ${e.channels.first.name}';
        final route = e.channels.isEmpty
            ? Destinations.sport
            : '${Destinations.sport}?watch=${Uri.encodeQueryComponent(e.id)}';
        await plugin.zonedSchedule(
          id: _kickOffId(e.id),
          title: 'C’est parti : ${e.away.isEmpty ? e.home : '${e.home} – ${e.away}'}',
          body: '${e.competition}$chan',
          scheduledDate: tz.TZDateTime.from(e.start.toUtc(), tz.UTC),
          notificationDetails: const NotificationDetails(
            android: AndroidNotificationDetails(
              'vjod_kickoffs',
              'Coups d’envoi',
              channelDescription: 'Les matchs de tes équipes et ligues suivies qui commencent',
              importance: Importance.high,
              priority: Priority.high,
              autoCancel: true,
            ),
            iOS: DarwinNotificationDetails(presentAlert: true, presentSound: true),
          ),
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          payload: route,
        );
      }
      final keep = {
        for (final id in _scheduled.union(wantIds))
          if (wantIds.contains(id) || (known[id]?.state != 'end' && known[id] != null)) id,
      };
      _scheduled = keep;
      await prefs.setStringList(_scheduledKey, keep.toList());
    } catch (_) {
      // Le prochain passage réessaie.
    }
  }

  static Future<void> _checkRecordings(SeerrNotificationService notify, MaTvClient client) async {
    try {
      final recs = await MaTvRecorder(client: client).list();
      if (recs == null) return;
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(_shownKey);
      final shown = (saved ?? const <String>[]).toSet();
      final fresh = newlyReadyRecordings(recs.items, shown);
      if (fresh.isEmpty && saved != null) return;
      final keep = [...shown, for (final r in fresh) r.id];
      await prefs.setStringList(_shownKey, keep.length > 200 ? keep.sublist(keep.length - 200) : keep);
      // Premier passage sur cet appareil : ce qui était déjà prêt ne sonne pas.
      if (saved == null) return;
      for (final r in fresh) {
        notify.show('Enregistrement prêt', r.subtitle.isEmpty ? r.title : '${r.title} · ${r.subtitle}', Destinations.home);
      }
    } catch (_) {
      // Le prochain passage réessaie.
    }
  }
}
