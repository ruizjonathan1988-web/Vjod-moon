// La version d'essai a un seul titre pour tous les appareils : il ne change
// qu'une fois tous les APK construits, sinon un appareil dont l'APK a échoué
// réinstalle la même version toutes les heures.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/app_update_service.dart';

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

  const petits = ['moonfin-tv-arm32.apk', 'moonfin-tv-arm64.maj', 'moonfin-fold-arm64.maj'];

  test('chaque fichier porte son numéro, et tous partent ensemble', () {
    final publish = job('publier');
    final liste = RegExp(r'fichiers=\((.*)\)').firstMatch(publish)![1]!.split(' ');
    expect(liste, unorderedEquals(['moonfin-fold.apk', 'moonfin-tv.apk', ...petits]));
    expect(publish, contains(r'"${fichiers[@]/%/#$title}"'));
    expect(apk, isNot(contains('continue-on-error')), reason: 'un fichier manquant arrête tout');
  });

  test('l’appli demande les noms que la publication écrit', () {
    expect(petits, containsAll([phoneArm64Asset, tvArm64Asset]));
  });

  test('les fichiers complets marchent partout, les petits sur un seul processeur', () {
    for (final f in ['moonfin-fold.apk', 'moonfin-tv.apk']) {
      expect(apk, contains('apk_par_appareil.sh --verifie $f arm64-v8a armeabi-v7a'));
    }
    expect(apk, contains('moonfin-tv.apk moonfin-tv-arm32.apk armeabi-v7a'));
    expect(apk, contains('moonfin-tv.apk moonfin-tv-arm64.maj arm64-v8a'));
    expect(apk, contains('moonfin-fold.apk moonfin-fold-arm64.maj arm64-v8a'));
    // Sans cette option, Flutter remet tous les processeurs.
    for (final ligne in apk.split('\n').where((l) => l.contains('flutter build apk'))) {
      expect(ligne, contains('-P disable-abi-filtering=true'));
    }
  });

  test('rien n’est publié depuis une autre branche que perso', () {
    for (final name in ['publier', 'mac', 'ipad']) {
      expect(job(name), contains("if: github.ref == 'refs/heads/perso'"), reason: name);
    }
  });

  test('« Valider » recopie les numéros et refuse un APK d’une autre version', () {
    expect(valider, contains(r'fichiers+=("$f#$libelle")'));
    expect(valider, contains(r'[ "$libelle" != "$title" ]'));
    expect(valider, contains('for f in moonfin-fold.apk moonfin-tv.apk; do'),
        reason: 'jamais de validation sans les deux APK principaux');
    expect(valider, contains('cmp -s avant.tsv apres.tsv'), reason: 'ni pendant une publication');
    expect(valider, contains("--pattern '*.maj'"));
    expect(valider, contains('for f in *.apk *.maj; do'));
    expect(valider, contains('for f in ${petits.join(' ')}; do'), reason: 'un petit fichier absent est retiré');
    expect('delete-asset'.allMatches(valider).length, 1, reason: 'jamais un fichier complet');
  });
}
