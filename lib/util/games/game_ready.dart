// VJOD 5.49 : un jeu prêt sur l'appareil pour un émulateur installé.
// Téléchargé et décompressé une seule fois, partagé entre le bouton Jouer et
// le préchargement en Wi-Fi : si le préchargement a commencé, Jouer reprend
// le même travail au lieu de télécharger une deuxième fois.
import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:server_core/server_core.dart';

import '../../playback/game_archive.dart';
import '../game_library.dart';
import '../game_storage.dart';
import 'external_emulators.dart';
import 'game_keep.dart';
import 'recent_games.dart';

/// Une préparation impossible, avec la phrase à montrer.
class GameReadyException implements Exception {
  GameReadyException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Où en est la préparation d'un jeu : null = rien en cours, sinon la part
/// téléchargée (0..1) ou -1 tant que la taille est inconnue.
typedef GameReadyProgress = ValueNotifier<double?>;

/// Le fichier qui retient le chemin du jeu prêt.
const String gameReadyMarker = '.pret';

/// Le fichier qui retient l'identifiant du jeu (le dossier porte un code).
const String gameReadyIdFile = '.jeu';

/// La fiche d'un jeu (libraryId, gameId) tirée de sa route `/game/a/b`.
(String, String)? gameIdsFromRoute(String route) {
  final segments = Uri.tryParse(route)?.pathSegments ?? const [];
  if (segments.length < 3 || segments[0] != 'game') return null;
  if (segments[1].isEmpty || segments[2].isEmpty) return null;
  return (segments[1], segments[2]);
}

abstract final class GameReady {
  static final Map<String, Future<String>> _running = {};
  static final Map<String, GameReadyProgress> _progress = {};
  static final Set<String> _readyGameIds = {};

  /// Déjà vu prêt sur l'appareil cette session (pour « · prêt » sur le bouton).
  static bool knownReady(String gameId) => _readyGameIds.contains(gameId);

  static String _key(String libraryId, String gameId) => '$libraryId\u0000$gameId';

  static GameReadyProgress progressOf(String libraryId, String gameId) =>
      _progress.putIfAbsent(_key(libraryId, gameId), () => ValueNotifier(null));

  /// Le chemin du jeu s'il est déjà prêt sur l'appareil, sans réseau.
  static Future<String?> readyPath(String libraryId, String gameId) async {
    try {
      final dir = await GameStorage.romDir(libraryId, gameId);
      final marker = File(p.join(dir.path, gameReadyMarker));
      if (await marker.exists()) {
        final path = (await marker.readAsString()).trim();
        if (path.isNotEmpty && await File(path).exists()) {
          _readyGameIds.add(gameId);
          return path;
        }
      }
      final reused = await reusableGameExtraction(dir);
      if (reused != null) _readyGameIds.add(gameId);
      return reused;
    } on FileSystemException {
      return null;
    }
  }

  /// Le jeu prêt à ouvrir : tout de suite s'il est là, sinon téléchargé une
  /// fois (une préparation déjà en cours est reprise).
  static Future<String> prepare(String libraryId, String gameId) {
    final key = _key(libraryId, gameId);
    final running = _running[key];
    if (running != null) return running;
    final future = _prepare(libraryId, gameId).whenComplete(() {
      _running.remove(key);
      progressOf(libraryId, gameId).value = null;
    });
    _running[key] = future;
    return future;
  }

  static Future<String> _prepare(String libraryId, String gameId) async {
    final dir = await GameStorage.romDir(libraryId, gameId);
    final ready = await readyPath(libraryId, gameId);
    if (ready != null) {
      await markGameUsed(dir);
      return ready;
    }
    final games = gamesApiForLibrary(libraryId);
    if (games == null) throw GameReadyException('Ce serveur ne gère pas les jeux.');
    final detail = await games.getGame(libraryId, gameId);
    if (detail == null) throw GameReadyException('Jeu introuvable.');
    await GameStorage.writeMeta(dir, detail.title, detail.system);
    final String name;
    try {
      name = sanitizeDownloadFileName(detail.fileName);
    } on FormatException {
      throw GameReadyException('Le nom du fichier de ce jeu n\'est pas valide.');
    }
    final rom = File(p.join(dir.path, name));
    final part = File('${rom.path}.part');
    if (!await rom.exists() || await part.exists()) {
      // La place d'abord : les jeux joués il y a le plus longtemps partent.
      await trimKeptGames(keep: dir);
      final progress = progressOf(libraryId, gameId);
      progress.value = -1;
      await part.writeAsString('');
      await games.downloadRom(
        libraryId,
        gameId,
        rom.path,
        onProgress: (received, total) {
          if (total > 0) progress.value = received / total;
        },
      );
      await part.delete();
    }
    String path = rom.path;
    if (await _isZip(rom)) {
      try {
        final extracted = await extractGameArchive(rom, dir, removeArchive: true);
        if (extracted == null) throw GameReadyException('L\'archive de ce jeu est vide.');
        path = extracted;
      } on GameArchiveException catch (e) {
        throw GameReadyException(e.message);
      }
    }
    await File(p.join(dir.path, gameReadyMarker)).writeAsString(path);
    await File(p.join(dir.path, gameReadyIdFile)).writeAsString(gameId);
    await markGameUsed(dir);
    _readyGameIds.add(gameId);
    return path;
  }

  static Future<bool> _isZip(File f) async {
    final h = await f.open();
    try {
      final s = await h.read(4);
      return s.length == 4 && s[0] == 0x50 && s[1] == 0x4B && s[2] == 0x03 && s[3] == 0x04;
    } finally {
      await h.close();
    }
  }

  static Future<bool> _onWifi() async {
    try {
      final r = await Connectivity().checkConnectivity();
      return r.contains(ConnectivityResult.wifi) || r.contains(ConnectivityResult.ethernet);
    } catch (_) {
      return false;
    }
  }

  /// En Wi-Fi seulement, et seulement pour un jeu qui s'ouvrira dans un
  /// émulateur installé : le prépare sans rien montrer.
  static Future<void> prefetch(String libraryId, String gameId, String core) async {
    if (!ExternalEmulators.supported) return;
    if (await ExternalEmulators.resolve(core) == null) return;
    if (await readyPath(libraryId, gameId) != null) return;
    if (!await _onWifi()) return;
    try {
      await prepare(libraryId, gameId);
    } catch (e) {
      debugPrint('[Préchargement] $e');
    }
  }

  static bool _scanned = false;

  /// Une fois par session : les jeux prêts sur l'appareil, pour la pastille
  /// « Prêt » des jaquettes. Ne lit que deux petits fichiers par jeu gardé.
  static Future<Set<String>> scanReady() async {
    if (_scanned) return _readyGameIds;
    _scanned = true;
    try {
      final root = await GameStorage.romsRoot();
      if (!await root.exists()) return _readyGameIds;
      await for (final library in root.list()) {
        if (library is! Directory) continue;
        await for (final game in library.list()) {
          if (game is! Directory) continue;
          final id = File(p.join(game.path, gameReadyIdFile));
          final marker = File(p.join(game.path, gameReadyMarker));
          if (await id.exists() && await marker.exists()) {
            _readyGameIds.add((await id.readAsString()).trim());
          }
        }
      }
    } on FileSystemException {
      // Pas de pastille : le jeu se lance quand même.
    }
    return _readyGameIds;
  }

  static bool _recentsDone = false;

  /// Une fois par session : les derniers jeux lancés qui s'ouvrent dans un
  /// émulateur installé sont préparés en Wi-Fi, un à la fois.
  static Future<void> prefetchRecents({int count = 3}) async {
    if (_recentsDone || !ExternalEmulators.supported) return;
    _recentsDone = true;
    if (!await _onWifi()) return;
    for (final recent in readRecentGames().take(count)) {
      final ids = gameIdsFromRoute(recent.route);
      if (ids == null) continue;
      final (libraryId, gameId) = ids;
      if (await readyPath(libraryId, gameId) != null) continue;
      try {
        final detail = await gamesApiForLibrary(libraryId)?.getGame(libraryId, gameId);
        if (detail == null) continue;
        await prefetch(libraryId, gameId, detail.core);
      } catch (e) {
        debugPrint('[Préchargement] $e');
      }
    }
  }
}
