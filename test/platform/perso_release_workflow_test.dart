// La version d'essai a un seul titre pour tous les appareils : il ne change
// qu'une fois tous les APK construits, sinon un appareil dont l'APK a échoué
// réinstalle la même version toutes les heures.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final apk = File('.github/workflows/perso-apk.yml').readAsStringSync();
  final valider = File('.github/workflows/perso-valider.yml').readAsStringSync();

  /// Le texte d'un travail, de son nom au suivant.
  String job(String name) {
    final from = apk.indexOf('\n  $name:\n');
    expect(from, isNonNegative, reason: name);
    final next = RegExp(r'\n  [a-z]+:\n').firstMatch(apk.substring(from + 1));
    return next == null ? apk.substring(from) : apk.substring(from, from + 1 + next.start);
  }

  test('seul « publier » touche à la version d’essai, après les deux APK', () {
    for (final name in ['phone', 'tv']) {
      expect(job(name), isNot(contains('gh release')), reason: name);
    }
    final publish = job('publier');
    expect(publish, contains('needs: [phone, tv]'));
    expect(publish.indexOf('gh release edit perso-beta'),
        greaterThan(publish.lastIndexOf('gh release upload perso-beta')),
        reason: 'le titre change en dernier');
  });

  test('chaque APK porte son numéro, et l’allégé en retard est retiré', () {
    final publish = job('publier');
    for (final f in ['moonfin-fold.apk', 'moonfin-tv.apk', 'moonfin-tv-arm32.apk']) {
      expect(publish, contains('"$f#\$title"'));
    }
    expect(publish, contains('gh release delete-asset perso-beta moonfin-tv-arm32.apk'));
  });

  test('« Valider » recopie les numéros et refuse un APK d’une autre version', () {
    expect(valider, contains(r'fichiers+=("$f#$libelle")'));
    expect(valider, contains(r'[ "$libelle" != "$title" ]'));
    expect(valider, contains('for f in moonfin-fold.apk moonfin-tv.apk; do'),
        reason: 'jamais de validation sans les deux APK principaux');
    expect(valider, contains('cmp -s avant.tsv apres.tsv'), reason: 'ni pendant une publication');
    expect(RegExp('delete-asset perso-latest (\\S+)').allMatches(valider).map((m) => m[1]), ['moonfin-tv-arm32.apk']);
  });
}
