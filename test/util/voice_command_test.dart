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

    test('d’autres façons de demander', () {
      for (final s in [
        'mets-nous Titanic',
        'remets Titanic',
        'tu peux me mettre Titanic',
        'peux-tu lancer Titanic',
        'j’aimerais regarder Titanic',
        'mets l’épisode suivant de Titanic',
      ]) {
        final c = p(s)!;
        expect((c.query, c.play), ('Titanic', true), reason: s);
      }
    });

    test('« cherche » cherche sans lancer', () {
      for (final s in ['cherche Coco', 'trouve-moi Coco', 'Ok Google, cherche le film Coco sur VJOD']) {
        final c = p(s, force: true)!;
        expect((c.query, c.play, c.searchOnly), ('Coco', false, true), reason: s);
      }
      expect(p('cherche Joue-la comme Beckham')!.query, 'Joue-la comme Beckham');
      expect(p('Recherche Susan désespérément')!.query, 'Recherche Susan désespérément');
    });

    test('phrase vide ou sans titre', () {
      expect(p(''), isNull);
      expect(VoiceCommand.parse(null), isNull);
      expect(p('mets sur VJOD'), isNull);
    });

    test('les chaînes par leur nom, leur numéro ou « la une »', () {
      expect(p('mets TF1')!.kind, VoiceKind.any);
      final c = p('mets la chaîne 15')!;
      expect((c.query, c.kind), ('15', VoiceKind.channel));
      expect(p('mets la 6 sur VJOD')!.query, 'M6');
      expect(p('mets la 6')!.kind, VoiceKind.channel);
      expect(p('mets la une')!.query, 'TF1');
      expect(p('mets la 21')!.query, '21');
      expect(p('mets canal plus sport')!.query, 'Canal+ sport');
      expect(p('zappe sur Arte')!.kind, VoiceKind.channel);
    });

    test('les jeux, avec ou sans leur console', () {
      final c = p('joue à Super Mario Kart')!;
      expect((c.query, c.kind, c.play), ('Super Mario Kart', VoiceKind.game, true));
      expect(p('lance le jeu Sonic')!.kind, VoiceKind.game);
      expect(p('je veux jouer au jeu Tetris')!.query, 'Tetris');
      final t = p('lance Tetris sur la Game Boy')!;
      expect((t.query, t.kind, t.console), ('Tetris', VoiceKind.game, 'gameboy'));
      expect(p('joue Coco')!.kind, VoiceKind.any);
    });

    test('un titre qui commence comme une précision reste entier', () {
      final c = p('mets Le Jeu de la dame')!;
      expect((c.query, c.kind), ('Le Jeu de la dame', VoiceKind.any));
      expect(p('mets le film Le Jeu')!.query, 'Le Jeu');
      expect(p('mets la 7e compagnie')!.query, 'la 7e compagnie');
    });
  });

  group('VoiceCommand.choose', () {
    const channels = <VoiceChannel>[
      (name: 'TF1', number: 901, country: 'BE'),
      (name: 'TF1', number: 1, country: 'FR'),
      (name: 'TF1 Séries Films', number: 20, country: 'FR'),
      (name: 'BFM TV', number: 13, country: 'FR'),
      (name: 'BFM Business', number: 40, country: 'FR'),
      (name: "L'Équipe", number: 21, country: 'FR'),
      (name: 'beIN SPORTS 1', number: 50, country: 'FR'),
      (name: 'Canal+', number: 4, country: 'FR'),
    ];
    const games = <VoiceGame>[
      (title: 'Tetris (World)', consoles: ['Game Boy']),
      (title: 'Tetris', consoles: ['NES']),
      (title: 'Sonic The Hedgehog (Europe)', consoles: ['Mega Drive']),
      (title: 'Sonic The Hedgehog (USA)', consoles: ['Mega Drive']),
      (title: 'Mario Kart 64', consoles: ['Nintendo 64']),
    ];

    (VoiceKind?, int) pick(
      String phrase, {
      List<String>? videos = const [],
      List<VoiceChannel>? ch = channels,
      List<VoiceGame>? g = games,
      bool lastCall = false,
    }) {
      final d = VoiceCommand.parse(phrase)!
          .choose(videos: videos, channels: ch, games: g, lastCall: lastCall);
      return (d.kind, d.index);
    }

    test('la chaîne française du nom demandé', () {
      expect(pick('mets TF1'), (VoiceKind.channel, 1));
      expect(pick('mets la 1'), (VoiceKind.channel, 1));
      expect(pick("mets la chaîne l'équipe"), (VoiceKind.channel, 5));
      expect(pick('mets bein sport 1'), (VoiceKind.channel, 6));
      expect(pick('mets canal plus'), (VoiceKind.channel, 7));
      expect(pick('mets la chaîne 13'), (VoiceKind.channel, 3));
      expect(pick('mets BFM'), (VoiceKind.channel, 3));
    });

    test('« mets sur TF1 », « mets-moi sur la 2 », « La Chaîne Météo »', () {
      const more = <VoiceChannel>[
        ...channels,
        (name: 'France 2', number: 2, country: 'FR'),
        (name: 'La Chaîne Météo', number: 60, country: 'FR'),
      ];
      expect(pick('mets sur TF1'), (VoiceKind.channel, 1));
      expect(pick('mets-moi sur la 1 sur VJOD'), (VoiceKind.channel, 1));
      expect(pick('mets-moi sur la 2', ch: more), (VoiceKind.channel, 8));
      expect(pick('mets sur la 21'), (VoiceKind.channel, 5));
      expect(pick('mets sur la chaîne 13'), (VoiceKind.channel, 3));
      expect(pick('mets la chaîne numéro 13'), (VoiceKind.channel, 3));
      expect(pick('mets la chaîne météo', ch: more), (VoiceKind.channel, 9));
      expect(pick('mets sur la chaîne météo', ch: more), (VoiceKind.channel, 9));
      expect(pick('allume TF1'), (VoiceKind.channel, 1));
    });

    test('« Nous » et « Moi » peuvent être le début du titre', () {
      expect(pick('mets Nous finirons ensemble', videos: ['Ensemble', 'Nous finirons ensemble']), (VoiceKind.video, 1));
      expect(pick('mets Moi, moche et méchant', videos: ['Méchant', 'Moi, moche et méchant']), (VoiceKind.video, 1));
      expect(pick('mets-nous Titanic', videos: ['Titanic', 'Titanic 2']), (VoiceKind.video, 0));
    });

    test('un titre qui commence par « Sur » reste un titre', () {
      expect(pick('mets Sur écoute', videos: ['Sur écoute']), (VoiceKind.video, 0));
      expect(pick('mets Sur la route de Madison', videos: ['Sur la route de Madison']), (VoiceKind.video, 0));
      expect(pick('mets Sur la route de Madison', videos: ['Sur la route', 'Madison']), (null, -1));
    });

    test('un jeu, et la console quand il y en a deux', () {
      expect(pick('joue à Sonic the Hedgehog'), (VoiceKind.game, 2));
      expect(pick('joue à Tetris'), (null, -1));
      expect(pick('joue à Tetris sur NES'), (VoiceKind.game, 1));
      expect(pick('lance le jeu Mario Kart'), (VoiceKind.game, 4));
      expect(pick('lance Mario Kart'), (null, -1), reason: 'pas dit que c’est un jeu');
    });

    test('un film du nom exact passe avant, comme avant la 5.85', () {
      expect(pick('mets Coco', videos: ['Coco'], ch: null, g: null), (VoiceKind.video, 0));
      expect(pick('mets TF1', videos: ['TF1, une histoire']), (VoiceKind.channel, 1));
      expect(pick('mets Avatar', videos: ['Avatar : la voie de l’eau']), (VoiceKind.video, 0));
      expect(pick('mets Dune', videos: ['Dune', 'Dune']), (null, -1));
    });

    test('on attend les sources utiles, pas au-delà du délai', () {
      final tf1 = VoiceCommand.parse('mets TF1')!;
      expect(tf1.choose(videos: const []).wait, isTrue);
      expect(tf1.choose(videos: const [], lastCall: true).wait, isFalse);
      expect(pick('mets la 1', videos: null, g: null), (VoiceKind.channel, 1));
      expect(pick('joue à Tetris sur NES', videos: null, ch: null), (VoiceKind.game, 1));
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
