// VJOD 5.61 : avant de se connecter au PC du pote, VJOD dit s'il est devant
// (jeu ouvert, clavier ou souris touchés il y a peu), sans bloquer.
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/games/game_pc_presence.dart';

GamePcPresence _p({
  String jeu = '',
  String ecran = '',
  int inactif = 3600,
  bool verrou = false,
  int age = 10,
}) =>
    GamePcPresence.fromJson({
      'jeu': jeu,
      'plein_ecran': ecran,
      'inactif': inactif,
      'verrou': verrou,
      'recu': 1.0,
      'age': age,
    })!;

void main() {
  test('rien reçu : pas de détecteur, pas d\'avertissement', () {
    expect(GamePcPresence.fromJson(<String, dynamic>{}), isNull);
    expect(GamePcPresence.fromJson(null), isNull);
    expect(gamePcPresenceWarning(null), isNull);
    expect(gamePcPresenceLine(null), contains('pas de détecteur'));
  });

  test('jeu ouvert : on prévient', () {
    expect(gamePcPresenceWarning(_p(jeu: 'Elden Ring')),
        'Ton pote joue à Elden Ring en ce moment.');
  });

  test('clavier ou souris touchés il y a peu : on prévient', () {
    expect(gamePcPresenceWarning(_p(inactif: 5)),
        'Ton pote utilise son PC en ce moment.');
    // 2 min sans rien au moment de l'envoi + 1 min depuis
    expect(gamePcPresenceWarning(_p(inactif: 120, age: 60)),
        'Ton pote a utilisé son PC il y a 3 min.');
    // au-delà de 5 min : personne
    expect(gamePcPresenceWarning(_p(inactif: 290, age: 30)), isNull);
  });

  test('plein écran : compte tant que la souris a bougé il y a moins de 30 min', () {
    expect(gamePcPresenceWarning(_p(ecran: 'VLC', inactif: 1200)),
        'Ton pote a VLC ouvert en plein écran.');
    expect(gamePcPresenceWarning(_p(ecran: 'VLC', inactif: 4000)), isNull);
  });

  test('session verrouillée, état trop vieux ou PC déjà diffusé : rien', () {
    expect(gamePcPresenceWarning(_p(jeu: 'Hades', verrou: true)), isNull);
    expect(gamePcPresenceWarning(_p(jeu: 'Hades', age: 400)), isNull);
    expect(gamePcPresenceWarning(_p(jeu: 'Hades'), busy: true), isNull);
  });

  test('la ligne « Sur place »', () {
    expect(gamePcPresenceLine(_p(age: 600)),
        'Sur place : pas de nouvelles depuis 10 min (PC éteint ou en veille).');
    expect(gamePcPresenceLine(_p(inactif: 3590)),
        'Sur place : personne depuis 1 h.');
    expect(gamePcPresenceLine(_p(verrou: true)),
        'Sur place : personne (session verrouillée).');
    expect(gamePcPresenceLine(_p(jeu: 'Hades')),
        'Sur place : Ton pote joue à Hades en ce moment.');
  });

  test('la ligne PowerShell pour le pote', () {
    final url = gamePcDetectorUrl('https://seedbox.example/iptv/', 'Ab_-9');
    expect(url, 'https://seedbox.example/iptv/tv/api/pc_ami/etat?j=Ab_-9');
    expect(gamePcDetectorCommand(url),
        "\$u='$url'; irm (\$u.Replace('/etat?','/script?')) | iex");
    expect(gamePcDetectorCommand(url, retirer: true), startsWith(r'$retirer=1; $u='));
    final message = gamePcDetectorMessage(url);
    expect(message, contains(gamePcDetectorCommand(url)));
    expect(message, contains(gamePcDetectorCommand(url, retirer: true)));
  });
}
