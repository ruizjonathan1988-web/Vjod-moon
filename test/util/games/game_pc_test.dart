import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/games/game_pc.dart';

void main() {
  group('Adresses de Sunshine', () {
    test('une adresse nue prend le port 47989 pour l\'état', () {
      expect(gamePcStatusUri('100.64.1.2').toString(),
          'http://100.64.1.2:47989/serverinfo');
    });

    test('la liste des jeux est en HTTPS sur le port suivant', () {
      expect(gamePcAppsUri('pc-de-max').toString(),
          'https://pc-de-max:47990/api/apps');
      expect(gamePcCoverUri('pc-de-max', 3).toString(),
          'https://pc-de-max:47990/api/covers/3');
    });

    test('un port tapé est respecté, le schéma ignoré', () {
      expect(gamePcStatusUri('https://pc:48989/truc').toString(),
          'http://pc:48989/serverinfo');
      expect(gamePcAppsUri('pc:48989').toString(),
          'https://pc:48990/api/apps');
    });

    test('rien d\'exploitable donne null', () {
      expect(gamePcStatusUri(''), isNull);
      expect(gamePcStatusUri('   '), isNull);
      expect(gamePcCoverUri('pc', -1), isNull);
      expect(const GamePcConfig().isSet, isFalse);
      expect(const GamePcConfig(address: '100.64.1.2').isSet, isTrue);
    });

    test('identification Basic', () {
      expect(sunshineAuthHeader('max', 'secret'), 'Basic bWF4OnNlY3JldA==');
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

  group('Liste des jeux (/api/apps)', () {
    test('garde la place de chaque jeu, retire le bureau et les doublons', () {
      final games = parseSunshineApps('{"apps":['
          '{"name":"Desktop"},'
          '{"name":"Steam Big Picture"},'
          '{"name":" Elden Ring "},'
          '{"name":""},'
          '{"name":"elden ring"},'
          '{"cmd":"sans nom"},'
          '{"name":"Forza Horizon 5"}]}');
      expect(games, const [
        GamePcGame('Steam Big Picture', 1),
        GamePcGame('Elden Ring', 2),
        GamePcGame('Forza Horizon 5', 6),
      ]);
    });

    test('réponse illisible = null', () {
      expect(parseSunshineApps('pas du json'), isNull);
      expect(parseSunshineApps('{"autre":1}'), isNull);
      expect(parseSunshineApps('{"apps":[]}'), isEmpty);
    });
  });

  group('Configuration', () {
    test('aller-retour', () {
      const config = GamePcConfig(
        address: '100.64.1.2',
        pcName: 'PC-MAX',
        sunshineUser: 'max',
        games: [GamePcGame('Elden Ring', 2)],
      );
      final back = GamePcConfig.decode(config.encode());
      expect(back.address, '100.64.1.2');
      expect(back.pcName, 'PC-MAX');
      expect(back.sunshineUser, 'max');
      expect(back.games, const [GamePcGame('Elden Ring', 2)]);
    });

    test('le mot de passe n\'est jamais dans les préférences', () {
      const config = GamePcConfig(address: 'pc', sunshineUser: 'max');
      expect(config.encode().toLowerCase(), isNot(contains('password')));
    });

    test('texte abîmé = configuration vide', () {
      expect(GamePcConfig.decode(null).isSet, isFalse);
      expect(GamePcConfig.decode('{cassé').isSet, isFalse);
      expect(GamePcConfig.decode('[1,2]').games, isEmpty);
      expect(
        GamePcConfig.decode('{"address":"pc","games":[{"name":1},{"name":"A","index":0}]}')
            .games,
        const [GamePcGame('A', 0)],
      );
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
