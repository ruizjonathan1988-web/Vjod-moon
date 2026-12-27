import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

/// Les cartes mémoire que l'émulateur range lui-même, sans passer par la pile
/// `.srm` de VJOD : Dreamcast, GameCube et PSP.
///
/// Relevé dans leur code :
/// - Flycast : `<système>/dc/vmu_save_A1.bin`, une carte pour tous les jeux,
///   sauf avec le réglage `reicast_per_content_vmus` : alors
///   `<sauvegardes>/<numéro du disque>.A1.bin`, une par jeu, que les disques d'un
///   même jeu partagent. À défaut il prend `<nom du fichier>.A1.bin`, qu'il
///   renomme.
/// - Dolphin : `<sauvegardes>/User/GC`.
/// - PPSSPP : `<sauvegardes>/PSP/SAVEDATA`.
const Map<String, String?> _cardFolders = {
  'flycast': null,
  'dolphin': 'User/GC',
  'ppsspp': 'PSP/SAVEDATA',
};

bool keepsOwnCards(String coreId) => _cardFolders.containsKey(coreId);

/// La sauvegarde VJOD contient la carte : la reprendre remplace, à la
/// sauvegarde suivante dans le jeu, tout ce que la carte a reçu depuis.
bool cardInSaveState(String coreId) => coreId == 'flycast';

/// Une carte par prise : quatre manettes, deux emplacements.
final _cardFile = RegExp(r'\.[A-D][12]\.bin$');
const _ports = ['A1', 'A2', 'B1', 'B2', 'C1', 'C2', 'D1', 'D2'];

/// Le dossier de sauvegardes à donner à [coreId] : un par profil ([owner]).
/// Ce qui était commun y est copié ; les originaux ne bougent pas. Un échec
/// empêche de lancer le jeu, qui partirait sans la sauvegarde du joueur.
Future<String> prepareGameCards({
  required String saveDir,
  required String owner,
  required String coreId,
  required String contentPath,
  String? systemDir,
  bool fresh = false,
}) async {
  final folder = _cardFolders[coreId];
  if (folder != null) {
    // Personne de connecté, un jeu de l'appareil ou un match : comme avant.
    if (owner.isEmpty) return saveDir;
    final dir = p.join(saveDir, 'cartes--$owner', coreId);
    await Directory(dir).create(recursive: true);
    if (!fresh) {
      await _adoptFolder(
        Directory(p.join(saveDir, folder)),
        Directory(p.join(dir, folder)),
      );
    }
    return dir;
  }

  final dir = p.join(
    saveDir,
    owner.isEmpty ? 'cartes' : 'cartes--$owner',
    coreId,
  );
  await Directory(dir).create(recursive: true);
  if (fresh) return dir;
  // Avant toute copie, qui passerait pour une sauvegarde du dernier jeu.
  await GameCards.settleLastGame(dir);

  // Les cartes « une par jeu », si le réglage de l'émulateur était mis.
  await for (final entry in Directory(saveDir).list(followLinks: false)) {
    if (entry is! File || !_cardFile.hasMatch(entry.path)) continue;
    await adoptSave(entry, File(p.join(dir, p.basename(entry.path))));
  }
  // La carte commune, sous le nom du fichier du jeu : l'émulateur ne la prend
  // que si ce jeu n'a pas encore la sienne. À chaque lancement, donc, sans
  // risque : un autre jeu peut porter le même nom de fichier.
  if (systemDir != null) {
    final game = p.basenameWithoutExtension(contentPath);
    for (final port in _ports) {
      await adoptSave(
        File(p.join(systemDir, 'dc', 'vmu_save_$port.bin')),
        File(p.join(dir, '$game.$port.bin')),
      );
    }
  }
  return dir;
}

/// Les cartes Dreamcast d'un jeu. Leur nom vient du disque, que VJOD ne lit pas :
/// ce sont celles que l'émulateur crée ou écrit pendant que ce jeu tourne, et
/// les autres prises du même disque. Tant qu'on n'en a vu aucune, toutes celles
/// du profil comptent : au pire, une question de trop.
class GameCards {
  GameCards._(this._dir, this._id, this._before);

  final String _dir;
  final String _id;

  /// Les cartes telles qu'elles étaient avant de lancer le jeu.
  final Map<String, int> _before;

  /// Le dernier jeu lancé et les cartes d'alors : ce qu'il a écrit ensuite est à
  /// lui, même si l'appli s'est arrêtée sans qu'on regarde.
  static File _lastGame(String dir) => File(p.join(dir, 'dernier.jeu'));

  /// À appeler avant de lancer le jeu, une fois les copies faites.
  static Future<GameCards> open(String dir, String id) async {
    final cards = GameCards._(dir, id, await _dates(dir));
    await _lastGame(dir).writeAsString(
      jsonEncode({'jeu': id, 'cartes': cards._before}),
      flush: true,
    );
    return cards;
  }

  static Future<void> settleLastGame(String dir) async {
    final file = _lastGame(dir);
    if (!await file.exists()) return;
    final Object? last;
    try {
      last = jsonDecode(await file.readAsString());
    } on FormatException {
      return; // Coupée en pleine écriture : le jeu n'était pas encore lancé.
    }
    if (last case {
      'jeu': final String id,
      'cartes': final Map<String, dynamic> before,
    }) {
      await _discs(dir, id, before, await _dates(dir));
    }
  }

  static Future<Map<String, int>> _dates(String dir) async => {
    await for (final entry in Directory(dir).list(followLinks: false))
      if (entry is File && _cardFile.hasMatch(entry.path))
        p.basename(entry.path):
            (await entry.lastModified()).microsecondsSinceEpoch,
  };

  static String _discOf(String card) => card.replaceFirst(_cardFile, '');

  /// Les disques de ce jeu, un par ligne dans `<jeu>.cartes`, avec ceux dont une
  /// carte a changé de [before] à [now].
  static Future<Set<String>> _discs(
    String dir,
    String id,
    Map<String, dynamic> before,
    Map<String, int> now,
  ) async {
    final file = File(p.join(dir, '$id.cartes'));
    final known = await file.exists()
        ? (await file.readAsLines()).toSet()
        : <String>{};
    final seen = {
      ...known,
      for (final MapEntry(:key, :value) in now.entries)
        if (before[key] != value) _discOf(key),
    };
    if (seen.length > known.length) {
      await file.writeAsString(seen.join('\n'), flush: true);
    }
    return seen;
  }

  /// Le contenu des cartes du jeu, null sans carte.
  Future<Uint8List?> read() async {
    final now = await _dates(_dir);
    final discs = await _discs(_dir, _id, _before, now);
    final mine = [
      for (final card in now.keys)
        if (discs.isEmpty || discs.contains(_discOf(card))) card,
    ]..sort();
    if (mine.isEmpty) return null;
    final all = BytesBuilder(copy: false);
    for (final card in mine) {
      all.add(await File(p.join(_dir, card)).readAsBytes());
    }
    return all.takeBytes();
  }
}

/// Copiée à côté puis renommée : jamais une moitié de sauvegarde. Un échec
/// empêche de lancer le jeu, qui partirait sans la sauvegarde du joueur.
Future<void> adoptSave(File shared, File mine) async {
  if (await mine.exists() || !await shared.exists()) return;
  final tmp = File('${mine.path}.tmp');
  try {
    // Vraiment sur le disque avant de compter pour la sienne.
    await tmp.writeAsBytes(await shared.readAsBytes(), flush: true);
    await tmp.rename(mine.path);
  } catch (_) {
    try {
      if (await tmp.exists()) await tmp.delete();
    } on FileSystemException {
      // L'erreur de copie est celle qui compte.
    }
    rethrow;
  }
}

/// [adoptSave] pour un dossier entier : il n'apparaît sous son nom qu'une fois
/// complet. Une copie interrompue recommence du début.
Future<void> _adoptFolder(Directory shared, Directory mine) async {
  if (await mine.exists() || !await shared.exists()) return;
  final tmp = Directory('${mine.path}.tmp');
  try {
    if (await tmp.exists()) await tmp.delete(recursive: true);
    await tmp.create(recursive: true);
    await for (final entry in shared.list(
      recursive: true,
      followLinks: false,
    )) {
      final target = p.join(tmp.path, p.relative(entry.path, from: shared.path));
      if (entry is Directory) {
        await Directory(target).create(recursive: true);
      } else if (entry is File) {
        final copy = File(target);
        await copy.parent.create(recursive: true);
        await entry.copy(target);
        // Vraiment sur le disque, comme [adoptSave].
        final open = await copy.open(mode: FileMode.append);
        try {
          await open.flush();
        } finally {
          await open.close();
        }
      }
    }
    await tmp.rename(mine.path);
  } catch (_) {
    try {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    } on FileSystemException {
      // L'erreur de copie est celle qui compte.
    }
    rethrow;
  }
}
