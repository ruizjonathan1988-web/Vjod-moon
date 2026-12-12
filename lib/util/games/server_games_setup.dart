import 'package:server_core/server_core.dart';

/// « Jeux du serveur » : régler depuis VJOD ce qui se faisait dans Jellyfin
/// (médiathèque « Contenu mixte » d'un dossier Jeux, puis la cocher comme
/// bibliothèque de jeux dans le plugin Moonbase).
///
/// Tout passe par l'API : aucun redémarrage de Jellyfin, aucune mise à jour
/// de plugin. Enregistrer la configuration de Moonbase relance d'elle-même
/// l'analyse des jeux (MoonfinPlugin.UpdateConfiguration).

/// L'identifiant du plugin Moonbase (MoonfinPlugin.Id).
const String moonbasePluginId = '8c5d0e91-4f2a-4b6d-9e3f-1a7c8d9e0f2b';

/// Les clés de la configuration de Moonbase utilisées ici.
const String moonbaseGamesEnabledKey = 'GamesEnabled';
const String moonbaseGameLibraryIdsKey = 'GameLibraryIds';

/// Quand la liste de Moonbase est vide, le plugin prend les médiathèques
/// dont le nom contient « game », « rom » ou « emulat » (GamesService).
final RegExp moonbaseAutoDetectName = RegExp(
  'game|rom|emulat',
  caseSensitive: false,
);

/// Le nom proposé pour la nouvelle médiathèque.
const String defaultServerGamesLibraryName = 'Jeux';

/// Jellyfin écrit un identifiant avec ou sans tirets selon l'endroit.
String normalizeLibraryId(String id) =>
    id.trim().toLowerCase().replaceAll('-', '');

bool sameLibraryId(String a, String b) =>
    normalizeLibraryId(a) == normalizeLibraryId(b);

/// Les identifiants cochés dans Moonbase (liste vide = détection par nom).
List<String> configuredGameLibraryIds(Map<String, dynamic> config) {
  final raw = config[moonbaseGameLibraryIdsKey];
  if (raw is! List) return const [];
  return [
    for (final id in raw)
      if (id is String && id.trim().isNotEmpty) id,
  ];
}

bool moonbaseGamesEnabled(Map<String, dynamic> config) =>
    config[moonbaseGamesEnabledKey] == true;

/// Les médiathèques que Moonbase traite comme des bibliothèques de jeux :
/// celles cochées, ou à défaut celles reconnues à leur nom.
List<String> effectiveGameLibraryIds(
  Map<String, dynamic> config,
  List<VirtualFolderInfo> folders,
) {
  final configured = configuredGameLibraryIds(config);
  if (configured.isNotEmpty) return configured;
  return [
    for (final folder in folders)
      if (folder.itemId.isNotEmpty &&
          moonbaseAutoDetectName.hasMatch(folder.name))
        folder.itemId,
  ];
}

bool isMarkedGameLibrary(
  Map<String, dynamic> config,
  List<VirtualFolderInfo> folders,
  String libraryId,
) => effectiveGameLibraryIds(
  config,
  folders,
).any((id) => sameLibraryId(id, libraryId));

/// La configuration à renvoyer à Moonbase avec [libraryId] coché ou non.
///
/// Moonbase remplace toute sa configuration à l'enregistrement : on part donc
/// de celle lue et on ne touche qu'à la liste (et à l'activation des jeux
/// quand on coche). Si la liste était vide, les médiathèques reconnues à leur
/// nom y sont recopiées, pour qu'elles ne disparaissent pas des jeux.
Map<String, dynamic> withGameLibrary(
  Map<String, dynamic> config,
  List<VirtualFolderInfo> folders,
  String libraryId, {
  required bool marked,
}) {
  final ids = <String>[];
  for (final id in effectiveGameLibraryIds(config, folders)) {
    if (!ids.any((kept) => sameLibraryId(kept, id))) ids.add(id);
  }
  ids.removeWhere((id) => sameLibraryId(id, libraryId));
  if (marked) ids.add(libraryId);
  return {
    ...config,
    moonbaseGameLibraryIdsKey: ids,
    if (marked) moonbaseGamesEnabledKey: true,
  };
}

String _normalizePath(String path) {
  var p = path.trim().replaceAll('\\', '/');
  while (p.length > 1 && p.endsWith('/')) {
    p = p.substring(0, p.length - 1);
  }
  return p;
}

bool samePath(String a, String b) => _normalizePath(a) == _normalizePath(b);

/// La médiathèque qui contient déjà [path], s'il y en a une.
VirtualFolderInfo? libraryForPath(
  List<VirtualFolderInfo> folders,
  String path,
) {
  for (final folder in folders) {
    if (folder.locations.any((location) => samePath(location, path))) {
      return folder;
    }
  }
  return null;
}

VirtualFolderInfo? libraryNamed(List<VirtualFolderInfo> folders, String name) {
  final wanted = name.trim().toLowerCase();
  for (final folder in folders) {
    if (folder.name.trim().toLowerCase() == wanted) return folder;
  }
  return null;
}

/// Les sous-dossiers d'un dossier Jeux (une console par dossier), triés,
/// sans les dossiers cachés.
List<String> consoleFolderNames(List<Map<String, dynamic>> entries) {
  final names = <String>[
    for (final entry in entries)
      if ((entry['Type'] as String?)?.toLowerCase() != 'file')
        if (entry['Name'] case final String name)
          if (name.isNotEmpty && !name.startsWith('.')) name,
  ];
  names.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  return names;
}

/// Une étape qui a échoué, avec un message en français pour l'écran.
class ServerGamesSetupException implements Exception {
  const ServerGamesSetupException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Ce que la mise en place a fait.
class ServerGamesSetupResult {
  const ServerGamesSetupResult({required this.library, required this.created});

  final VirtualFolderInfo library;

  /// Vrai quand une médiathèque a été créée (faux : dossier ajouté à une
  /// médiathèque existante, ou déjà présent).
  final bool created;
}

/// Les appels au serveur, pour un compte administrateur.
class ServerGamesSetup {
  ServerGamesSetup({
    required this.libraries,
    required this.plugins,
    required this.environment,
    required this.items,
  });

  factory ServerGamesSetup.of(MediaServerClient client) => ServerGamesSetup(
    libraries: client.adminLibraryApi,
    plugins: client.adminPluginsApi,
    environment: client.adminEnvironmentApi,
    items: client.adminItemsApi,
  );

  final AdminLibraryApi libraries;
  final AdminPluginsApi plugins;
  final AdminEnvironmentApi environment;
  final AdminItemsApi items;

  /// Vrai quand Moonbase est installé et actif sur le serveur.
  Future<bool> moonbaseInstalled() async {
    final installed = await plugins.getInstalledPlugins();
    return installed.any((p) => sameLibraryId(p.id, moonbasePluginId));
  }

  Future<Map<String, dynamic>> readMoonbaseConfig() async {
    try {
      return await plugins.getPluginConfiguration(moonbasePluginId);
    } catch (_) {
      throw const ServerGamesSetupException(
        'Impossible de lire les réglages de Moonbase. Le plugin est-il installé ?',
      );
    }
  }

  /// Coche ou décoche [libraryId] dans Moonbase. Relit la configuration juste
  /// avant d'écrire pour ne rien écraser.
  Future<void> setGameLibrary(String libraryId, {required bool marked}) async {
    final folders = await libraries.getVirtualFolders();
    final config = await readMoonbaseConfig();
    await plugins.updatePluginConfiguration(
      moonbasePluginId,
      withGameLibrary(config, folders, libraryId, marked: marked),
    );
  }

  /// Analyse cette seule médiathèque (pas tout le serveur).
  Future<void> scan(String libraryId) =>
      items.refreshItem(libraryId, recursive: true);

  /// Le parcours complet : dossier → médiathèque → Moonbase → analyse.
  Future<ServerGamesSetupResult> setUp({
    required String path,
    String name = defaultServerGamesLibraryName,
    Map<String, dynamic>? libraryOptions,
  }) async {
    final cleanPath = path.trim();
    final cleanName = name.trim().isEmpty
        ? defaultServerGamesLibraryName
        : name.trim();
    if (cleanPath.isEmpty) {
      throw const ServerGamesSetupException('Choisis d\'abord un dossier.');
    }
    try {
      await environment.validatePath(cleanPath, isFile: false);
    } catch (_) {
      throw ServerGamesSetupException(
        'Le dossier « $cleanPath » n\'existe pas sur le serveur. '
        'Jellyfin ne sait pas créer de dossier : crée-le d\'abord sur la '
        'seedbox (FTP, SSH ou ton client torrent), puis reviens ici.',
      );
    }

    var folders = await libraries.getVirtualFolders();
    var library = libraryForPath(folders, cleanPath);
    var created = false;
    if (library == null) {
      final named = libraryNamed(folders, cleanName);
      if (named != null) {
        await libraries.addMediaPath(
          named.name,
          cleanPath,
          libraryId: named.itemId,
        );
      } else {
        await libraries.addVirtualFolder(
          name: cleanName,
          // Contenu mixte : pas de type.
          collectionType: null,
          paths: [cleanPath],
          libraryOptions: libraryOptions,
        );
        created = true;
      }
      folders = await libraries.getVirtualFolders();
      library = libraryForPath(folders, cleanPath);
      if (library == null || library.itemId.isEmpty) {
        throw const ServerGamesSetupException(
          'La médiathèque a été demandée mais le serveur ne la montre pas '
          'encore. Réessaie dans un instant.',
        );
      }
    }

    await setGameLibrary(library.itemId, marked: true);
    await scan(library.itemId);
    return ServerGamesSetupResult(library: library, created: created);
  }
}
