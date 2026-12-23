import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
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
    var refuse = false;
    const channel = MethodChannel('dexterous.com/flutter/local_notifications');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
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
    await SportsChoices.toggleReminder(e.id, event: e);
    refuse = true;
    await VjodAlerts.syncKickOffs(event: e);
    expect(calls, ['cancelAllPendingNotifications', 'zonedSchedule'], reason: 'les vieilles alertes sont oubliées une fois');

    refuse = false;
    await VjodAlerts.syncKickOffs(event: e);
    expect(calls.skip(2), ['zonedSchedule'], reason: 'refusée la première fois, elle se repose');
    await VjodAlerts.syncKickOffs(event: e);
    expect(calls, hasLength(3), reason: 'déjà posée');

    await SportsChoices.toggleReminder(e.id, event: e);
    await VjodAlerts.syncKickOffs(event: e);
    expect(calls.last, 'cancel');
  });
}
