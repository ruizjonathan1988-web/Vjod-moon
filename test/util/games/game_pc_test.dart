import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/games/game_pc.dart';

void main() {
  group('Adresses de Sunshine', () {
    test('une adresse nue prend le port 47989 pour l\'état', () {
      expect(gamePcStatusUri('100.64.1.2').toString(),
          'http://100.64.1.2:47989/serverinfo');
    });

    test('un port tapé est respecté, le schéma ignoré', () {
      expect(gamePcStatusUri('https://pc:48989/truc').toString(),
          'http://pc:48989/serverinfo');
    });

    test('rien d\'exploitable donne null', () {
      expect(gamePcStatusUri(''), isNull);
      expect(gamePcStatusUri('   '), isNull);
      expect(const GamePcConfig().isSet, isFalse);
      expect(const GamePcConfig(address: '100.64.1.2').isSet, isTrue);
    });
  });

  group('Voyant (serverinfo)', () {
    test('libre', () {
      final s = parseServerInfo(
          '<root status_code="200"><hostname>PC-MAX</hostname>'
          '<currentgame>0</currentgame><state>SUNSHINE_SERVER_FREE</state></root>');
      expect(s.state, GamePcState.free);
      expect(s.hostname, 'PC-MAX');
    });

    test('occupé', () {
      final s = parseServerInfo(
          '<root><currentgame>881448767</currentgame>'
          '<state>SUNSHINE_SERVER_BUSY</state></root>');
      expect(s.state, GamePcState.busy);
      expect(s.currentGame, 881448767);
    });

    test('réponse incompréhensible = hors ligne', () {
      expect(parseServerInfo('<html>erreur</html>').state, GamePcState.offline);
      expect(parseServerInfo('').state, GamePcState.offline);
    });

    test('textes du voyant', () {
      expect(gamePcStateLabel(GamePcState.free), 'Libre');
      expect(gamePcStateLabel(GamePcState.busy), 'Occupé');
      expect(gamePcStateLabel(GamePcState.offline), 'Éteint ou injoignable');
    });
  });

  group('Jeux tapés à la main', () {
    test('un par ligne, sans bureau, vides ni doublons', () {
      final games = parseGamePcGames(
          'Desktop\n Elden Ring \n\nelden ring\r\nPlaynite plein écran\nBureau');
      expect(games, const [
        GamePcGame('Elden Ring', 0),
        GamePcGame('Playnite plein écran', 1),
      ]);
      expect(parseGamePcGames(''), isEmpty);
    });

    test('200 jeux au plus, noms trop longs écartés', () {
      final many = List.generate(250, (i) => 'Jeu $i').join('\n');
      expect(parseGamePcGames(many).length, 200);
      expect(parseGamePcGames('x' * 121), isEmpty);
    });
  });

  group('Configuration', () {
    test('aller-retour, sans aucun secret', () {
      const config = GamePcConfig(
        id: 'pc-phil',
        name: 'PC de Phil',
        address: '100.64.1.2',
        pcName: 'PC-PHIL',
        games: [GamePcGame('Elden Ring', 0)],
        profiles: ['phil', 'juan'],
        at: 5,
      );
      final back = GamePcConfig.decode(config.encode());
      expect(back.id, 'pc-phil');
      expect(back.label, 'PC de Phil');
      expect(back.address, '100.64.1.2');
      expect(back.pcName, 'PC-PHIL');
      expect(back.games, const [GamePcGame('Elden Ring', 0)]);
      expect(back.profiles, ['phil', 'juan']);
      expect(back.at, 5);
      final text = config.encode().toLowerCase();
      for (final word in ['password', 'mot de passe', 'sunshineuser', 'freebox', 'token', 'jeton']) {
        expect(text, isNot(contains(word)));
      }
    });

    test('l\'ancien format est lu, ses secrets ignorés', () {
      final old = GamePcConfig.decode(
          '{"address":"pc","pcName":"PC-MAX","sunshineUser":"max",'
          '"password":"secret","games":[{"name":"A","index":4},{"name":1}]}');
      expect(old.address, 'pc');
      expect(old.pcName, 'PC-MAX');
      expect(old.games, const [GamePcGame('A', 0)]);
      expect(old.encode(), isNot(contains('max"')));
      expect(old.encode(), isNot(contains('secret')));
      expect(old.label, 'PC de ton pote');
    });

    test('texte abîmé = configuration vide', () {
      expect(GamePcConfig.decode(null).isSet, isFalse);
      expect(GamePcConfig.decode('{cassé').isSet, isFalse);
      expect(GamePcConfig.decode('[1,2]').games, isEmpty);
    });
  });

  group('Moonlight', () {
    test('le nom tapé passe avant celui de Sunshine', () {
      const status = GamePcStatus(GamePcState.free, hostname: 'PC-SUNSHINE');
      expect(moonlightPcName(const GamePcConfig(pcName: ' Max '), status), 'Max');
      expect(moonlightPcName(const GamePcConfig(), status), 'PC-SUNSHINE');
    });

    test('extras de lancement', () {
      expect(moonlightExtras('PC-MAX', 'Elden Ring'),
          {'Name': 'PC-MAX', 'AppName': 'Elden Ring'});
      expect(moonlightExtras('PC-MAX'), {'Name': 'PC-MAX'});
      expect(moonlightExtras('PC-MAX', '  '), {'Name': 'PC-MAX'});
    });

    test('paquets et activité', () {
      expect(moonlightPackages.first, 'com.limelight');
      expect(moonlightTrampoline, 'com.limelight.ShortcutTrampoline');
    });
  });
}
