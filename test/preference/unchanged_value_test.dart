import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late UserPreferences prefs;
  late int signals;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'pref_last_server_id': 'maison',
      'pref_last_user_id': 'lea',
    });
    final store = PreferenceStore();
    await store.init();
    prefs = UserPreferences(store);
    signals = 0;
    prefs.addListener(() => signals++);
  });

  test('réécrire la même valeur ne réveille personne', () async {
    await prefs.set(UserPreferences.use24HourClock, false);
    expect(signals, 1);
    await prefs.set(UserPreferences.use24HourClock, false);
    expect(signals, 1);
    await prefs.set(UserPreferences.use24HourClock, true);
    expect(signals, 2);
  });

  test('un réglage du profil suit la même règle', () async {
    await prefs.set(UserPreferences.blockedParentalRatings, '16');
    await prefs.set(UserPreferences.blockedParentalRatings, '16');
    expect(signals, 1);
    expect(prefs.get(UserPreferences.blockedParentalRatings), '16');
  });

  test('choisir la valeur d\'origine pour la première fois est un choix', () async {
    final origin = UserPreferences.use24HourClock.defaultValue;
    expect(prefs.containsPreference(UserPreferences.use24HourClock), isFalse);
    await prefs.set(UserPreferences.use24HourClock, origin);
    expect(signals, 1);
    expect(prefs.containsPreference(UserPreferences.use24HourClock), isTrue);
  });
}
