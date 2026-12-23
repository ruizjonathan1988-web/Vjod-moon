import 'dart:convert';
import 'dart:math';

/// « Tout le monde joue » : la partie logique, sans réseau, des manettes
/// téléphones. Le serveur (phone_pad_server.dart) s'en sert pour attribuer
/// une place de joueur à chaque téléphone et lire ce qu'il envoie.

/// Nombre de places du moteur (LH_MAX_PORTS dans libretro_host.h).
const int phonePadMaxPorts = 4;

/// Boutons RetroPad qu'un téléphone a le droit d'envoyer : B, Y, Select,
/// Start, croix, A, X, L, R, L2, R2 (bits 0 à 13).
const int phonePadAllowedMask = 0x3FFF;

/// Bits de la croix (haut, bas, gauche, droite).
const int phonePadDpadMask = (1 << 4) | (1 << 5) | (1 << 6) | (1 << 7);

/// Ce qu'un téléphone envoie.
sealed class PhonePadMessage {
  const PhonePadMessage();
}

/// État complet de la manette : boutons tenus et joystick (-32767..32767).
class PhonePadState extends PhonePadMessage {
  const PhonePadState(this.mask, {this.lx = 0, this.ly = 0});
  final int mask;
  final int lx;
  final int ly;

  @override
  bool operator ==(Object other) =>
      other is PhonePadState &&
      other.mask == mask &&
      other.lx == lx &&
      other.ly == ly;

  @override
  int get hashCode => Object.hash(mask, lx, ly);

  @override
  String toString() => 'PhonePadState($mask, $lx, $ly)';
}

/// Le bouton « pause » du téléphone : ouvre ou ferme le menu du jeu.
class PhonePadMenu extends PhonePadMessage {
  const PhonePadMenu();
}

/// Lit un message texte envoyé par la page manette. Renvoie null si le
/// message est illisible : on l'ignore sans couper le téléphone.
PhonePadMessage? decodePhonePadMessage(String raw) {
  if (raw.length > 200) return null;
  Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } catch (_) {
    return null;
  }
  if (decoded is! Map) return null;
  if (decoded['m'] == 1) return const PhonePadMenu();
  final b = decoded['b'];
  if (b is! int) return null;
  int axis(Object? v) => v is num ? v.round().clamp(-32767, 32767) : 0;
  return PhonePadState(
    b & phonePadAllowedMask,
    lx: axis(decoded['x']),
    ly: axis(decoded['y']),
  );
}

/// Ce que la box répond au téléphone qui arrive : sa place (joueur 1 à 4),
/// ou « complet ».
String encodePhonePadWelcome(int? port) =>
    jsonEncode(port == null ? {'full': 1} : {'p': port + 1});

/// Code secret glissé dans le QR code : sans lui, un appareil du Wi-Fi ne
/// peut pas prendre une manette. Lettres sans ambiguïté (pas de O/0, I/1).
String newPhonePadKey([Random? random]) {
  const alphabet = 'abcdefghjkmnpqrstuvwxyz23456789';
  final r = random ?? Random.secure();
  return String.fromCharCodes(
    List.generate(8, (_) => alphabet.codeUnitAt(r.nextInt(alphabet.length))),
  );
}

/// Choisit, pour un téléphone qui arrive, la première place libre.
///
/// [busyPorts] : places déjà tenues sur la box (vraie manette, manette
/// tactile de l'écran). Les téléphones déjà là gardent la leur.
class PhonePadSeats {
  final Map<int, int> _portByClient = {};

  /// La dernière place de ceux qui sont partis : ils la retrouvent en
  /// revenant, si personne ne l'a prise.
  final Map<int, int> _lastPort = {};

  /// Téléphones présents : identifiant → place (0 = joueur 1).
  Map<int, int> get seats => Map.unmodifiable(_portByClient);

  /// Places tenues par des téléphones, dans l'ordre.
  List<int> get ports => (_portByClient.values.toList()..sort());

  /// Donne une place au téléphone [client], ou null si tout est pris.
  int? join(int client, Set<int> busyPorts) {
    final existing = _portByClient[client];
    if (existing != null) return existing;
    final taken = {...busyPorts, ..._portByClient.values};
    final wanted = [
      ?_lastPort[client],
      for (var port = 0; port < phonePadMaxPorts; port++) port,
    ];
    for (final port in wanted) {
      if (!taken.contains(port)) {
        _portByClient[client] = port;
        return port;
      }
    }
    return null;
  }

  /// Le téléphone [client] part : renvoie la place libérée.
  int? leave(int client) {
    final port = _portByClient.remove(client);
    if (port != null) _lastPort[client] = port;
    return port;
  }

  int? portOf(int client) => _portByClient[client];

  void clear() {
    _portByClient.clear();
    _lastPort.clear();
  }
}

/// Les adresses de la box pour composer le lien du QR code.
typedef PhonePadInterface = ({String name, String address});

/// Choisit l'adresse de la box sur le réseau de la maison : une adresse
/// privée IPv4, de préférence sur le Wi-Fi ou le câble. Null si aucune.
String? pickPhonePadAddress(Iterable<PhonePadInterface> interfaces) {
  bool isPrivate(String a) {
    final parts = a.split('.').map(int.tryParse).toList();
    if (parts.length != 4 || parts.any((p) => p == null)) return false;
    final x = parts[0]!, y = parts[1]!;
    return x == 10 ||
        (x == 192 && y == 168) ||
        (x == 172 && y >= 16 && y <= 31);
  }

  int rank(PhonePadInterface i) {
    final n = i.name.toLowerCase();
    if (n.startsWith('wlan') || n.startsWith('wl')) return 0;
    if (n.startsWith('eth') || n.startsWith('en')) return 1;
    // Tunnels (Tailscale, VPN) et partage de connexion : en dernier.
    if (n.startsWith('tun') || n.contains('tailscale') || n.startsWith('rmnet')) {
      return 3;
    }
    return 2;
  }

  final candidates = interfaces.where((i) => isPrivate(i.address)).toList()
    ..sort((a, b) => rank(a).compareTo(rank(b)));
  return candidates.isEmpty ? null : candidates.first.address;
}

/// Ce que la manette d'un téléphone donne au moteur.
///
/// Le joystick du téléphone appuie toujours sur la croix (seuil à
/// mi-course), pour les jeux et les menus qui ne lisent qu'elle. Sur une
/// place où le jeu lit un joystick ([analog] vrai), il part aussi en
/// analogique.
({int mask, int lx, int ly}) phonePadEngineInput(
  PhonePadState state, {
  required bool analog,
}) {
  var mask = state.mask;
  const threshold = 16384;
  if (state.ly <= -threshold) mask |= 1 << 4;
  if (state.ly >= threshold) mask |= 1 << 5;
  if (state.lx <= -threshold) mask |= 1 << 6;
  if (state.lx >= threshold) mask |= 1 << 7;
  return analog
      ? (mask: mask, lx: state.lx, ly: state.ly)
      : (mask: mask, lx: 0, ly: 0);
}

/// Boutons qui viennent d'être enfoncés, pour piloter le menu du jeu depuis
/// le téléphone : renvoie les actions de navigation dans l'ordre.
List<String> phonePadMenuActions(int previous, int current) {
  final rising = current & ~previous;
  const actions = {
    4: 'up',
    5: 'down',
    6: 'left',
    7: 'right',
    0: 'confirm', // bouton du bas
    8: 'cancel', // bouton de droite
  };
  return [
    for (final e in actions.entries)
      if (rising & (1 << e.key) != 0) e.value,
  ];
}
