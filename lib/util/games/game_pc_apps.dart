/// VJOD 5.60 : les applis qu'il faut pour jouer sur le PC d'un ami, et où
/// les installer en un appui, selon l'appareil.
///
/// Sur cet appareil : Moonlight (joue le PC) et Tailscale (le relie au PC).
/// Sur le PC du pote : Sunshine (partage ses jeux) et Tailscale.
///
/// Logique pure, testée dans `test/util/games/game_pc_apps_test.dart`.
library;

import 'game_pc.dart';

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
/// sur son PC sans rien chercher.
String gamePcFriendMessage() =>
    'Pour que je joue sur ton PC avec VJOD, installe ces deux applis '
    '(gratuites) :\n'
    '1. Sunshine : $sunshineUrl\n'
    '2. Tailscale : $tailscaleWindowsUrl\n'
    'Puis connecte Tailscale avec le même compte que moi et dis-moi '
    'l’adresse 100.x.x.x qu’il affiche.';
