import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/preference/user_preferences.dart';

// Seul dans son fichier : la valeur par défaut est lue une fois pour toutes, et
// la plateforme des tests est Android tant que rien ne la change.
void main() {
  test('sur Android, la manette pilote VJOD sans réglage', () {
    expect(UserPreferences.gamepadNavigationEnabled.defaultValue, isTrue);
  });
}
