import 'dart:convert';

/// Les PC de jeu des amis, joués à distance : Sunshine tourne sur le PC,
/// Moonlight sur l'appareil. VJOD lit seulement l'état du PC dans Sunshine
/// (libre ou occupé, sans mot de passe), puis ouvre Moonlight sur le jeu
/// choisi.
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

/// Un jeu du PC. [index] est sa place dans la liste tapée par l'ami (ou par
/// celui qui règle le PC) : VJOD ne lit plus la liste dans Sunshine, qui
/// demande le mot de passe d'administration du PC.
class GamePcGame {
  final String name;
  final int index;

  const GamePcGame(this.name, this.index);

  @override
  bool operator ==(Object other) =>
      other is GamePcGame && other.name == name && other.index == index;

  @override
  int get hashCode => Object.hash(name, index);

  @override
  String toString() => 'GamePcGame($name, $index)';
}

/// Un profil Jellyfin réduit à sa forme de comparaison.
String normalizeGamePcProfile(String? name) => (name ?? '').trim().toLowerCase();

/// L'identifiant du PC réglé avant les PC multiples : les anciens réglages
/// et le détecteur déjà posé chez Juan y sont rattachés.
const gamePcLegacyId = 'pc-ami';

/// Les profils qui avaient droit à ce premier PC.
const gamePcLegacyProfiles = ['juan', 'ava88'];

/// Ce que VJOD garde d'un PC d'ami, et rien de plus : un nom à afficher, son
/// adresse Tailscale, le nom que Moonlight lui donne, ses jeux (tapés à la
/// main) et les profils qui peuvent y jouer. Jamais de mot de passe ni de
/// jeton : la sécurité tient au partage Tailscale limité aux ports de jeu et
/// à l'appairage Moonlight de chaque appareil.
class GamePcConfig {
  final String id;
  final String name;
  final String address;
  final String pcName;
  final List<GamePcGame> games;
  final List<String> profiles;

  /// Millisecondes depuis 1970 : le plus récent l'emporte.
  final int at;

  const GamePcConfig({
    this.id = '',
    this.name = '',
    this.address = '',
    this.pcName = '',
    this.games = const [],
    this.profiles = const [],
    this.at = 0,
  });

  bool get isSet => gamePcStatusUri(address) != null;

  /// Le nom affiché sur la carte : celui choisi, sinon « PC de ton pote ».
  String get label => name.trim().isEmpty ? 'PC de ton pote' : name.trim();

  bool visibleTo(String? profile) {
    final p = normalizeGamePcProfile(profile);
    return p.isNotEmpty && profiles.contains(p);
  }

  GamePcConfig copyWith({
    String? id,
    String? name,
    String? address,
    String? pcName,
    List<GamePcGame>? games,
    List<String>? profiles,
    int? at,
  }) =>
      GamePcConfig(
        id: id ?? this.id,
        name: name ?? this.name,
        address: address ?? this.address,
        pcName: pcName ?? this.pcName,
        games: games ?? this.games,
        profiles: profiles ?? this.profiles,
        at: at ?? this.at,
      );

  /// Les mêmes clés que Ma TV (3.131), qui ne garde que celles-là.
  Map<String, Object> toJson() => {
        'id': id,
        'nom': name,
        'adresse': address,
        'moonlight': pcName,
        'jeux': [for (final g in games) g.name],
        'profils': profiles,
        'at': at,
      };

  String encode() => jsonEncode(toJson());

  /// Lit un PC, au nouveau format ou à l'ancien (« address », « pcName »,
  /// « games »). Tout le reste (identifiant ou mot de passe Sunshine,
  /// Freebox…) est ignoré. Illisible : null.
  static GamePcConfig? fromJson(Object? json) {
    if (json is! Map) return null;
    String text(List<String> keys) {
      for (final k in keys) {
        final v = json[k];
        if (v is String) return v.trim();
      }
      return '';
    }

    final names = <String>[];
    final list = json['jeux'] ?? json['games'];
    if (list is List) {
      for (final g in list) {
        if (g is String) names.add(g);
        if (g is Map && g['name'] is String) names.add(g['name'] as String);
      }
    }
    final rawProfiles = json['profils'];
    return GamePcConfig(
      id: text(['id']),
      name: text(['nom']),
      address: text(['adresse', 'address']),
      pcName: text(['moonlight', 'pcName']),
      games: parseGamePcGames(names.join('\n')),
      profiles: rawProfiles is List
          ? parseGamePcProfiles(rawProfiles.map((e) => '$e').join(','))
          : const [],
      at: (json['at'] as num?)?.toInt() ?? 0,
    );
  }

  /// Un texte abîmé ou vide redonne une configuration vide, jamais d'erreur.
  static GamePcConfig decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const GamePcConfig();
    try {
      return fromJson(jsonDecode(raw)) ?? const GamePcConfig();
    } catch (_) {
      return const GamePcConfig();
    }
  }
}

/// Un identifiant neuf pour un PC ajouté.
String gamePcNewId(DateTime now) => 'pc-${now.millisecondsSinceEpoch.toRadixString(36)}';

/// La liste des PC, telle que rangée dans les préférences.
String encodeGamePcList(List<GamePcConfig> pcs) =>
    jsonEncode([for (final pc in pcs) pc.toJson()]);

/// Lit une liste de PC (préférences, ou champ « pcs » de Ma TV). Garde ceux
/// qui ont un identifiant et une adresse, sans doublon d'identifiant.
List<GamePcConfig> parseGamePcList(Object? json) {
  if (json is! List) return const [];
  final seen = <String>{};
  final out = <GamePcConfig>[];
  for (final item in json) {
    final pc = GamePcConfig.fromJson(item);
    if (pc == null || pc.id.isEmpty || !pc.isSet) continue;
    if (seen.add(pc.id)) out.add(pc);
  }
  return out;
}

List<GamePcConfig> decodeGamePcList(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const [];
  try {
    return parseGamePcList(jsonDecode(raw));
  } catch (_) {
    return const [];
  }
}

/// L'ancien réglage (un seul PC) devenu le PC « pc-ami » de juan et ava88.
/// Le mot de passe et la Freebox restent derrière : ils sont effacés.
GamePcConfig? migrateLegacyGamePc(String? raw) {
  final old = GamePcConfig.decode(raw);
  if (!old.isSet) return null;
  return old.copyWith(id: gamePcLegacyId, profiles: gamePcLegacyProfiles);
}

/// Les PC que ce profil peut voir.
List<GamePcConfig> visibleGamePcs(List<GamePcConfig> pcs, String? profile) => [
      for (final pc in pcs)
        if (pc.visibleTo(profile)) pc,
    ];

/// Ajoute ou remplace [pc] (même identifiant).
List<GamePcConfig> upsertGamePc(List<GamePcConfig> pcs, GamePcConfig pc) {
  final out = [...pcs];
  final i = out.indexWhere((p) => p.id == pc.id);
  if (i < 0) {
    out.add(pc);
  } else {
    out[i] = pc;
  }
  return out;
}

List<GamePcConfig> removeGamePc(List<GamePcConfig> pcs, String id) =>
    [for (final p in pcs) if (p.id != id) p];

/// Les entrées de Sunshine qui montrent l'ordinateur et non un jeu : VJOD
/// ne les propose jamais (« seul le jeu, jamais le PC »).
const _notGames = {'desktop', 'bureau', 'remote desktop'};

/// Les jeux tapés, un par ligne, avec le nom exact donné dans Sunshine
/// (« Playnite plein écran » pour toute la bibliothèque). Retire le bureau,
/// les lignes vides et les doublons ; 200 jeux au plus.
List<GamePcGame> parseGamePcGames(String text) {
  final seen = <String>{};
  final out = <GamePcGame>[];
  for (final line in text.split(RegExp(r'[\r\n]+'))) {
    final name = line.trim();
    final key = name.toLowerCase();
    if (name.isEmpty || name.length > 120 || _notGames.contains(key)) continue;
    if (seen.add(key)) out.add(GamePcGame(name, out.length));
    if (out.length >= 200) break;
  }
  return out;
}

/// Les profils tapés, séparés par des virgules ou des espaces. [owner] (celui
/// qui règle le PC) est toujours dedans, en tête.
List<String> parseGamePcProfiles(String text, {String? owner}) {
  final out = <String>[];
  final me = normalizeGamePcProfile(owner);
  if (me.isNotEmpty) out.add(me);
  for (final part in text.split(RegExp(r'[,;\s]+'))) {
    final p = normalizeGamePcProfile(part);
    if (p.isEmpty || p.length > 64 || out.contains(p)) continue;
    out.add(p);
    if (out.length >= 20) break;
  }
  return out;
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
