import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/app_update_service.dart';

void main() {
  const names = [
    'moonfin-fold-arm64.maj',
    'moonfin-fold.apk',
    'moonfin-tv-arm32.apk',
    'moonfin-tv-arm64.maj',
    'moonfin-tv.apk',
  ];

  test('une vieille Fire TV (32 bits) prend la version allégée', () {
    expect(selectTvApkName(names, arm32: true), 'moonfin-tv-arm32.apk');
  });

  test('une box récente prend le petit fichier fait pour elle', () {
    expect(selectTvApkName(names, arm32: false, arm64: true), 'moonfin-tv-arm64.maj');
  });

  test('un processeur inconnu prend le fichier complet, qui marche partout', () {
    expect(selectTvApkName(names, arm32: false), 'moonfin-tv.apk');
  });

  test('sans version allégée, tout le monde prend la complète', () {
    expect(selectTvApkName(['moonfin-fold.apk', 'moonfin-tv.apk'], arm32: true), 'moonfin-tv.apk');
    expect(selectTvApkName(['moonfin-fold.apk', 'moonfin-tv.apk'], arm32: false, arm64: true), 'moonfin-tv.apk');
  });

  test('un téléphone récent prend le petit fichier, les autres le complet', () {
    expect(selectPhoneApkName(names, arm64: true), 'moonfin-fold-arm64.maj');
    expect(selectPhoneApkName(names, arm64: false), 'moonfin-fold.apk');
    expect(selectPhoneApkName(['moonfin-fold.apk', 'moonfin-tv.apk'], arm64: true), 'moonfin-fold.apk');
    expect(selectPhoneApkName(['moonfin-tv.apk', 'moonfin-tv-arm64.maj'], arm64: true), isNull);
  });

  test('VJOD sait installer lui-même chaque fichier qu’il choisit', () {
    for (final (arm32, arm64) in [(true, false), (false, true), (false, false)]) {
      expect(isAndroidInstallFile('/v/${selectTvApkName(names, arm32: arm32, arm64: arm64)}'), isTrue);
      expect(isAndroidInstallFile('/v/${selectPhoneApkName(names, arm64: arm64)}'), isTrue);
    }
    expect(isAndroidInstallFile('/v/vjod-mac.dmg'), isFalse);
    // La fenêtre de mise à jour s'y fie, sans refaire son propre tri.
    final dialog = File('lib/ui/widgets/app_update_dialog.dart').readAsStringSync();
    expect(dialog, contains('isAndroidInstallFile(update.downloadUri.path)'));
  });

  test('les versions déjà installées ne voient pas les nouveaux fichiers', () {
    // Elles prennent le premier nom en .apk : un petit fichier en .apk passerait
    // devant le complet et serait refusé par un vieil appareil.
    expect(phoneArm64Asset, isNot(endsWith('.apk')));
    expect(tvArm64Asset, isNot(endsWith('.apk')));
  });

  test('jamais l’APK du téléphone', () {
    expect(selectTvApkName(['moonfin-fold.apk'], arm32: false), isNull);
  });
}
