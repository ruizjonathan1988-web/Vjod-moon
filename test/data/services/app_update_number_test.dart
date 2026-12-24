// VJOD : une box restée en 5.65, réinstallée à la main après la sortie de la
// 5.70, se croyait à jour (seules les dates comptaient). Le numéro décide.
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/app_update_service.dart';

void main() {
  final sortie570 = DateTime.utc(2026, 12, 20, 10, 57);
  final installee = DateTime.utc(2026, 12, 20, 13, 0);

  test('5.70 remplace 5.65 même installée à la main après sa sortie', () {
    expect(
      persoUpdateIsNewer(
        published: sortie570,
        installed: installee,
        releaseVersion: '5.70',
        currentVersion: '5.65',
      ),
      isTrue,
    );
  });

  test('une version plus ancienne n’est jamais proposée', () {
    expect(
      persoUpdateIsNewer(
        published: installee.add(const Duration(hours: 1)),
        installed: sortie570,
        releaseVersion: '5.65',
        currentVersion: '5.71',
      ),
      isFalse,
    );
  });

  test('même numéro ou numéro absent : la date décide, comme avant', () {
    expect(
      persoUpdateIsNewer(
        published: installee,
        installed: sortie570,
        releaseVersion: '5.70',
        currentVersion: '5.70',
      ),
      isTrue,
    );
    expect(
      persoUpdateIsNewer(
        published: sortie570,
        installed: installee,
        releaseVersion: null,
        currentVersion: '5.65',
      ),
      isFalse,
    );
    expect(
      persoUpdateIsNewer(
        published: null,
        installed: installee,
        releaseVersion: '5.65',
        currentVersion: '5.65',
      ),
      isFalse,
    );
  });

  test('les numéros se comparent partie par partie', () {
    expect(compareVjodVersions('5.70', '5.65'), 1);
    expect(compareVjodVersions('5.9', '5.10'), -1);
    expect(compareVjodVersions('5.70', '5.70.0'), 0);
    expect(compareVjodVersions('essai', '5.70'), isNull);
  });

  test('essai illisible : pas de « à jour » trompeur sur la version validée', () {
    expect(trialFallsBackToValidated(404), isTrue);
    expect(trialFallsBackToValidated(403), isFalse);
    expect(trialFallsBackToValidated(null), isFalse);
    expect(trialFallsBackToValidated(500), isFalse);
  });

  group('un APK en retard sur le titre de la version', () {
    // La 5.94 du téléphone est sortie, celle de la télé a échoué : le titre
    // dit 5.94 mais le fichier de la télé est toujours le 5.93 installé.
    bool offered(String? label) => persoUpdateIsNewer(
          published: sortie570,
          installed: installee,
          releaseVersion: persoFileVersion(label: label, title: 'VJOD 5.94'),
          currentVersion: '5.93',
        );

    test('le numéro du fichier passe avant le titre : pas de réinstallation en boucle', () {
      expect(offered('VJOD 5.93'), isFalse);
      expect(offered('VJOD 5.94'), isTrue);
    });

    test('un fichier sans numéro (anciennes versions) garde celui du titre', () {
      expect(persoFileVersion(label: null, title: 'VJOD 5.95'), '5.95');
      expect(persoFileVersion(label: '', title: 'VJOD 5.95'), '5.95');
      expect(persoFileVersion(label: null, title: 'VJOD essai'), isNull);
    });
  });
}
