import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/data/services/seerr_notification_service.dart';
import 'package:moonfin/data/services/vjod/ma_tv_recordings.dart';
import 'package:moonfin/data/services/vjod/ma_tv_sports.dart';
import 'package:moonfin/data/services/vjod/vjod_alerts.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tzdata;

MaTvRecording _rec(String id, String status) =>
    MaTvRecording.fromJson({'id': id, 'chan': 'tf1', 'title': id, 'start': 1800000000, 'end': 1800003600, 'status': status, 'size': 1})!;

void main() {
  test('VJOD 5.38 : seul ce qui vient d’être fini s’annonce, une fois', () {
    final items = [_rec('a', 'done'), _rec('b', 'recording'), _rec('c', 'partial'), _rec('d', 'scheduled')];
    expect(newlyReadyRecordings(items, {}).map((r) => r.id), ['a', 'c']);
    expect(newlyReadyRecordings(items, {'a'}).map((r) => r.id), ['c']);
    expect(newlyReadyRecordings(items, {'a', 'c'}), isEmpty);
  });

  test('plusieurs enregistrements prêts : une seule alerte qui les nomme', () {
    expect(readyRecordingsText(const []), isNull);
    expect(readyRecordingsText([_rec('PSG – OM', 'done')]), (title: 'Enregistrement prêt', body: 'PSG – OM'));
    expect(
      readyRecordingsText([for (final t in ['a', 'b', 'c', 'd', 'e']) _rec(t, 'done')]),
      (title: '5 enregistrements prêts', body: 'a, b, c et 2 autres'),
    );
  });

  test('deux alertes vers le même écran gardent chacune leur place', () {
    expect(notificationId('/guide', key: 'matv:1'), isNot(notificationId('/guide', key: 'matv:2')));
    expect(notificationId('/guide', key: 'matv:1'), notificationId('/guide', key: 'matv:1'));
    expect(notificationId('/guide'), '/guide'.hashCode);
  });

  test('les bandeaux passent l’un après l’autre', () {
    final now = DateTime(2026, 12, 23, 21);
    expect(bannerDelay(null, now), Duration.zero);
    expect(bannerDelay(now.subtract(const Duration(seconds: 1)), now), Duration.zero);
    expect(bannerDelay(now.add(const Duration(seconds: 7)), now), const Duration(seconds: 7));
  });

  test('« Me prévenir » pose l’alerte sur le téléphone tout de suite, « Ne plus » la retire', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    tzdata.initializeTimeZones();
    SharedPreferences.setMockInitialValues({
      'vjod_alerts_kickoffs_scheduled': ['vieux'],
    });
    final store = PreferenceStore();
    await store.init();
    GetIt.instance.registerSingleton<UserPreferences>(UserPreferences(store));
    final calls = <String>[];
    final cancelled = <int>[];
    var refuse = false;
    const channel = MethodChannel('dexterous.com/flutter/local_notifications');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'cancel') cancelled.add((call.arguments as Map)['id'] as int);
      if (call.method == 'pendingNotificationRequests') {
        return [
          {'id': 5, 'title': 'vieux match', 'body': '', 'payload': ''},
        ];
      }
      if (refuse && call.method == 'zonedSchedule') throw PlatformException(code: 'refus');
      return null;
    });
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
      return GetIt.instance.reset();
    });

    final e = SportEvent.fromJson({
      'id': 'm1',
      'home': 'Paris SG',
      'away': 'Marseille',
      'state': 'pre',
      'start': DateTime.now().add(const Duration(hours: 3)).millisecondsSinceEpoch ~/ 1000,
    });
    SportsChoices.onFollowChanged = (event) => VjodAlerts.syncKickOffs(event: event);
    addTearDown(() => SportsChoices.onFollowChanged = null);

    refuse = true;
    await SportsChoices.toggleReminder(e.id, event: e);
    await VjodAlerts.kickOffsPass([e]);
    refuse = false;
    calls.clear();
    await VjodAlerts.kickOffsPass([e]);
    expect(calls, ['zonedSchedule'], reason: 'refusée la première fois, elle se repose');

    calls.clear();
    await VjodAlerts.syncKickOffs(event: e);
    expect(calls, isEmpty, reason: 'déjà posée');

    await SportsChoices.toggleReminder(e.id, event: e);
    await VjodAlerts.syncKickOffs(event: e);
    expect(calls, ['cancel']);

    calls.clear();
    await SportsChoices.toggleReminder(e.id, event: e);
    await VjodAlerts.syncKickOffs(event: e);
    expect(calls, ['zonedSchedule'], reason: 'suivi à nouveau, même sans passage de Ma TV');
    expect(cancelled.first, 5, reason: 'l’alerte d’un vieux match, laissée par l’ancienne version');
    expect((await SharedPreferences.getInstance()).containsKey('vjod_alerts_kickoffs_scheduled'), isFalse);
  });
}
