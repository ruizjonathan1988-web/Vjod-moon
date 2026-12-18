import 'dart:convert';

/// Le PC de jeu d'un ami, joué à distance : Sunshine tourne sur le PC,
/// Moonlight sur l'appareil. VJOD lit la liste des jeux et l'état du PC dans
/// Sunshine, puis ouvre Moonlight sur le jeu choisi.
///
/// Ce fichier ne contient que de la logique pure, testée dans
/// `test/util/games/game_pc_test.dart`.

/// Le port HTTP par défaut de Sunshine (celui de /serverinfo). La page
/// d'administration, en HTTPS, est sur le port suivant.
const gamePcDefaultPort = 47989;

/// Les paquets Moonlight connus sur Android, l'officiel d'abord.
const moonlightPackages = ['com.limelight', 'com.limelight.root'];

/// L'activité de Moonlight qui démarre un jeu précis sur un PC appairé.
const moonlightTrampoline = 'com.limelight.ShortcutTrampoline';

/// Un jeu proposé par Sunshine. [index] est sa place dans la liste de
/// Sunshine, qui sert à demander sa jaquette.
class GamePcGame {
  final String name;
  final int index;

  const GamePcGame(this.name, this.index);

  Map<String, Object> toJson() => {'name': name, 'index': index};

  @override
  bool operator ==(Object other) =>
      other is GamePcGame && other.name == name && other.index == index;

  @override
  int get hashCode => Object.hash(name, index);

  @override
  String toString() => 'GamePcGame($name, $index)';
}

/// Ce que VJOD garde du PC : son adresse, le nom que Moonlight lui donne,
/// l'identifiant Sunshine, et la dernière liste de jeux lue (pour l'afficher
/// même quand le PC est éteint). Le mot de passe est rangé à part, dans le
/// coffre de l'appareil.
class GamePcConfig {
  final String address;
  final String pcName;
  final String sunshineUser;
  final List<GamePcGame> games;

  const GamePcConfig({
    this.address = '',
    this.pcName = '',
    this.sunshineUser = '',
    this.games = const [],
  });

  bool get isSet => gamePcStatusUri(address) != null;

  GamePcConfig copyWith({
    String? address,
    String? pcName,
    String? sunshineUser,
    List<GamePcGame>? games,
  }) =>
      GamePcConfig(
        address: address ?? this.address,
        pcName: pcName ?? this.pcName,
        sunshineUser: sunshineUser ?? this.sunshineUser,
        games: games ?? this.games,
      );

  String encode() => jsonEncode({
        'address': address,
        'pcName': pcName,
        'sunshineUser': sunshineUser,
        'games': [for (final g in games) g.toJson()],
      });

  /// Un texte abîmé ou vide redonne une configuration vide, jamais d'erreur.
  static GamePcConfig decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const GamePcConfig();
    try {
      final map = jsonDecode(raw);
      if (map is! Map) return const GamePcConfig();
      String text(String key) => map[key] is String ? map[key] as String : '';
      final games = <GamePcGame>[];
      final list = map['games'];
      if (list is List) {
        for (final g in list) {
          if (g is Map && g['name'] is String && g['index'] is int) {
            games.add(GamePcGame(g['name'] as String, g['index'] as int));
          }
        }
      }
      return GamePcConfig(
        address: text('address'),
        pcName: text('pcName'),
        sunshineUser: text('sunshineUser'),
        games: games,
      );
    } catch (_) {
      return const GamePcConfig();
    }
  }
}

/// L'hôte et le port de base tirés de ce que Jon a tapé :
/// « 100.64.1.2 », « pc-de-max », « http://pc:47989 », « pc:48989 »…
/// Null si rien d'exploitable.
({String host, int port})? _hostPort(String typed) {
  var text = typed.trim();
  if (text.isEmpty) return null;
  if (!text.contains('://')) text = 'http://$text';
  final parsed = Uri.tryParse(text);
  if (parsed == null || parsed.host.isEmpty) return null;
  return (host: parsed.host, port: parsed.hasPort ? parsed.port : gamePcDefaultPort);
}

/// L'adresse de /serverinfo de Sunshine (HTTP, sans mot de passe).
Uri? gamePcStatusUri(String typed) {
  final hp = _hostPort(typed);
  if (hp == null) return null;
  return Uri(scheme: 'http', host: hp.host, port: hp.port, path: '/serverinfo');
}

/// L'adresse de la liste des jeux (page d'administration, HTTPS, port + 1).
Uri? gamePcAppsUri(String typed) {
  final hp = _hostPort(typed);
  if (hp == null) return null;
  return Uri(scheme: 'https', host: hp.host, port: hp.port + 1, path: '/api/apps');
}

/// L'adresse de la jaquette d'un jeu.
Uri? gamePcCoverUri(String typed, int index) {
  final hp = _hostPort(typed);
  if (hp == null || index < 0) return null;
  return Uri(
    scheme: 'https',
    host: hp.host,
    port: hp.port + 1,
    path: '/api/covers/$index',
  );
}

/// L'en-tête d'identification de la page d'administration de Sunshine.
String sunshineAuthHeader(String user, String password) =>
    'Basic ${base64Encode(utf8.encode('$user:$password'))}';

/// Les entrées de Sunshine qui montrent l'ordinateur et non un jeu : VJOD
/// ne les propose jamais (« seul le jeu, jamais le PC »).
const _notGames = {'desktop', 'bureau', 'remote desktop'};

/// Lit la réponse de /api/apps : `{"apps": [{"name": …}, …]}`. Garde la place
/// de chaque jeu dans la liste de Sunshine, retire le bureau, les noms vides
/// et les doublons. Une réponse illisible donne null.
List<GamePcGame>? parseSunshineApps(String body) {
  try {
    final map = jsonDecode(body);
    if (map is! Map || map['apps'] is! List) return null;
    final apps = map['apps'] as List;
    final seen = <String>{};
    final out = <GamePcGame>[];
    for (var i = 0; i < apps.length; i++) {
      final app = apps[i];
      if (app is! Map || app['name'] is! String) continue;
      final name = (app['name'] as String).trim();
      final key = name.toLowerCase();
      if (name.isEmpty || _notGames.contains(key)) continue;
      if (seen.add(key)) out.add(GamePcGame(name, i));
    }
    return out;
  } catch (_) {
    return null;
  }
}

enum GamePcState {
  /// Pas de réponse : PC éteint, Sunshine fermé ou réseau coupé.
  offline,

  /// Allumé, personne ne joue.
  free,

  /// Allumé, une partie est en cours.
  busy,
}

class GamePcStatus {
  final GamePcState state;

  /// Le nom du PC selon Sunshine, celui que Moonlight affiche par défaut.
  final String hostname;

  /// Le numéro Sunshine du jeu en cours, 0 s'il n'y en a pas.
  final int currentGame;

  const GamePcStatus(this.state, {this.hostname = '', this.currentGame = 0});

  static const offline = GamePcStatus(GamePcState.offline);
}

String? _tag(String xml, String name) {
  final match = RegExp('<$name>([^<]*)</$name>').firstMatch(xml);
  return match?.group(1)?.trim();
}

/// Lit la réponse XML de /serverinfo. Sunshine répond `SUNSHINE_SERVER_FREE`
/// ou `SUNSHINE_SERVER_BUSY`, sans appairage. Une réponse qu'on ne comprend
/// pas compte comme « hors ligne ».
GamePcStatus parseServerInfo(String xml) {
  final state = _tag(xml, 'state');
  if (state == null) return GamePcStatus.offline;
  final hostname = _tag(xml, 'hostname') ?? '';
  final current = int.tryParse(_tag(xml, 'currentgame') ?? '') ?? 0;
  final busy = state.toUpperCase().endsWith('_BUSY') || current > 0;
  return GamePcStatus(
    busy ? GamePcState.busy : GamePcState.free,
    hostname: hostname,
    currentGame: current,
  );
}

/// Le nom du PC à donner à Moonlight : celui que Jon a tapé, sinon celui que
/// Sunshine annonce.
String moonlightPcName(GamePcConfig config, GamePcStatus status) {
  final typed = config.pcName.trim();
  if (typed.isNotEmpty) return typed;
  return status.hostname.trim();
}

/// Les extras de l'intention Moonlight (noms tirés du code de Moonlight :
/// `AppView.NAME_EXTRA` = "Name", `Game.EXTRA_APP_NAME` = "AppName").
/// Sans jeu, Moonlight ouvre la liste des jeux du PC.
Map<String, String> moonlightExtras(String pcName, [String? game]) => {
      'Name': pcName.trim(),
      if (game != null && game.trim().isNotEmpty) 'AppName': game.trim(),
    };

/// Le texte du voyant.
String gamePcStateLabel(GamePcState state) => switch (state) {
      GamePcState.offline => 'Éteint ou injoignable',
      GamePcState.free => 'Libre',
      GamePcState.busy => 'Occupé',
    };

/// La ligne sous « PC de jeu » dans la bibliothèque : le voyant (ou
/// « Vérification… » tant qu'il n'est pas connu) et le nombre de jeux.
String gamePcCardSubtitle(GamePcState? state, int games) {
  final head = state == null ? 'Vérification…' : gamePcStateLabel(state);
  if (games <= 0) return head;
  return '$head · $games jeu${games > 1 ? 'x' : ''}';
}

/// Petites box : un titre réduit à ses lettres et chiffres, sans accents ni
/// mentions entre parenthèses ou crochets (« (USA) », « [!] »).
String gamePcTitleKey(String title) {
  var text = title.toLowerCase().replaceAll(RegExp(r'[\(\[][^\)\]]*[\)\]]'), ' ');
  const accents = {
    'à': 'a', 'â': 'a', 'ä': 'a', 'á': 'a', 'ç': 'c', 'é': 'e', 'è': 'e',
    'ê': 'e', 'ë': 'e', 'î': 'i', 'ï': 'i', 'í': 'i', 'ô': 'o', 'ö': 'o',
    'ó': 'o', 'ù': 'u', 'û': 'u', 'ü': 'u', 'ú': 'u', 'ñ': 'n',
  };
  text = text.split('').map((c) => accents[c] ?? c).join();
  return text.replaceAll(RegExp(r'[^a-z0-9]+'), '');
}

/// Petites box : le jeu du PC qui correspond à [title] (un jeu de la
/// bibliothèque trop lourd pour l'appareil), ou null. Même titre d'abord,
/// sinon un titre qui contient l'autre (au moins 4 lettres), le plus proche
/// en longueur. Pur, testé.
GamePcGame? matchGamePcGame(String title, List<GamePcGame> games) {
  final key = gamePcTitleKey(title);
  if (key.length < 2) return null;
  GamePcGame? best;
  var bestGap = 1 << 30;
  for (final g in games) {
    final other = gamePcTitleKey(g.name);
    if (other.isEmpty) continue;
    if (other == key) return g;
    final shorter = other.length < key.length ? other : key;
    if (shorter.length < 4) continue;
    if (other.contains(key) || key.contains(other)) {
      final gap = (other.length - key.length).abs();
      if (gap < bestGap) {
        best = g;
        bestGap = gap;
      }
    }
  }
  return best;
}

/// Petites box : faut-il proposer « Jouer depuis le PC » sur la fiche d'un
/// jeu ? Seulement si la console est trop lourde (ou limite) ici, que le PC
/// est réglé et que ce profil y a droit. Pur, testé.
bool offerPlayFromPc({
  required bool tooHeavyHere,
  required bool pcConfigured,
  required bool pcAllowed,
  required bool android,
}) =>
    tooHeavyHere && pcConfigured && pcAllowed && android;
