import 'dart:convert';
import 'dart:typed_data';

import 'package:server_core/server_core.dart';

import '../../data/services/games/local_games.dart';

/// RomM, le gestionnaire de bibliothèque de jeux que Jon installe sur sa
/// seedbox : VJOD le lit comme une source de jeux de plus, à côté du serveur
/// Jellyfin (Moonbase), de l'appareil et du PC de jeu.
///
/// VJOD ne fait que lire la bibliothèque : il liste les consoles et les jeux,
/// met un jeu en cache pour y jouer, et range la partie (état) dans RomM.
///
/// Ce fichier ne contient que de la logique pure, testée dans
/// `test/util/games/romm_test.dart`. Vérifié sur le code de RomM 5.4.1.

/// L'identifiant de la bibliothèque RomM dans les adresses de VJOD
/// (`/games/romm`, `/game/romm/<id>`…).
const String rommLibraryId = 'romm';

/// Si [libraryId] est la bibliothèque RomM.
bool isRommLibrary(String libraryId) => libraryId == rommLibraryId;

/// La console telle qu'on peut la montrer, vide pour un simple numéro : les
/// jeux RomM étaient notés ainsi avant qu'on garde le nom de leur console.
String shownGameSystem(String system) =>
    int.tryParse(system) == null ? system : '';

/// Le nom donné au jeton que VJOD crée dans RomM (visible dans le profil
/// RomM, où on peut le révoquer).
const String rommTokenName = 'VJOD';

/// Ce que le jeton de VJOD a le droit de faire : lire les consoles et les
/// jeux, lire et écrire les parties. Rien d'autre (pas d'envoi de jeu, pas
/// d'administration).
const List<String> rommTokenScopes = [
  'me.read',
  'platforms.read',
  'roms.read',
  'assets.read',
  'assets.write',
];

/// Le dossier « émulateur » sous lequel RomM range les parties de VJOD.
const String rommEmulatorFolder = 'vjod';

/// L'adresse de RomM donnée à la compilation des APK (secret GitHub
/// facultatif VJOD_ROMM, comme VJOD_SERVEUR), pour la proposer d'office.
/// Vide quand le secret manque. Aucune clé RomM n'est jamais intégrée : les
/// APK sont publiques.
const String rommBuiltInAddressDefine = String.fromEnvironment('VJOD_ROMM');

/// L'adresse de RomM intégrée : [romm] s'il est donné, sinon celle du
/// serveur Jellyfin [jellyfin] avec `/romm` à la place de `/jellyfin` (RomM
/// est installé à côté, sur la même seedbox). '' si rien n'est utilisable.
String rommBuiltInAddress({required String romm, required String jellyfin}) {
  if (rommBaseUri(romm) != null) return romm.trim();
  final base = rommBaseUri(jellyfin);
  if (base == null) return '';
  var path = base.path;
  if (path.toLowerCase().endsWith('/jellyfin')) {
    path = path.substring(0, path.length - '/jellyfin'.length);
  }
  return base.replace(path: '$path/romm').toString();
}

/// Le propriétaire d'une partie sur le compte RomM partagé : l'utilisateur
/// Jellyfin, réduit à des caractères sûrs pour un nom de fichier.
String rommOwnerTag(String jellyfinUserId) =>
    jellyfinUserId.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toLowerCase();

/// Ce que VJOD garde de RomM : son adresse et le compte utilisé. Le jeton est
/// rangé à part, dans le coffre de l'appareil ; le mot de passe n'est jamais
/// gardé.
class RommConfig {
  final String address;
  final String userName;

  const RommConfig({this.address = '', this.userName = ''});

  /// L'adresse est valable.
  bool get isSet => rommBaseUri(address) != null;

  String encode() => jsonEncode({'address': address, 'userName': userName});

  /// Un texte abîmé ou vide redonne une configuration vide, jamais d'erreur.
  static RommConfig decode(String? raw) {
    if (raw == null || raw.isEmpty) return const RommConfig();
    try {
      final json = jsonDecode(raw);
      if (json is! Map) return const RommConfig();
      return RommConfig(
        address: json['address'] is String ? json['address'] as String : '',
        userName: json['userName'] is String ? json['userName'] as String : '',
      );
    } catch (_) {
      return const RommConfig();
    }
  }
}

/// L'adresse de base de RomM, sans « / » final, ou null si elle n'est pas
/// valable. Sans schéma, HTTPS est pris. Un chemin est gardé : RomM installé
/// sous `/romm/` sur la seedbox donne `https://hote/romm`.
Uri? rommBaseUri(String address) {
  var text = address.trim();
  if (text.isEmpty || text.contains(' ')) return null;
  if (!text.contains('://')) text = 'https://$text';
  final uri = Uri.tryParse(text);
  if (uri == null || uri.host.isEmpty) return null;
  if (uri.scheme != 'https' && uri.scheme != 'http') return null;
  var path = uri.path;
  while (path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }
  // Une adresse collée depuis l'API (…/api) revient à la racine.
  if (path.endsWith('/api')) path = path.substring(0, path.length - 4);
  return Uri(
    scheme: uri.scheme,
    host: uri.host,
    port: uri.hasPort ? uri.port : null,
    path: path,
  );
}

/// L'adresse d'une route de l'API : [route] commence par « / » (`/platforms`).
Uri? rommApiUri(
  String address,
  String route, [
  Map<String, String>? query,
]) {
  final base = rommBaseUri(address);
  if (base == null) return null;
  return base.replace(
    path: '${base.path}/api$route',
    queryParameters: query == null || query.isEmpty ? null : query,
  );
}

/// L'en-tête d'un appel avec le jeton.
String rommBearer(String token) => 'Bearer $token';

/// L'en-tête d'un appel avec l'identifiant et le mot de passe (utilisé une
/// seule fois, pour créer le jeton).
String rommBasicAuth(String user, String password) =>
    'Basic ${base64Encode(utf8.encode('$user:$password'))}';

/// Par Ma TV (VJOD 5.57), la vraie clé RomM reste sur la seedbox : VJOD
/// envoie ce jeton de remplacement, que Ma TV ignore.
const String rommMaTvToken = 'rmm_par-ma-tv';

/// VJOD 5.62 : RomM passe par Ma TV quand son adresse est celle du relais
/// (`…/tv/api/svc/<clé Ma TV>/romm`). La clé est alors dans l'adresse : un
/// lien simple suffit, sans en-tête, ce que demande le lecteur du navigateur.
bool rommViaMaTvAddress(String address) =>
    (rommBaseUri(address)?.path ?? '').contains('/tv/api/svc/');

/// L'adresse du fichier d'un jeu RomM ([romId], [contentName]) pour le
/// lecteur du navigateur, ou null si RomM ne passe pas par Ma TV (il
/// faudrait alors un en-tête que le lecteur ne sait pas envoyer).
String? rommWebRomUrl(String address, int romId, String contentName) {
  if (!rommViaMaTvAddress(address)) return null;
  return rommApiUri(
    address,
    '/roms/$romId/content/${Uri.encodeComponent(contentName)}',
  )?.toString();
}

/// Le lecteur du navigateur (celui de Moonbase, [moonbasePlayerUrl]) chargé
/// avec le jeu RomM [romUrl] à la place du jeu du serveur. La partie et le
/// BIOS du serveur sont retirés : la partie RomM est chargée à part.
String rommWebPlayerUrl(String moonbasePlayerUrl, String romUrl) {
  final uri = Uri.parse(moonbasePlayerUrl);
  final params = Map<String, String>.of(uri.queryParameters)
    ..remove('save')
    ..remove('bios')
    ..['rom'] = romUrl;
  final query = params.entries
      .map((e) => '${e.key}=${Uri.encodeQueryComponent(e.value)}')
      .join('&');
  return uri.replace(query: query).toString();
}

/// Un essai de RomM par Ma TV fait à [at] vaut encore à [now] : une réussite
/// pour toute la session, un échec une minute seulement.
bool rommProbeStillValid(bool ok, DateTime at, DateTime now) =>
    ok || now.difference(at) < const Duration(minutes: 1);

/// Un jeton de client RomM commence par « rmm_ ».
bool isRommToken(String token) =>
    token.startsWith('rmm_') && token.length > 8 && !token.contains(' ');

/// Le jeton dans la réponse de `POST /api/client-tokens`, ou null.
String? parseRommCreatedToken(String body) {
  try {
    final json = jsonDecode(body);
    if (json is! Map) return null;
    final token = json['raw_token'] ?? json['token'];
    return token is String && isRommToken(token) ? token : null;
  } catch (_) {
    return null;
  }
}

/// Les noms de dossier RomM que [localGameSystemForFolder] ne connaît pas.
const Map<String, String> _extraSystems = {
  'genesisslashmegadrive': 'segaMD',
  'segacd': '',
  'sfam': 'snes',
  'ps': 'psx',
  'turbografx16slashpcengine': 'pce',
  'turbografx16': 'pce',
  'neogeopocketcolor': 'ngp',
  'wonderswancolor': 'ws',
};

String _letters(String value) =>
    value.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');

/// La console VJOD (la clé des émulateurs : `snes`, `psx`, `segaMD`…) d'une
/// plateforme RomM, d'après son dossier puis son nom IGDB. Null quand VJOD ne
/// sait pas l'émuler.
String? rommSystemFor({required String fsSlug, String slug = ''}) {
  for (final candidate in [fsSlug, slug]) {
    if (candidate.trim().isEmpty) continue;
    final extra = _extraSystems[_letters(candidate)];
    if (extra != null) return extra.isEmpty ? null : extra;
    final system = localGameSystemForFolder(candidate);
    if (system != null) return system;
  }
  return null;
}

int _int(Object? value) => value is num ? value.toInt() : 0;
String _str(Object? value) => value is String ? value : '';

/// Une plateforme de RomM.
class RommPlatform {
  final int id;
  final String name;
  final String fsSlug;
  final String slug;
  final int romCount;

  const RommPlatform({
    required this.id,
    required this.name,
    required this.fsSlug,
    this.slug = '',
    this.romCount = 0,
  });

  /// La console VJOD, ou null si VJOD ne sait pas l'émuler.
  String? get system => rommSystemFor(fsSlug: fsSlug, slug: slug);

  factory RommPlatform.fromJson(Map<String, dynamic> json) {
    final custom = _str(json['custom_name']);
    final display = _str(json['display_name']);
    return RommPlatform(
      id: _int(json['id']),
      name: custom.isNotEmpty
          ? custom
          : (display.isNotEmpty ? display : _str(json['name'])),
      fsSlug: _str(json['fs_slug']),
      slug: _str(json['slug']),
      romCount: _int(json['rom_count']),
    );
  }
}

/// Les plateformes de `GET /api/platforms`.
List<RommPlatform> parseRommPlatforms(String body) {
  try {
    final json = jsonDecode(body);
    if (json is! List) return const [];
    return [
      for (final item in json)
        if (item is Map) RommPlatform.fromJson(item.cast<String, dynamic>()),
    ];
  } catch (_) {
    return const [];
  }
}

/// Les consoles à montrer : celles que VJOD sait émuler et qui ont des jeux,
/// triées par nom. L'identifiant d'une console est celui de la plateforme
/// RomM ; son cœur est la console VJOD.
List<GameSystem> rommGameSystems(List<RommPlatform> platforms) {
  final systems = <GameSystem>[
    for (final platform in platforms)
      if (platform.romCount > 0 && platform.system != null)
        GameSystem(
          id: '${platform.id}',
          name: platform.name.isNotEmpty ? platform.name : platform.fsSlug,
          core: platform.system!,
          gameCount: platform.romCount,
        ),
  ];
  systems.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return systems;
}

/// Un jeu de RomM.
class RommRom {
  final int id;
  final int platformId;
  final String platformFsSlug;
  final String platformSlug;

  /// Le nom de la console, comme dans RomM (« Game Boy Advance »).
  final String platformName;
  final String name;
  final String fsName;
  final String fsNameNoExt;
  final int sizeBytes;
  final bool multipleFiles;

  /// Seul fichier de son propre dossier : [fsName] est alors le nom du
  /// dossier, et le vrai nom n'est que dans [files].
  final bool inFolder;

  /// Les fichiers du jeu. Vide tant qu'il n'a été lu que dans une liste.
  final List<String> files;
  final String coverPath;
  final String summary;
  final List<String> genres;
  final List<String> developers;
  final List<String> publishers;
  final List<String> regions;

  /// Date de première sortie, en millisecondes (IGDB), si connue.
  final int? firstReleaseMs;

  /// VJOD 5.58 : les modes de jeu (IGDB : « Single player »,
  /// « Multiplayer », « Co-operative », « Split screen »…) et le nombre de
  /// joueurs (« 1-2 »), pour ne proposer le jeu à deux qu'à bon escient.
  final List<String> gameModes;
  final String playerCount;

  const RommRom({
    required this.id,
    required this.platformId,
    required this.fsName,
    this.platformFsSlug = '',
    this.platformSlug = '',
    this.platformName = '',
    this.name = '',
    this.fsNameNoExt = '',
    this.sizeBytes = 0,
    this.multipleFiles = false,
    this.inFolder = false,
    this.files = const [],
    this.coverPath = '',
    this.summary = '',
    this.genres = const [],
    this.developers = const [],
    this.publishers = const [],
    this.regions = const [],
    this.firstReleaseMs,
    this.gameModes = const [],
    this.playerCount = '',
  });

  /// La console VJOD.
  String? get system =>
      rommSystemFor(fsSlug: platformFsSlug, slug: platformSlug);

  /// Le titre affiché : celui trouvé par RomM, sinon le nom du fichier.
  String get title => name.trim().isNotEmpty
      ? name.trim()
      : (fsNameNoExt.isNotEmpty ? fsNameNoExt : fsName);

  /// Le fichier que VJOD met en cache. Un jeu en plusieurs fichiers (CD en
  /// .cue + .bin, dossier) arrive de RomM en une archive .zip, que le lecteur
  /// ouvre déjà. Seul dans son dossier, il arrive tel quel : sans son vrai
  /// nom, il perdait son extension et ne démarrait pas.
  String get fileName {
    final zipped = files.isEmpty ? multipleFiles : files.length > 1;
    if (zipped) return '$fsName.zip';
    return files.isEmpty ? fsName : files.single;
  }

  /// Le nom à mettre dans l'adresse de téléchargement.
  String get contentName => fileName;

  factory RommRom.fromJson(Map<String, dynamic> json) {
    final metadata = json['metadatum'] is Map
        ? (json['metadatum'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    List<String> list(Object? value) => value is List
        ? value.whereType<String>().toList(growable: false)
        : const [];
    final date = metadata['first_release_date'];
    return RommRom(
      id: _int(json['id']),
      platformId: _int(json['platform_id']),
      platformFsSlug: _str(json['platform_fs_slug']),
      platformSlug: _str(json['platform_slug']),
      platformName: [
        for (final key in [
          'platform_custom_name',
          'platform_display_name',
          'platform_name',
        ])
          if (_str(json[key]).isNotEmpty) _str(json[key]),
      ].firstOrNull ?? '',
      name: _str(json['name']),
      fsName: _str(json['fs_name']),
      fsNameNoExt: _str(json['fs_name_no_ext']),
      sizeBytes: _int(json['fs_size_bytes']),
      multipleFiles: json['has_multiple_files'] == true,
      inFolder: json['has_nested_single_file'] == true,
      files: [
        if (json['files'] case final List<dynamic> all)
          for (final file in all)
            if (file is Map && _str(file['file_name']).isNotEmpty)
              _str(file['file_name']),
      ],
      coverPath: _str(json['path_cover_small']).isNotEmpty
          ? _str(json['path_cover_small'])
          : _str(json['path_cover_large']),
      summary: _str(json['summary']),
      genres: list(metadata['genres']),
      developers: list(metadata['developers']),
      publishers: list(metadata['publishers']),
      regions: list(json['regions']),
      firstReleaseMs: date is num ? date.toInt() : null,
      gameModes: list(metadata['game_modes']),
      playerCount: _str(metadata['player_count']),
    );
  }

  GameSummary toSummary() => GameSummary(
    id: '$id',
    title: title,
    system: '$platformId',
    systemName: platformName,
    core: system ?? '',
    fileName: fileName,
  );

  GameDetail toDetail() {
    final year = firstReleaseMs == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(firstReleaseMs!, isUtc: true).year;
    return GameDetail(
      id: '$id',
      title: title,
      system: '$platformId',
      systemName: platformName,
      fromRomm: true,
      core: system ?? '',
      fileName: fileName,
      sizeBytes: sizeBytes,
      // Les BIOS restent ceux déjà présents sur l'appareil.
      bios: const [],
      genre: genres.isEmpty ? null : genres.join(', '),
      developer: developers.isEmpty ? null : developers.first,
      publisher: publishers.isEmpty ? null : publishers.first,
      region: regions.isEmpty ? null : regions.join(', '),
      year: year,
      players: rommPlayers(gameModes, playerCount),
      overview: summary.isEmpty ? null : summary,
      // La note de RomM n'est pas sur la même échelle que celle de la
      // fiche (sur 5) : elle n'est pas montrée.
    );
  }
}

/// VJOD 5.58 : le nombre de joueurs d'un jeu RomM, ou null si on ne sait
/// pas. RomM met « 1 » par défaut dans player_count : un « 1 » seul ne prouve
/// donc rien ; seuls les modes de jeu d'IGDB disent qu'un jeu est solo.
int? rommPlayers(List<String> gameModes, String playerCount) {
  final counts = RegExp(r'\d+')
      .allMatches(playerCount)
      .map((m) => int.parse(m.group(0)!))
      .toList();
  final most = counts.isEmpty ? 0 : counts.reduce((a, b) => a > b ? a : b);
  if (most >= 2) return most;
  final modes = gameModes.map((m) => m.toLowerCase()).toList();
  const together = ['multi', 'co-op', 'coop', 'split', 'massively', 'battle'];
  if (modes.any((m) => together.any(m.contains))) return 2;
  if (modes.isNotEmpty && modes.every((m) => m.contains('single'))) return 1;
  return null;
}

/// Une page de `GET /api/roms` : les jeux et le total.
class RommRomPage {
  final List<RommRom> items;
  final int total;

  const RommRomPage(this.items, this.total);
}

/// Lit une page de `GET /api/roms` (objet `items`/`total`), ou une simple
/// liste pour les anciennes versions de RomM.
RommRomPage parseRommRomPage(String body) {
  try {
    return _romPage(jsonDecode(body)) ?? const RommRomPage([], 0);
  } catch (_) {
    return const RommRomPage([], 0);
  }
}

/// La même page, depuis les octets reçus, ou null si ce n'est pas une liste
/// de jeux (page d'erreur). À lire à part (`compute`) : RomM rend la fiche
/// complète de chaque jeu, plusieurs Mo par page.
RommRomPage? readRommRomPage(Uint8List body) {
  try {
    return _romPage(
      const Utf8Decoder(
        allowMalformed: true,
      ).fuse(const JsonDecoder()).convert(body),
    );
  } catch (_) {
    return null;
  }
}

RommRomPage? _romPage(Object? json) {
  final List raw;
  int total;
  if (json is Map && json['items'] is List) {
    raw = json['items'] as List;
    total = _int(json['total']);
  } else if (json is List) {
    raw = json;
    total = json.length;
  } else {
    return null;
  }
  final items = [
    for (final item in raw)
      if (item is Map) RommRom.fromJson(item.cast<String, dynamic>()),
  ];
  if (total < items.length) total = items.length;
  return RommRomPage(items, total);
}

/// Ces titres en une seule recherche RomM (« a|b », compris depuis RomM 4.7).
/// Le plus long morceau sans ponctuation suffit : « Zelda: Ocarina » et
/// « Zelda - Ocarina » se trouvent pareil. Pur, testé.
String rommSearchOf(Iterable<String> titles) {
  final sign = RegExp(r'[^\p{L}\p{N}\s]+', unicode: true);
  return {
    for (final title in titles)
      title
          .split(sign)
          .map((part) => part.trim())
          .fold('', (longest, part) => part.length > longest.length ? part : longest),
  }.where((part) => part.length > 1).join('|');
}

/// Un jeu seul, de `GET /api/roms/{id}`, ou null.
RommRom? parseRommRom(String body) {
  try {
    final json = jsonDecode(body);
    if (json is! Map) return null;
    final rom = RommRom.fromJson(json.cast<String, dynamic>());
    return rom.id > 0 ? rom : null;
  } catch (_) {
    return null;
  }
}

/// L'adresse de la jaquette d'un jeu, servie par RomM sans connexion, ou ''.
String rommCoverUrl(String address, String coverPath) {
  if (coverPath.isEmpty) return '';
  final base = rommBaseUri(address);
  if (base == null) return '';
  if (coverPath.startsWith('http://') || coverPath.startsWith('https://')) {
    return coverPath;
  }
  final path = coverPath.startsWith('/') ? coverPath : '/$coverPath';
  return '${base.toString()}$path';
}

/// L'identifiant RomM d'un jeu à partir de la clé de sauvegarde que donne le
/// lecteur (`lr-snes-42`, `ejs-psx-42`, `lr-42` ou `42`), ou null.
int? rommRomIdFromSaveKey(String key) {
  final last = key.split('-').last;
  final id = int.tryParse(last);
  return id != null && id > 0 ? id : null;
}

/// Le nom du fichier d'état que VJOD range dans RomM pour [key]. Toujours le
/// même pour un jeu, un émulateur et une personne : RomM remplace l'ancien
/// au lieu d'en ajouter un. Sur le compte partagé, [owner] (voir
/// [rommOwnerTag]) sépare les parties de chacun. [other] : la partie mise de
/// côté quand deux appareils ont joué chacun la leur.
String rommStateFileName(String key, {String owner = '', bool other = false}) {
  final safe = key.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  final name = owner.isEmpty ? safe : '$safe--$owner';
  return other ? '$name--autre.state' : '$name.state';
}

/// Un état rangé dans RomM.
class RommState {
  final int id;
  final String fileName;
  final String updatedAt;

  const RommState(this.id, this.fileName, this.updatedAt);
}

/// Les états de `GET /api/states?rom_id=…`.
List<RommState> parseRommStates(String body) {
  try {
    final json = jsonDecode(body);
    if (json is! List) return const [];
    return [
      for (final item in json)
        if (item is Map)
          RommState(
            _int(item['id']),
            _str(item['file_name']),
            _str(item['updated_at']),
          ),
    ];
  } catch (_) {
    return const [];
  }
}

/// L'état de [key] parmi [states], le plus récent s'il y en a plusieurs.
RommState? rommStateFor(
  List<RommState> states,
  String key, {
  String owner = '',
}) {
  final name = rommStateFileName(key, owner: owner);
  RommState? best;
  for (final state in states) {
    if (state.fileName != name) continue;
    if (best == null || state.updatedAt.compareTo(best.updatedAt) > 0) {
      best = state;
    }
  }
  return best;
}

/// La date (`updated_at`) de l'état que RomM vient de ranger, ou ''.
String parseRommStateDate(String body) {
  try {
    final json = jsonDecode(body);
    return json is Map ? _str(json['updated_at']) : '';
  } catch (_) {
    return '';
  }
}

/// Deux dates de RomM qui désignent la même version : sa base arrondit
/// parfois à la seconde ce qu'il a répondu au dixième.
bool sameRommVersion(String a, String b) {
  if (a.isEmpty || b.isEmpty) return false;
  if (a == b) return true;
  final x = DateTime.tryParse(a);
  final y = DateTime.tryParse(b);
  if (x == null || y == null) return false;
  return x.difference(y).abs() <= const Duration(seconds: 1);
}

/// Ce que l'appareil note, à côté de sa copie d'une partie, sur celle rangée
/// dans RomM : la dernière version vue d'ici, et si la copie attend encore
/// d'y partir. Sans ça, une partie finie pendant que RomM est coupé serait
/// remplacée par l'ancienne au lancement suivant.
class RommSaveNote {
  /// La clé de sauvegarde du lecteur et la personne, pour renvoyer la copie
  /// sans rouvrir le jeu.
  final String key;
  final String owner;

  /// `updated_at` de la version lue ou envoyée d'ici en dernier ('' : aucune).
  final String seen;

  /// Quand la copie a été faite, tant que RomM ne l'a pas ('' : il l'a).
  final String pendingSince;

  /// La copie d'ici est plus vieille que [seen] : l'appareil était plein, seule
  /// RomM a reçu la partie.
  final bool copyBehind;

  /// Ce qui a été rangé à côté dans RomM sans que la personne l'ait encore su
  /// ('' : rien), à dire à la reprise suivante.
  final String aside;

  /// Valeurs de [aside] : la partie d'ici, ou celle d'un autre appareil.
  static const asideOurs = 'ici', asideTheirs = 'ailleurs';

  /// Les empreintes des parties envoyées d'ici dont la réponse n'est jamais
  /// venue (coupure, appli fermée) : si RomM en a une, c'est la nôtre, pas
  /// celle d'un autre appareil.
  final List<String> unanswered;

  const RommSaveNote({
    this.key = '',
    this.owner = '',
    this.seen = '',
    this.pendingSince = '',
    this.copyBehind = false,
    this.aside = '',
    this.unanswered = const [],
  });

  RommSaveNote copyWith({
    String? key,
    String? owner,
    String? seen,
    String? pendingSince,
    bool? copyBehind,
    String? aside,
    List<String>? unanswered,
  }) => RommSaveNote(
    key: key ?? this.key,
    owner: owner ?? this.owner,
    seen: seen ?? this.seen,
    pendingSince: pendingSince ?? this.pendingSince,
    copyBehind: copyBehind ?? this.copyBehind,
    aside: aside ?? this.aside,
    unanswered: unanswered ?? this.unanswered,
  );

  bool get pending => pendingSince.isNotEmpty;

  /// [state] vient d'un autre appareil : on ne l'a jamais lu ici.
  bool isNews(RommState state) => !sameRommVersion(state.updatedAt, seen);

  /// Un autre appareil a joué après la copie qui attend.
  bool isOutrunBy(RommState state) {
    final theirs = DateTime.tryParse(state.updatedAt);
    final ours = DateTime.tryParse(pendingSince);
    return isNews(state) &&
        theirs != null &&
        ours != null &&
        theirs.isAfter(ours);
  }

  String encode() => jsonEncode({
    'cle': key,
    'qui': owner,
    'vu': seen,
    'a_envoyer': pendingSince,
    if (copyBehind) 'copie_vieille': true,
    if (aside.isNotEmpty) 'a_cote': aside,
    if (unanswered.isNotEmpty) 'sans_reponse': unanswered,
  });

  factory RommSaveNote.decode(String raw) {
    try {
      final json = jsonDecode(raw);
      if (json is! Map) return const RommSaveNote();
      final unanswered = json['sans_reponse'];
      return RommSaveNote(
        key: _str(json['cle']),
        owner: _str(json['qui']),
        seen: _str(json['vu']),
        pendingSince: _str(json['a_envoyer']),
        copyBehind: json['copie_vieille'] == true,
        aside: _str(json['a_cote']),
        unanswered: [
          if (unanswered is List) ...unanswered.whereType<String>(),
        ],
      );
    } catch (_) {
      return const RommSaveNote();
    }
  }
}

/// Dit quand RomM n'a pas reçu la partie mais qu'elle est à l'abri ici.
const String rommSaveKeptMessage =
    'RomM n\'a pas reçu ta partie : elle est gardée sur cet appareil et '
    'partira toute seule.';

/// RomM a répondu non : elle ne partira pas toute seule.
const String rommSaveRefusedMessage =
    'RomM n\'a pas accepté ta partie : elle est gardée sur cet appareil '
    'seulement.';

/// RomM répond, mais plus avec cette clé : supprimée dans son profil, ou
/// privée de ses droits. Attendre n'y changera rien.
bool rommKeyRefused(int? status) => status == 401 || status == 403;

/// La clé refusée : celle de l'appareil, ou celle que Ma TV garde pour tous.
String _rommRefusal(bool viaMaTv) => viaMaTv
    ? 'RomM refuse la clé de Ma TV'
    : 'RomM refuse la clé de cet appareil';

String _rommCause(int? status, bool viaMaTv) => rommKeyRefused(status)
    ? _rommRefusal(viaMaTv)
    : status == null || const {408, 502, 503, 504}.contains(status)
    ? 'RomM ne répond pas'
    : 'RomM a répondu une erreur ($status)';

/// Pourquoi les jeux de RomM manquent à l'écran.
String rommFailureMessage(int? status, {bool viaMaTv = false}) =>
    rommKeyRefused(status) && !viaMaTv
    ? '${_rommRefusal(false)} : rebranche-le dans les réglages RomM.'
    : '${_rommCause(status, viaMaTv)}.';

/// Ce qui attend une partie que RomM n'a pas prise.
String rommKeptMessageFor(int? status, {bool viaMaTv = false}) {
  if (rommRefusesForGood(status)) return rommSaveRefusedMessage;
  if (!rommKeyRefused(status)) return rommSaveKeptMessage;
  return '${_rommRefusal(viaMaTv)} : ta partie est gardée ici, elle partira '
      'quand RomM sera rebranché.';
}

/// Dits à la reprise : la partie qui s'ouvre n'est peut-être pas celle
/// qu'on attend. Rien n'est perdu, l'autre est dans RomM, à côté.
const String rommAsideOursMessage =
    'Tu as joué ailleurs depuis : c\'est cette partie-là qui reprend. Celle '
    'd\'ici est rangée dans RomM.';
const String rommAsideTheirsMessage =
    'Une autre partie de ce jeu n\'avait pas pu être lue ici : elle est rangée '
    'dans RomM, et celle d\'ici continue.';
const String _rommOldCopy =
    ' : tu reprends la partie gardée ici, peut-être pas la plus récente.';
const String rommOldCopyMessage = 'RomM ne répond pas$_rommOldCopy';

/// La même, avec la vraie raison : [rommOldCopyMessage] si RomM se tait.
String rommOldCopyMessageFor(int? status, {bool viaMaTv = false}) =>
    '${_rommCause(status, viaMaTv)}$_rommOldCopy';

bool isRommOldCopyMessage(String? message) =>
    message != null && message.endsWith(_rommOldCopy);

/// RomM a répondu qu'il ne prendra jamais cette partie (jeu retiré, fichier
/// trop gros) : insister ne sert à rien. Pas quand la clé est refusée, qu'il
/// est débordé ou en panne : derrière Ma TV, « RomM muet » est un 502.
bool rommRefusesForGood(int? status) =>
    status != null &&
    status >= 400 &&
    status < 500 &&
    !const {401, 403, 408, 429}.contains(status);

/// La version de RomM dans la réponse de `GET /api/heartbeat`
/// (`SYSTEM.VERSION`) : '' si c'est bien RomM sans version lisible, null si
/// la réponse n'est pas celle de RomM.
String? parseRommHeartbeatVersion(String body) {
  try {
    final json = jsonDecode(body);
    if (json is! Map) return null;
    final system = json['SYSTEM'];
    if (system is! Map) return null;
    final version = system['VERSION'];
    return version is String ? version.trim() : '';
  } catch (_) {
    return null;
  }
}

/// Le message pour un RomM trop ancien pour les jetons d'application.
String rommTooOldMessage(String version) =>
    'Ce RomM${version.isEmpty ? '' : ' ($version)'} est trop ancien : il ne '
    'connaît pas les jetons d\'application dont VJOD a besoin. Mets RomM à '
    'jour vers une version récente.';

/// Le message quand le compte RomM a déjà toutes ses clés (25 au plus, une
/// par appareil branché).
const String rommTooManyTokensMessage =
    'Ce compte RomM a déjà 25 appareils branchés, le maximum. Supprime les '
    'anciennes clés « VJOD » dans le profil RomM, puis réessaie.';

/// Un message clair pour une erreur HTTP de RomM.
String rommErrorMessage(int? status) => switch (status) {
  401 => 'RomM refuse l\'identifiant ou le mot de passe.',
  403 => 'Ce compte RomM n\'a pas le droit de lire les jeux.',
  404 => 'RomM ne répond pas à cette adresse. Vérifie-la (avec /romm à la fin si besoin).',
  null => 'RomM ne répond pas. Vérifie l\'adresse et ta connexion.',
  502 || 504 => 'RomM ne répond pas. Réessaie dans un moment.',
  _ => 'RomM a répondu une erreur ($status).',
};
