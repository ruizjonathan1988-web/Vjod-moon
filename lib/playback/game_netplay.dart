import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../util/game_cores.dart';

/// Jeu en réseau : une partie, jusqu'à quatre joueurs sur un à quatre
/// appareils, chacun chez soi.
///
/// Le moteur est dans l'hôte libretro (native/libretro_host/lh_netplay.c) :
/// tous les appareils font tourner la même partie et s'échangent leurs
/// manettes image par image, en passant par l'hôte. Ici : le choix « créer »
/// ou « rejoindre », l'état de la partie et les adresses à donner à ses amis
/// (Tailscale d'abord).

/// Joueurs dans une partie en réseau (LH_NP_MAX_PLAYERS).
const int netplayMaxPlayers = 4;

/// Les ports de cet appareil qui jouent en réseau : le port 0 toujours, plus
/// ceux des manettes branchées et des téléphones-manettes. Chacun reçoit une
/// place dans la partie, dans l'ordre (bit 0 = port 0).
int netplayLocalPortsMask(Iterable<int> ports) {
  var mask = 1;
  for (final p in ports) {
    if (p >= 0 && p < netplayMaxPlayers) mask |= 1 << p;
  }
  return mask;
}

/// Le port d'écoute de l'hôte (LH_NP_DEFAULT_PORT).
const int netplayDefaultPort = 55436;

/// Le délai par défaut, en images (LH_NP_DEFAULT_DELAY) : environ 50 ms.
const int netplayDefaultDelay = 3;

/// VJOD 5.57 : par Ma TV, le trajet passe par la seedbox (10 à 30 ms de
/// plus) : une image d'avance en plus, environ 67 ms.
const int netplayRelayDelay = 4;

/// Les cœurs où jouer à deux a un sens et marche : consoles de salon et
/// arcade. Pas les portables (Game Boy, DS, PSP…), qui se jouent seul.
const Set<String> netplayCores = {
  'fceumm',
  'snes9x',
  'genesis_plus_gx',
  'pcsx_rearmed',
  'fbneo',
  'mupen64plus_next',
  'mednafen_pce_fast',
  'stella',
  'prosystem',
};

/// Si la console [system] (nom EmulatorJS, comme `LocalGame.system` ou
/// `game.core`) se joue à deux en ligne. Android seulement pour l'instant.
bool netplaySupportedFor(String system, {bool? android}) {
  if (!(android ?? (!kIsWeb && Platform.isAndroid))) return false;
  final coreId = libretroCoreId(system);
  return coreId != null && netplayCores.contains(coreId);
}

/// VJOD 5.58 : « Jouer à deux » seulement si le jeu se joue à plusieurs.
/// [players] vient de la fiche (base de jeux du serveur ou RomM) ; null
/// quand on ne sait pas : le bouton reste, pour ne pas le perdre sur un jeu à
/// deux mal renseigné.
bool netplayFitsPlayers(int? players) => players == null || players >= 2;

/// Ce que l'écran de jeu doit faire en plus : créer la partie, ou rejoindre
/// celle d'un ami.
@immutable
class NetplaySetup {
  const NetplaySetup.host({
    this.port = netplayDefaultPort,
    this.delay = netplayDefaultDelay,
  }) : isHost = true,
       address = null,
       viaMaTv = false,
       code = null;

  const NetplaySetup.join(String this.address, {this.port = netplayDefaultPort})
    : isHost = false,
      delay = netplayDefaultDelay,
      viaMaTv = false,
      code = null;

  /// VJOD 5.57 : créer la partie chez Ma TV (sans Tailscale). Le code à
  /// donner à l'ami arrive au lancement du jeu.
  const NetplaySetup.hostViaMaTv()
    : isHost = true,
      address = null,
      port = netplayDefaultPort,
      delay = netplayRelayDelay,
      viaMaTv = true,
      code = null;

  /// VJOD 5.57 : rejoindre la partie [code] (4 chiffres) par Ma TV.
  const NetplaySetup.joinViaMaTv(String this.code)
    : isHost = false,
      address = null,
      port = netplayDefaultPort,
      delay = netplayRelayDelay,
      viaMaTv = true;

  final bool isHost;
  final String? address;
  final int port;
  final int delay;

  /// La partie passe par Ma TV au lieu d'une adresse directe.
  final bool viaMaTv;

  /// Invité par Ma TV : le code de la partie.
  final String? code;

  /// Invité par Ma TV : la même partie, branchée sur le pont local.
  NetplaySetup localJoin(int localPort) =>
      NetplaySetup.join('127.0.0.1', port: localPort);

  /// Pour l'adresse de l'écran de jeu.
  Map<String, String> toQuery() => isHost
      ? {'np': 'host', if (viaMaTv) 'npVia': 'matv'}
      : viaMaTv
      ? {'np': 'join', 'npCode': code!}
      : {
          'np': 'join',
          'npAddr': address!,
          if (port != netplayDefaultPort) 'npPort': '$port',
        };

  /// L'inverse de [toQuery] ; null sans partie à deux.
  static NetplaySetup? fromQuery(Map<String, String> query) {
    switch (query['np']) {
      case 'host':
        return query['npVia'] == 'matv'
            ? const NetplaySetup.hostViaMaTv()
            : const NetplaySetup.host();
      case 'join':
        final code = query['npCode'] ?? '';
        if (RegExp(r'^\d{4}$').hasMatch(code)) {
          return NetplaySetup.joinViaMaTv(code);
        }
        final parsed = parseNetplayAddress(query['npAddr'] ?? '');
        if (parsed == null) return null;
        final port = int.tryParse(query['npPort'] ?? '') ?? parsed.port;
        return NetplaySetup.join(parsed.host, port: port);
      default:
        return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is NetplaySetup &&
      other.isHost == isHost &&
      other.address == address &&
      other.port == port &&
      other.delay == delay &&
      other.viaMaTv == viaMaTv &&
      other.code == code;

  @override
  int get hashCode => Object.hash(isHost, address, port, delay, viaMaTv, code);
}

/// Une adresse tapée par l'invité, lue : « 100.101.102.103 »,
/// « 100.101.102.103:55436 », « pc-de-jon » (nom Tailscale) ou une IPv6.
/// null si elle est vide ou illisible.
({String host, int port})? parseNetplayAddress(String input) {
  var text = input.trim();
  if (text.isEmpty || text.contains(RegExp(r'\s'))) return null;
  var port = netplayDefaultPort;
  // [IPv6]:port
  final bracket = RegExp(r'^\[([0-9a-fA-F:.]+)\](?::(\d+))?$').firstMatch(text);
  if (bracket != null) {
    if (bracket.group(2) != null) {
      final p = int.tryParse(bracket.group(2)!);
      if (p == null || p < 1 || p > 65535) return null;
      port = p;
    }
    return (host: bracket.group(1)!, port: port);
  }
  // Une IPv6 nue : plusieurs « : ».
  if (':'.allMatches(text).length > 1) {
    return InternetAddress.tryParse(text) == null
        ? null
        : (host: text, port: port);
  }
  final colon = text.lastIndexOf(':');
  if (colon >= 0) {
    final p = int.tryParse(text.substring(colon + 1));
    if (p == null || p < 1 || p > 65535) return null;
    port = p;
    text = text.substring(0, colon);
  }
  if (!RegExp(r'^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$').hasMatch(text)) {
    return null;
  }
  return (host: text, port: port);
}

/// Une adresse Tailscale : 100.64.0.0/10 en IPv4, fd7a:115c:a1e0::/48 en
/// IPv6.
bool isTailscaleAddress(String address) {
  final parsed = InternetAddress.tryParse(address);
  if (parsed == null) return false;
  final b = parsed.rawAddress;
  if (parsed.type == InternetAddressType.IPv4) {
    return b[0] == 100 && (b[1] & 0xC0) == 64;
  }
  return b.length == 16 &&
      b[0] == 0xfd &&
      b[1] == 0x7a &&
      b[2] == 0x11 &&
      b[3] == 0x5c &&
      b[4] == 0xa1 &&
      b[5] == 0xe0;
}

/// Une adresse du réseau de la maison (même Wi-Fi).
bool isHomeNetworkAddress(String address) {
  final parsed = InternetAddress.tryParse(address);
  if (parsed == null || parsed.type != InternetAddressType.IPv4) return false;
  final b = parsed.rawAddress;
  return b[0] == 10 ||
      (b[0] == 172 && b[1] >= 16 && b[1] < 32) ||
      (b[0] == 192 && b[1] == 168);
}

/// Les adresses à donner à son ami, la meilleure d'abord : Tailscale (de
/// chez lui), puis le réseau de la maison (même Wi-Fi). Les autres sont
/// laissées de côté.
List<({String address, bool tailscale})> sortInviteAddresses(
  Iterable<String> addresses,
) {
  final tailscale = <String>[];
  final home = <String>[];
  for (final a in addresses) {
    if (isTailscaleAddress(a)) {
      // L'IPv4 de Tailscale se tape plus facilement que l'IPv6.
      if (InternetAddress.tryParse(a)?.type == InternetAddressType.IPv4) {
        tailscale.insert(0, a);
      } else {
        tailscale.add(a);
      }
    } else if (isHomeNetworkAddress(a)) {
      home.add(a);
    }
  }
  return [
    for (final a in tailscale.toSet()) (address: a, tailscale: true),
    for (final a in home.toSet()) (address: a, tailscale: false),
  ];
}

/// Les adresses de cet appareil, triées par [sortInviteAddresses].
Future<List<({String address, bool tailscale})>> netplayInviteAddresses() async {
  try {
    final interfaces = await NetworkInterface.list(includeLinkLocal: false);
    return sortInviteAddresses([
      for (final i in interfaces)
        for (final a in i.addresses) a.address,
    ]);
  } catch (_) {
    return const [];
  }
}

enum NetplayPhase { waiting, connecting, playing, ended }

/// Pourquoi la partie à deux s'est arrêtée (lh_np_end).
enum NetplayEnd {
  none,
  peerLeft,
  unreachable,
  otherGame,
  version,
  stateFailed,
  protocol,
  listenFailed,
  full,
}

/// L'état de la partie à deux, lu sur l'hôte libretro.
@immutable
class NetplayStatus {
  const NetplayStatus({
    required this.active,
    required this.phase,
    required this.end,
    required this.isHost,
    required this.delay,
    required this.pingMs,
    required this.resyncs,
    required this.waitingMs,
    required this.frame,
    this.devices = 0,
    this.myPorts = 0,
    this.usedPorts = 0,
  });

  static NetplayStatus? fromMap(Map<dynamic, dynamic>? map) {
    if (map == null) return null;
    int i(String key) => (map[key] as num?)?.toInt() ?? 0;
    final phase = i('state');
    final end = i('endReason');
    return NetplayStatus(
      active: map['active'] == true,
      phase: NetplayPhase.values[phase.clamp(0, NetplayPhase.values.length - 1)],
      end: end >= 0 && end < NetplayEnd.values.length
          ? NetplayEnd.values[end]
          : NetplayEnd.protocol,
      isHost: map['isHost'] == true,
      delay: i('delay'),
      pingMs: (map['pingMs'] as num?)?.toInt() ?? -1,
      resyncs: i('resyncs'),
      waitingMs: i('waitingMs'),
      frame: i('frame'),
      devices: i('devices'),
      myPorts: i('myPorts'),
      usedPorts: i('usedPorts'),
    );
  }

  final bool active;
  final NetplayPhase phase;
  final NetplayEnd end;
  final bool isHost;
  final int delay;
  final int pingMs;
  final int resyncs;
  final int waitingMs;
  final int frame;

  /// Appareils dans la partie, celui-ci compris (0 si inconnu).
  final int devices;

  /// Places de cet appareil (bit 0 = joueur 1).
  final int myPorts;

  /// Places tenues par un vrai joueur, tous appareils.
  final int usedPorts;

  /// Joueurs dans la partie (2 au moins une fois qu'elle a démarré).
  int get players {
    var n = 0;
    for (var m = usedPorts; m != 0; m &= m - 1) {
      n++;
    }
    return n < 2 ? 2 : n;
  }

  /// Les numéros de joueur de cet appareil (1 à 4), dans l'ordre.
  List<int> get myPlayers => [
    for (var p = 0; p < netplayMaxPlayers; p++)
      if (myPorts & (1 << p) != 0) p + 1,
  ];

  /// L'autre tarde : son appareil rame ou il a mis en pause.
  bool get stalled => phase == NetplayPhase.playing && waitingMs >= 700;
}

/// Ce qu'il faut afficher pour [status] : null quand tout va bien et qu'il
/// n'y a rien à dire de plus que le petit badge « À deux ».
String netplayLabel(
  NetplayStatus status, {
  List<String> invite = const [],
  String? roomCode,
  bool viaMaTv = false,
  bool slowLink = false,
}) {
  switch (status.phase) {
    case NetplayPhase.waiting:
      if (roomCode != null) {
        return 'En attente de tes amis… Code de la partie : $roomCode '
            '(ils la trouvent aussi dans Jeux › Jouer en ligne).';
      }
      if (viaMaTv) {
        return 'Ta partie se rouvre sur Ma TV… Un nouveau code arrive.';
      }
      if (invite.isEmpty) {
        return 'En attente de ton ami… Installe Tailscale pour qu\'il te '
            'rejoigne de chez lui.';
      }
      return 'En attente de ton ami… Ton code : ${invite.first}';
    case NetplayPhase.connecting:
      return status.isHost ? 'Ton ami arrive…' : 'Connexion à la partie…';
    case NetplayPhase.playing:
      if (status.stalled) return 'En attente d\'un autre joueur…';
      final ping = status.pingMs >= 0 ? ' · ${status.pingMs} ms' : '';
      final players = status.players;
      final group = players <= 2 ? 'À deux' : 'À $players';
      final mine = status.myPlayers;
      final who = mine.isEmpty
          ? ''
          : mine.length == 1
          ? ' · joueur ${mine.first}'
          : ' · joueurs ${mine.join(' et ')}';
      // Une place encore libre : rappeler le code pour un ami de plus.
      final open = roomCode != null && status.isHost && players < 4
          ? ' · code $roomCode'
          : '';
      // Ma TV sans WebSocket : chaque manette fait un aller-retour web.
      final slow = slowLink ? ' · liaison lente (réglage du serveur web)' : '';
      return '$group$who$ping$open$slow';
    case NetplayPhase.ended:
      return netplayEndMessage(status.end, isHost: status.isHost);
  }
}

/// La fin de la partie à deux, en clair.
String netplayEndMessage(NetplayEnd end, {required bool isHost}) {
  switch (end) {
    case NetplayEnd.none:
      return 'Partie à deux terminée : tu continues seul.';
    case NetplayEnd.peerLeft:
      return isHost
          ? 'Tes amis sont partis : tu continues seul.'
          : 'La partie de ton ami s\'est arrêtée : tu peux la finir seul, mais '
                'elle ne sera pas gardée.';
    case NetplayEnd.unreachable:
      return 'Impossible de joindre ton ami. Vérifie le code de la partie.';
    case NetplayEnd.otherGame:
      return 'Vous n\'avez pas le même fichier de jeu : il faut exactement le '
          'même des deux côtés.';
    case NetplayEnd.version:
      return 'Vos deux VJOD ne sont pas à la même version : mettez-les à jour.';
    case NetplayEnd.stateFailed:
      return 'La partie de ton ami n\'a pas pu être chargée (réglages de '
          'l\'émulateur différents ?).';
    case NetplayEnd.protocol:
      return 'La liaison avec ton ami a été coupée.';
    case NetplayEnd.listenFailed:
      return 'Impossible d\'ouvrir la partie sur cet appareil.';
    case NetplayEnd.full:
      return 'La partie est complète (4 joueurs) : tu joues seul.';
  }
}

/// Le pont vers l'hôte libretro natif (même canal que la partie elle-même).
class GameNetplay {
  GameNetplay({MethodChannel? channel})
    : _control = channel ?? const MethodChannel('moonfin/native_game_control');

  final MethodChannel _control;

  /// Après le chargement du jeu. L'hôte attend son ami avant de faire
  /// tourner la partie ; l'invité reçoit l'état de l'hôte en arrivant.
  Future<bool> begin(NetplaySetup setup) async {
    try {
      final ok = setup.isHost
          ? await _control.invokeMethod<bool>('netplayHost', {
              'port': setup.port,
              'delay': setup.delay,
            })
          : await _control.invokeMethod<bool>('netplayJoin', {
              'address': setup.address,
              'port': setup.port,
            });
      return ok ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Les ports de cet appareil qui jouent (voir [netplayLocalPortsMask]).
  Future<void> setLocalPorts(int mask) async {
    try {
      await _control.invokeMethod<void>('netplaySetLocalPorts', {'mask': mask});
    } on PlatformException {
      // Pas de partie.
    } on MissingPluginException {
      // Plateforme sans jeu en réseau.
    }
  }

  Future<void> stop() async {
    try {
      await _control.invokeMethod<void>('netplayStop');
    } on PlatformException {
      // Rien à arrêter.
    } on MissingPluginException {
      // Plateforme sans jeu en réseau.
    }
  }

  Future<NetplayStatus?> status() async {
    try {
      return NetplayStatus.fromMap(
        await _control.invokeMethod<Map<dynamic, dynamic>>('netplayStatus'),
      );
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
