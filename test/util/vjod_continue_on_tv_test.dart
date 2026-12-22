import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/vjod_continue_on_tv.dart';

void main() {
  test('VJOD 5.87 : Continuer sur la télé ne propose que les télés du compte', () {
    final sessions = [
      {'Id': 'moi', 'UserId': 'u', 'DeviceId': 'tel', 'Client': 'Moonfin for Android'},
      {'Id': 'web', 'UserId': 'u', 'DeviceId': 'pc', 'Client': 'Moonfin for Web'},
      {'Id': 'autre', 'UserId': 'v', 'DeviceId': 'tv0', 'Client': 'Moonfin for Android TV'},
      {'Id': 'eteinte', 'UserId': 'u', 'DeviceId': 'tv1', 'Client': 'Moonfin for Android TV', 'IsActive': false},
      {'Id': 'chambre', 'UserId': 'u', 'DeviceId': 'tv2', 'Client': 'Moonfin for tvOS',
        'LastActivityDate': '2026-12-20T10:00:00Z'},
      {'Id': 'salon', 'UserId': 'u', 'DeviceId': 'tv3', 'Client': 'Moonfin for Android TV', 'DeviceName': 'Box SFR',
        'IsActive': true, 'SupportsMediaControl': true, 'LastActivityDate': '2026-12-22T10:00:00Z'},
    ];
    final tvs = tvSessions(sessions, userId: 'u', selfDeviceId: 'tel');
    expect([for (final t in tvs) t.sessionId], ['salon', 'chambre']);
    expect([for (final t in tvs) t.deviceName], ['Box SFR', 'la télé']);
  });

  test('la télé a démarré quand elle joue bien ce film', () {
    final sessions = [
      {'Id': 'salon', 'NowPlayingItem': {'Id': 'ABCD12'}},
      {'Id': 'chambre'},
    ];
    expect(tvIsPlaying(sessions, sessionId: 'salon', itemId: 'ab-cd-12'), isTrue);
    expect(tvIsPlaying(sessions, sessionId: 'salon', itemId: 'autre'), isFalse);
    expect(tvIsPlaying(sessions, sessionId: 'chambre', itemId: 'abcd12'), isFalse);
  });
}
