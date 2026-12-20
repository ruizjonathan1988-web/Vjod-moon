/// VJOD 5.60 : les applis qu'il faut pour jouer sur le PC d'un ami, et où
/// les installer en un appui, selon l'appareil.
///
/// Sur cet appareil : Moonlight (joue le PC) et Tailscale (le relie au PC).
/// Sur le PC du pote : Sunshine (partage ses jeux) et Tailscale.
///
/// Logique pure, testée dans `test/util/games/game_pc_apps_test.dart`.
library;

import 'game_pc.dart';
import 'game_pc_presence.dart';

/// Où l'appli doit être installée.
enum GamePcAppPlace { here, friendPc }

class GamePcApp {
  final String name;

  /// À quoi elle sert, en une ligne.
  final String why;
  final GamePcAppPlace place;

  /// Ses paquets Android connus (vide hors Android ou pour le PC).
  final List<String> androidPackages;

  /// La page où la télécharger (navigateur), sauf sur Android.
  final String url;

  const GamePcApp({
    required this.name,
    required this.why,
    required this.place,
    required this.url,
    this.androidPackages = const [],
  });

  /// Installable depuis le magasin d'applis de cet appareil (Android).
  bool get fromStore => androidPackages.isNotEmpty;
}

const tailscalePackages = ['com.tailscale.ipn'];

const sunshineUrl = 'https://github.com/LizardByte/Sunshine/releases/latest';
const tailscaleWindowsUrl = 'https://tailscale.com/download/windows';

/// Les applis à installer : d'abord celles de cet appareil, puis celles du
/// PC du pote. [android] : VJOD tourne sur Android (téléphone, Fold, TV).
List<GamePcApp> gamePcApps({required bool android}) => [
  GamePcApp(
    name: 'Moonlight',
    why: 'Pour jouer au PC depuis cet appareil',
    place: GamePcAppPlace.here,
    androidPackages: android ? moonlightPackages : const [],
    url: 'https://moonlight-stream.org/',
  ),
  GamePcApp(
    name: 'Tailscale',
    why: 'Pour joindre le PC du pote depuis n’importe où',
    place: GamePcAppPlace.here,
    androidPackages: android ? tailscalePackages : const [],
    url: 'https://tailscale.com/download',
  ),
  const GamePcApp(
    name: 'Sunshine',
    why: 'Sur le PC du pote : partage ses jeux',
    place: GamePcAppPlace.friendPc,
    url: sunshineUrl,
  ),
  const GamePcApp(
    name: 'Tailscale',
    why: 'Sur le PC du pote : le rend joignable',
    place: GamePcAppPlace.friendPc,
    url: tailscaleWindowsUrl,
  ),
];

/// Le message à envoyer au pote, liens compris, pour qu'il installe tout
/// sur son PC sans rien chercher. [detectorUrl] (VJOD 5.61, Ma TV 3.129) :
/// ajoute la ligne PowerShell du détecteur sur place.
String gamePcFriendMessage({String? detectorUrl}) {
  final text = StringBuffer(
    'Pour que je joue sur ton PC avec VJOD, installe ces deux applis '
    '(gratuites) :\n'
    '1. Sunshine : $sunshineUrl\n'
    '2. Tailscale : $tailscaleWindowsUrl\n'
    'Ensuite, avec TON compte Tailscale (pas le mien) :\n'
    '- Partage seulement ce PC avec moi (Machines › Share), rien d’autre '
    'de ton réseau.\n'
    '- Dans Sunshine : manette seulement si tu veux (clavier et souris '
    'coupés), page de réglage réservée à ton PC, UPnP coupé, et ajoute '
    'les jeux que tu me prêtes (ou « Playnite plein écran » pour toute ta '
    'bibliothèque). Jamais « Desktop ».\n'
    '- Envoie-moi l’adresse 100.x.x.x de ce PC et le nom exact de chaque '
    'jeu ajouté.\n'
    'Je l’appaire une fois dans Moonlight avec un code que tu valides chez '
    'toi : je n’ai jamais ton mot de passe Sunshine, et tu peux me couper '
    'quand tu veux (Sunshine › Clients, ou retirer le partage Tailscale).',
  );
  if (detectorUrl != null && detectorUrl.isNotEmpty) {
    text.write(
      '\n\n3. Pour que VJOD me prévienne quand tu es sur ton PC (et que je '
      'ne te coupe pas en pleine partie) : touche Windows, tape PowerShell, '
      'Entrée, colle cette ligne puis Entrée :\n\n'
      '${gamePcDetectorCommand(detectorUrl)}\n\n'
      'Il envoie seulement, chaque minute : le jeu Steam ouvert, l’appli en '
      'plein écran, et depuis combien de temps clavier et souris n’ont pas '
      'bougé. Rien à installer, aucun port ouvert. Pour l’enlever :\n\n'
      '${gamePcDetectorCommand(detectorUrl, retirer: true)}',
    );
  }
  return text.toString();
}
