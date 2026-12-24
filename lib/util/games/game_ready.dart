// VJOD 5.49 : un jeu prêt sur l'appareil pour un émulateur installé.
// Téléchargé et décompressé une seule fois, partagé entre le bouton Jouer et
// le préchargement en Wi-Fi : si le préchargement a commencé, Jouer reprend
// le même travail au lieu de télécharger une deuxième fois.
import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:server_core/server_core.dart';

import '../../playback/game_archive.dart';
import '../game_library.dart';
import '../game_storage.dart';
import 'external_emulators.dart';
import 'game_download.dart';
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

/// Une préparation en cours : elle s'arrête tant que le jeu n'est pas
/// [arrived] ; ensuite il ne reste qu'à le décompresser, autant finir.
class _Preparation {
  late final Future<String> done;
  GameDownload? download;
  bool arrived = false;
  bool cancelled = false;
}

abstract final class GameReady {
  static final Map<String, _Preparation> _running = {};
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
      if (reused != null) {
        _readyGameIds.add(gameId);
      } else {
        // Effacé depuis (ménage, réglages) : la pastille s'en va aussi.
        _readyGameIds.remove(gameId);
      }
      return reused;
    } on FileSystemException {
      return null;
    }
  }

  /// Le jeu prêt à ouvrir : tout de suite s'il est là, sinon téléchargé une
  /// fois (une préparation déjà en cours est reprise). Lance
  /// [GameDownloadCancelled] après un [cancel].
  static Future<String> prepare(String libraryId, String gameId) {
    // Quelqu'un l'attend pour jouer : ce n'est plus une avance qu'on arrête.
    if (_ahead == (libraryId, gameId)) {
      _ahead = null;
      _aheadBy = null;
    }
    return _start(libraryId, gameId);
  }

  static Future<String> _start(String libraryId, String gameId) {
    final key = _key(libraryId, gameId);
    final running = _running[key];
    if (running != null) return running.done;
    final preparation = _Preparation();
    _running[key] = preparation;
    preparation.done = _prepare(libraryId, gameId, preparation).whenComplete(() {
      if (!identical(_running[key], preparation)) return;
      _running.remove(key);
      progressOf(libraryId, gameId).value = null;
    });
    return preparation.done;
  }

  /// « Annuler » : arrête le téléchargement, pour que l'appui suivant sur
  /// Jouer reparte à neuf au lieu d'attendre celui-ci.
  static void cancel(String libraryId, String gameId) {
    final key = _key(libraryId, gameId);
    final running = _running[key];
    if (running == null || running.arrived) return;
    _running.remove(key);
    running.cancelled = true;
    running.download?.leave();
    progressOf(libraryId, gameId).value = null;
  }

  static Future<String> _prepare(String libraryId, String gameId, _Preparation preparation) async {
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
    await GameStorage.writeMeta(dir, detail.title, detail.systemLabel);
    final String name;
    try {
      name = sanitizeDownloadFileName(detail.fileName);
    } on FormatException {
      throw GameReadyException('Le nom du fichier de ce jeu n\'est pas valide.');
    }
    // La place d'abord : les jeux joués il y a le plus longtemps partent.
    await trimKeptGames(keep: dir, reserveBytes: detail.sizeBytes);
    if (preparation.cancelled) throw const GameDownloadCancelled();
    final rom = File(p.join(dir.path, name));
    final progress = progressOf(libraryId, gameId);
    progress.value = -1;
    final download = preparation.download = GameDownload.start(
      games,
      libraryId: libraryId,
      gameId: gameId,
      file: rom,
      expectedBytes: detail.sizeBytes,
      onProgress: (received, total) {
        if (total > 0 && !preparation.cancelled) progress.value = received / total;
      },
    );
    try {
      await download.done;
    } on GameDownloadException catch (e) {
      throw GameReadyException(e.message);
    }
    preparation.arrived = true;
    String path = rom.path;
    if (await _isZip(rom)) {
      try {
        final extracted = await extractGameArchive(rom, dir, removeArchive: true);
        if (extracted == null) {
          throw GameReadyException('L\'archive de ce jeu est vide ou incomplète. Réessaie.');
        }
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

  /// Le jeu préparé d'avance en ce moment (un seul à la fois, et seulement
  /// tant que personne n'a demandé à le lancer) et l'écran qui l'a demandé.
  static (String, String)? _ahead;
  static State? _aheadBy;

  /// En Wi-Fi seulement, et seulement pour un jeu qui s'ouvrira dans un
  /// émulateur installé : le prépare sans rien montrer. Prend la place d'une
  /// autre avance ; s'arrête avec l'écran [by] (voir [stopPrefetch]).
  static Future<void> prefetch(String libraryId, String gameId, String core, State by) async {
    if (!ExternalEmulators.supported) return;
    if (await ExternalEmulators.resolve(core) == null) return;
    if (await readyPath(libraryId, gameId) != null) return;
    if (!await _onWifi() || !by.mounted) return;
    if (_running.containsKey(_key(libraryId, gameId))) return;
    final before = _aheadBy;
    if (before != null) stopPrefetch(before);
    _ahead = (libraryId, gameId);
    _aheadBy = by;
    try {
      await _start(libraryId, gameId);
    } catch (e) {
      debugPrint('[Préchargement] $e');
    } finally {
      if (_ahead == (libraryId, gameId)) {
        _ahead = null;
        _aheadBy = null;
      }
    }
  }

  /// L'écran [by] se ferme : le jeu qu'il préparait d'avance n'est plus
  /// attendu, et le film qui démarre a besoin du réseau. Un jeu lancé
  /// entre-temps continue.
  static void stopPrefetch(State by) {
    final ahead = _ahead;
    if (ahead == null || !identical(_aheadBy, by)) return;
    _ahead = null;
    _aheadBy = null;
    cancel(ahead.$1, ahead.$2);
  }

  /// À chaque ouverture de Jeux : les jeux prêts sur l'appareil, pour la
  /// pastille « Prêt » des jaquettes. Ne lit que deux petits fichiers par jeu
  /// gardé, et oublie ceux que le ménage ou les réglages ont effacés.
  static Future<Set<String>> scanReady() async {
    final found = <String>{};
    try {
      final root = await GameStorage.romsRoot();
      if (await root.exists()) {
        await for (final library in root.list()) {
          if (library is! Directory) continue;
          await for (final game in library.list()) {
            if (game is! Directory) continue;
            final id = File(p.join(game.path, gameReadyIdFile));
            final marker = File(p.join(game.path, gameReadyMarker));
            if (await id.exists() && await marker.exists()) {
              found.add((await id.readAsString()).trim());
            }
          }
        }
      }
    } on FileSystemException {
      // Pas de pastille : le jeu se lance quand même.
    }
    _readyGameIds
      ..clear()
      ..addAll(found);
    return _readyGameIds;
  }

  static bool _recentsDone = false;

  /// Une fois par session : les derniers jeux lancés qui s'ouvrent dans un
  /// émulateur installé sont préparés en Wi-Fi, un à la fois, tant que
  /// l'écran [by] est là et qu'aucune fiche n'en prépare un autre.
  static Future<void> prefetchRecents(State by, {int count = 3}) async {
    if (_recentsDone || !ExternalEmulators.supported) return;
    _recentsDone = true;
    if (!await _onWifi()) return;
    for (final recent in readRecentGames().take(count)) {
      if (_running.isNotEmpty) return;
      if (!by.mounted) {
        // Parti avant la fin : la prochaine ouverture reprendra.
        _recentsDone = false;
        return;
      }
      final ids = gameIdsFromRoute(recent.route);
      if (ids == null) continue;
      final (libraryId, gameId) = ids;
      if (await readyPath(libraryId, gameId) != null) continue;
      try {
        final detail = await gamesApiForLibrary(libraryId)?.getGame(libraryId, gameId);
        if (detail == null) continue;
        if (_running.isNotEmpty) return;
        await prefetch(libraryId, gameId, detail.core, by);
      } catch (e) {
        debugPrint('[Préchargement] $e');
      }
    }
  }
}
