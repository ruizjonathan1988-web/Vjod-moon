import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/voice_command.dart';

void main() {
  group('VoiceCommand.parse', () {
    VoiceCommand? p(String s, {bool force = false}) =>
        VoiceCommand.parse(s, forcePlay: force);

    test('« mets Coco » lance Coco', () {
      final c = p('mets Coco')!;
      expect(c.query, 'Coco');
      expect(c.play, isTrue);
    });

    test('Ok Google, verbe, genre et fin de phrase enlevés', () {
      final c = p('Ok Google, mets le film Coco sur VJOD')!;
      expect(c.query, 'Coco');
      expect(c.play, isTrue);
      expect(p('lance la série Lupin s\'il te plaît')!.query, 'Lupin');
      expect(p('je veux regarder le dessin animé Le Roi lion')!.query,
          'Le Roi lion');
      expect(p('mets-moi Astérix et Obélix')!.query, 'Astérix et Obélix');
      expect(p('regarde l\'épisode Pilote')!.query, 'Pilote');
    });

    test('un titre seul cherche sans lancer', () {
      final c = p('Coco')!;
      expect(c.query, 'Coco');
      expect(c.play, isFalse);
    });

    test('l\'Assistant peut demander la lecture d\'un titre seul', () {
      final c = p('Coco', force: true)!;
      expect(c.query, 'Coco');
      expect(c.play, isTrue);
    });

    test('phrase vide ou sans titre', () {
      expect(p(''), isNull);
      expect(VoiceCommand.parse(null), isNull);
      expect(p('mets sur VJOD'), isNull);
    });
  });

  group('VoiceCommand.pickBest', () {
    test('le titre exact gagne, sans accents ni majuscules', () {
      expect(VoiceCommand.pickBest('coco', ['Coco Chanel', 'Coco']), 1);
      expect(VoiceCommand.pickBest('asterix', ['Astérix', 'Obélix']), 0);
    });

    test('article ignoré : « roi lion » trouve « Le Roi lion »', () {
      expect(VoiceCommand.pickBest('roi lion', ['Le Roi lion', 'Lion']), 0);
    });

    test('un seul titre qui commence par la phrase', () {
      expect(
        VoiceCommand.pickBest('Avatar', ['Avatar : la voie de l\'eau', 'Up']),
        0,
      );
    });

    test('hésitation : on laisse choisir', () {
      expect(VoiceCommand.pickBest('Dune', ['Dune', 'Dune']), isNull);
      expect(
        VoiceCommand.pickBest('Star', ['Star Wars', 'Star Trek', 'A Star']),
        isNull,
      );
      expect(VoiceCommand.pickBest('Coco', []), isNull);
    });

    test('un seul résultat : on le lance', () {
      expect(VoiceCommand.pickBest('Coko', ['Coco']), 0);
    });
  });
}
