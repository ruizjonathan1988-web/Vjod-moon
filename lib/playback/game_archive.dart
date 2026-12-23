import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;

/// VJOD : ouvre l'archive .zip d'un jeu (venue de RomM, du serveur ou de
/// l'appareil) et choisit le fichier à lancer.
///
/// Toute l'archive est extraite, dossiers compris, pour qu'un jeu en
/// plusieurs fichiers (CD en .cue + .bin, plusieurs disques) fonctionne. Le
/// fichier lancé est choisi dans cet ordre : .m3u, .cue, .gdi, .chd ou .pbp,
/// sinon le plus gros fichier. Plusieurs disques sans .m3u en reçoivent un,
/// créé à côté, pour que le changement de disque marche.
///
/// Tout est écrit dans le dossier de cache du jeu, effacé en entier en
/// quittant (même règle qu'avant : seulement si la partie est sauvegardée).
/// La partie pure (chemins, choix du fichier, .m3u) est testée dans
/// `test/playback/game_archive_test.dart`.

/// Le sous-dossier du cache où l'archive est extraite.
const String gameArchiveFolder = 'extrait';

/// Le nom du .m3u que VJOD crée pour plusieurs disques.
const String generatedPlaylistName = 'vjod-disques.m3u';

/// Le chemin relatif sûr d'une entrée d'archive, avec des « / », ou null
/// quand elle n'est pas utilisable. L'archive vient d'ailleurs : un « .. »,
/// un chemin absolu, une lettre de lecteur ou un caractère nul la rendent
/// refusée plutôt que corrigée. Les deux séparateurs sont acceptés.
String? safeArchiveEntryPath(String name) {
  if (name.contains('\u0000')) return null;
  final parts = <String>[];
  for (final raw in name.split(RegExp(r'[/\\]'))) {
    final part = raw.trim();
    if (part.isEmpty || part == '.') continue;
    if (part == '..') return null;
    if (part.contains(':')) return null;
    parts.add(part);
  }
  if (parts.isEmpty) return null;
  // Un chemin qui commençait par « / » ou « \ » est absolu.
  final first = name.trimLeft();
  if (first.startsWith('/') || first.startsWith('\\')) return null;
  return parts.join('/');
}

/// Une entrée extraite : son chemin relatif (avec « / ») et sa taille.
class ArchiveEntryInfo {
  final String path;
  final int size;

  const ArchiveEntryInfo(this.path, this.size);
}

String _ext(String path) {
  final dot = path.lastIndexOf('.');
  final slash = path.lastIndexOf('/');
  if (dot <= slash + 1) return '';
  return path.substring(dot + 1).toLowerCase();
}

/// Rangement naturel : « Disc 2 » avant « Disc 10 ».
int _naturalCompare(String a, String b) {
  final re = RegExp(r'(\d+)|(\D+)');
  final ma = re.allMatches(a.toLowerCase()).toList();
  final mb = re.allMatches(b.toLowerCase()).toList();
  for (var i = 0; i < ma.length && i < mb.length; i++) {
    final x = ma[i].group(0)!;
    final y = mb[i].group(0)!;
    final nx = int.tryParse(x);
    final ny = int.tryParse(y);
    final c = nx != null && ny != null ? nx.compareTo(ny) : x.compareTo(y);
    if (c != 0) return c;
  }
  return ma.length.compareTo(mb.length);
}

/// Le choix du fichier à lancer parmi les entrées d'une archive.
class GameLaunchChoice {
  /// Le fichier à lancer, relatif au dossier d'extraction.
  final String launchPath;

  /// Le contenu du .m3u à créer sous [launchPath], ou null s'il n'y a rien
  /// à créer.
  final String? playlist;

  const GameLaunchChoice(this.launchPath, {this.playlist});
}

/// Choisit le fichier à lancer : .m3u, puis .cue, puis .gdi, puis .chd ou
/// .pbp, sinon le plus gros fichier. Quand plusieurs disques d'un même type
/// (.cue, .gdi, .chd, .pbp) sont là sans .m3u, un .m3u qui les liste dans
/// l'ordre est proposé. Null pour une archive vide.
GameLaunchChoice? chooseGameLaunchFile(List<ArchiveEntryInfo> entries) {
  if (entries.isEmpty) return null;
  final paths = [for (final e in entries) e.path]..sort(_naturalCompare);

  List<String> withExt(Set<String> exts) =>
      [for (final path in paths) if (exts.contains(_ext(path))) path];

  final playlists = withExt({'m3u'});
  if (playlists.isNotEmpty) return GameLaunchChoice(playlists.first);

  for (final exts in const [
    {'cue'},
    {'gdi'},
    {'chd', 'pbp'},
  ]) {
    final discs = withExt(exts);
    if (discs.isEmpty) continue;
    if (discs.length == 1) return GameLaunchChoice(discs.first);
    return GameLaunchChoice(
      generatedPlaylistName,
      playlist: '${discs.join('\n')}\n',
    );
  }

  var best = entries.first;
  for (final entry in entries) {
    if (entry.size > best.size) best = entry;
  }
  return GameLaunchChoice(best.path);
}

/// Une archive refusée : son message est à montrer tel quel.
class GameArchiveException implements Exception {
  final String message;

  GameArchiveException(this.message);

  @override
  String toString() => message;
}

/// Le marqueur qui retient le fichier à lancer d'une extraction réussie.
const String gameExtractionMarker = '.extracted';

/// Le fichier à lancer d'une extraction déjà faite dans [cacheDir], ou null.
/// Le .zip a pu être effacé depuis : la reprise ne passe que par le marqueur.
Future<String?> reusableGameExtraction(Directory cacheDir) async {
  final marker = File(p.join(cacheDir.path, gameExtractionMarker));
  try {
    if (!await marker.exists()) return null;
    final existing = (await marker.readAsString()).trim();
    if (existing.isNotEmpty && await File(existing).exists()) return existing;
  } on FileSystemException {
    // Marqueur illisible : on extrait de nouveau.
  }
  return null;
}

/// Préfixe d'une erreur renvoyée par l'isolat (seules des chaînes passent).
const String _errorPrefix = '\u0000';

/// Extrait tout [zip] dans `<cacheDir>/extrait/` et renvoie le chemin du
/// fichier à lancer (voir [chooseGameLaunchFile]).
///
/// Une extraction déjà faite est reprise telle quelle. Sinon le travail
/// (lecture de l'archive, écriture des fichiers, choix du fichier) se fait
/// dans un isolat, pour ne pas figer l'écran : seuls des chemins passent
/// entre les deux. Une fois l'extraction réussie et le marqueur écrit,
/// [removeArchive] efface le .zip s'il est dans [cacheDir] (jamais un fichier
/// de l'appareil lu en place).
///
/// Lance une [GameArchiveException] pour une entrée au nom dangereux ;
/// renvoie null pour une archive sans fichier. Dans les deux cas, comme pour
/// toute erreur, [removeArchive] efface aussi le .zip du cache : il est
/// souvent arrivé coupé, l'essai suivant doit le retélécharger.
Future<String?> extractGameArchive(
  File zip,
  Directory cacheDir, {
  bool removeArchive = false,
}) {
  final running = _extracting[cacheDir.path];
  if (running != null) return running;
  final extraction = _extract(zip, cacheDir, removeArchive).whenComplete(() {
    _extracting.remove(cacheDir.path);
  });
  _extracting[cacheDir.path] = extraction;
  return extraction;
}

/// Les extractions en cours, par dossier : le lecteur intégré et la
/// préparation pour un émulateur installé qui arrivent ensemble partagent la
/// même, au lieu de s'effacer l'un l'autre les fichiers.
final Map<String, Future<String?>> _extracting = {};

Future<String?> _extract(
  File zip,
  Directory cacheDir,
  bool removeArchive,
) async {
  final reused = await reusableGameExtraction(cacheDir);
  if (reused != null) return reused;

  final zipPath = zip.path;
  final cachePath = cacheDir.path;
  final inCache = removeArchive && p.isWithin(cachePath, zipPath);
  final String result;
  try {
    result = await Isolate.run(
      () => extractGameArchiveInIsolate(zipPath, cachePath),
    );
  } catch (_) {
    await _dropBrokenExtraction(cachePath, inCache ? zip : null);
    rethrow;
  }
  if (result.isEmpty || result.startsWith(_errorPrefix)) {
    await _dropBrokenExtraction(cachePath, inCache ? zip : null);
    if (result.isEmpty) return null;
    throw GameArchiveException(result.substring(_errorPrefix.length));
  }

  if (inCache) {
    try {
      await zip.delete();
    } on FileSystemException {
      // La place n'est pas libérée, mais le jeu se lance quand même.
    }
  }
  return result;
}

/// Après une extraction ratée : ni le début extrait, ni l'archive du cache ne
/// serviront, et ils prennent de la place.
Future<void> _dropBrokenExtraction(String cachePath, File? zip) async {
  try {
    final partial = Directory(p.join(cachePath, gameArchiveFolder));
    if (await partial.exists()) await partial.delete(recursive: true);
    if (zip != null && await zip.exists()) await zip.delete();
  } on FileSystemException {
    // L'essai suivant recommence de toute façon par un dossier vide.
  }
}

/// Le travail de [extractGameArchive], fait dans l'isolat : ne reçoit et ne
/// renvoie que des chaînes. Le résultat est le fichier à lancer, '' pour une
/// archive sans fichier, ou une erreur précédée du caractère nul.
String extractGameArchiveInIsolate(String zipPath, String cacheDirPath) {
  try {
    return extractGameArchiveSync(zipPath, cacheDirPath) ?? '';
  } on GameArchiveException catch (e) {
    return '$_errorPrefix${e.message}';
  }
}

/// L'extraction elle-même, synchrone : voir [extractGameArchive].
String? extractGameArchiveSync(String zipPath, String cacheDirPath) {
  const unusable =
      'L\'archive téléchargée contient un nom de fichier inutilisable.';
  final root = Directory(p.join(cacheDirPath, gameArchiveFolder));
  if (root.existsSync()) root.deleteSync(recursive: true);
  root.createSync(recursive: true);

  final entries = <ArchiveEntryInfo>[];
  final input = InputFileStream(zipPath);
  try {
    final archive = ZipDecoder().decodeStream(input);
    for (final entry in archive) {
      if (!entry.isFile) continue;
      final relative = safeArchiveEntryPath(entry.name);
      if (relative == null) throw GameArchiveException(unusable);
      final outPath = p.joinAll([root.path, ...relative.split('/')]);
      // Ceinture et bretelles : rien ne sort du dossier d'extraction.
      if (!p.isWithin(root.path, outPath)) {
        throw GameArchiveException(unusable);
      }
      Directory(p.dirname(outPath)).createSync(recursive: true);
      final output = OutputFileStream(outPath);
      try {
        entry.writeContent(output);
      } finally {
        output.closeSync();
      }
      entries.add(ArchiveEntryInfo(relative, entry.size));
    }
  } finally {
    input.closeSync();
  }

  final choice = chooseGameLaunchFile(entries);
  if (choice == null) return null;
  final launch = p.joinAll([root.path, ...choice.launchPath.split('/')]);
  final playlist = choice.playlist;
  if (playlist != null) File(launch).writeAsStringSync(playlist);
  File(p.join(cacheDirPath, gameExtractionMarker)).writeAsStringSync(launch);
  return launch;
}
