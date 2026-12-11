import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/vjod/xtream_catalog.dart';

void main() {
  group('Libellé des langues audio', () {
    test('français seul : VF', () {
      expect(audioLanguagesLabel(['fr']), 'VF');
    });

    test('français et une autre langue : VF + VO', () {
      expect(audioLanguagesLabel(['fr', 'en']), 'VF + VO');
      expect(audioLanguagesLabel(['en', 'fr']), 'VF + VO');
    });

    test('français et plusieurs autres : VF + 2 VO', () {
      expect(audioLanguagesLabel(['fr', 'en', 'es']), 'VF + 2 VO');
    });

    test('une seule langue étrangère : nommée en français', () {
      expect(audioLanguagesLabel(['en']), 'VO anglaise');
      expect(audioLanguagesLabel(['es']), 'VO espagnole');
      expect(audioLanguagesLabel(['de']), 'VO allemande');
      expect(audioLanguagesLabel(['it']), 'VO italienne');
      expect(audioLanguagesLabel(['ar']), 'VO arabe');
      expect(audioLanguagesLabel(['ru']), 'VO russe');
      expect(audioLanguagesLabel(['ja']), 'VO japonaise');
    });

    test('deux langues étrangères connues', () {
      expect(audioLanguagesLabel(['en', 'es']), 'VO anglaise + espagnole');
    });

    test('langue inconnue ou trop nombreuses', () {
      expect(audioLanguagesLabel(['xx']), 'VO');
      expect(audioLanguagesLabel(['en', 'xx']), '2 langues');
      expect(audioLanguagesLabel(['en', 'es', 'de']), '3 langues');
    });

    test('multi : Multi-langues', () {
      expect(audioLanguagesLabel(['multi']), 'Multi-langues');
      expect(audioLanguagesLabel(['fr', 'multi']), 'Multi-langues');
    });

    test('vide ou pistes non étiquetées : rien', () {
      expect(audioLanguagesLabel(const []), '');
      expect(audioLanguagesLabel(['und']), '');
      expect(audioLanguagesLabel(['fr', 'und']), 'VF');
    });

    test('codes à trois lettres, majuscules et doublons tolérés', () {
      expect(audioLanguagesLabel(['FRE', 'eng']), 'VF + VO');
      expect(audioLanguagesLabel(['fr', 'FR']), 'VF');
    });

    test('aucun mot anglais dans les libellés', () {
      for (final l in [
        ['fr'], ['fr', 'en'], ['en'], ['multi'], ['en', 'es', 'de'],
      ]) {
        final label = audioLanguagesLabel(l);
        expect(label.toLowerCase(), isNot(contains('english')));
        expect(label.toLowerCase(), isNot(contains('language')));
      }
    });
  });

  group('Champ langs des sources Ma TV', () {
    test('présent : lu dans l\'ordre des pistes', () {
      final s = MaTvVodSource.fromJson({'src': 1, 'provider': 'p', 'h': 1080, 'langs': ['fr', 'en']});
      expect(s.langs, ['fr', 'en']);
      expect(s.audioLabel, 'VF + VO');
      expect(s.shownQuality, '1080p');
    });

    test('absent : liste vide, pas de libellé', () {
      final s = MaTvVodSource.fromJson({'src': 1, 'provider': 'p'});
      expect(s.langs, isEmpty);
      expect(s.audioLabel, '');
    });

    test('mal formé : ignoré sans erreur', () {
      expect(MaTvVodSource.fromJson({'src': 1, 'langs': 12}).langs, isEmpty);
      expect(MaTvVodSource.fromJson({'src': 1, 'langs': {'a': 'fr'}}).langs, isEmpty);
      expect(MaTvVodSource.fromJson({'src': 1, 'langs': null}).langs, isEmpty);
      expect(MaTvVodSource.fromJson({'src': 1, 'langs': [null, 3, ' FR ', '', 'en', 'fr']}).langs, ['fr', 'en']);
    });

    test('chaîne « fr,en » acceptée', () {
      expect(parseAudioLangs('fr,en'), ['fr', 'en']);
      expect(parseAudioLangs(''), isEmpty);
    });
  });
}
