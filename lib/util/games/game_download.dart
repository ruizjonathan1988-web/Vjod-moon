// VJOD : le fichier d'un jeu, téléchargé au propre et une seule fois. Il
// s'écrit à côté (`.part`) et ne prend son nom qu'une fois complet : un
// téléchargement coupé (retour, réseau, box éteinte) ne passe jamais pour le
// jeu. Le lecteur intégré et la préparation pour un émulateur installé
// partagent le même transfert.
import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:server_core/server_core.dart';

import 'game_keep.dart';

/// Un jeu qui n'a pas pu être téléchargé, avec la phrase à montrer.
class GameDownloadException implements Exception {
  GameDownloadException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Téléchargement arrêté exprès (« Annuler », retour) : rien à signaler.
class GameDownloadCancelled implements Exception {
  const GameDownloadCancelled();
  @override
  String toString() => 'Téléchargement arrêté.';
}

/// Un transfert en cours et ceux qui l'attendent.
class _Transfer {
  _Transfer(this.games, this.part);

  final GamesApi games;

  /// Un nom par essai : un essai arrêté finit d'effacer le sien sans toucher
  /// à celui du suivant.
  final File part;
  final Set<GameDownload> waiting = {};
  late final Future<void> done;
  bool cancelled = false;
}

/// Une demande de téléchargement. Plusieurs demandes du même fichier
/// partagent un transfert, arrêté quand la dernière s'en va ([leave]).
class GameDownload {
  GameDownload._(this._transfer, this._onProgress);

  final _Transfer _transfer;
  final void Function(int received, int total)? _onProgress;

  static final Map<String, _Transfer> _running = {};

  /// Compté par fichier : le premier essai d'une session réécrit donc sur ce
  /// qu'a laissé l'appli tuée en plein téléchargement.
  static final Map<String, int> _attempts = {};

  /// Le jeu complet dans [file] : tout de suite s'il y est, sinon téléchargé.
  ///
  /// [expectedBytes] est la taille annoncée par le serveur (0 : inconnue).
  /// [keepsArchive] : le .zip est lu tel quel (jeux d'arcade), il ne sera pas
  /// extrait à côté.
  static GameDownload start(
    GamesApi games, {
    required String libraryId,
    required String gameId,
    required File file,
    int expectedBytes = 0,
    bool keepsArchive = false,
    void Function(int received, int total)? onProgress,
  }) {
    final path = file.path;
    final running = _running[path];
    final transfer = running ?? _Transfer(games, _nextPart(path));
    final request = GameDownload._(transfer, onProgress);
    transfer.waiting.add(request);
    if (running == null) {
      _running[path] = transfer;
      transfer.done = _fetch(
        transfer,
        libraryId: libraryId,
        gameId: gameId,
        file: file,
        expectedBytes: expectedBytes,
        keepsArchive: keepsArchive,
      ).whenComplete(() {
        if (identical(_running[path], transfer)) _running.remove(path);
      });
    }
    return request;
  }

  static File _nextPart(String path) {
    final attempt = _attempts.update(path, (n) => n + 1, ifAbsent: () => 1);
    return File('$path.$attempt.part');
  }

  /// Fini quand le fichier est là en entier. Lance [GameDownloadCancelled]
  /// quand tout le monde est parti, [GameDownloadException] quand il y a une
  /// phrase à montrer, ou l'erreur du serveur de jeux.
  Future<void> get done => _transfer.done;

  /// Ce demandeur n'attend plus le jeu ; le dernier à partir arrête tout.
  void leave() {
    final transfer = _transfer;
    if (!transfer.waiting.remove(this) || transfer.waiting.isNotEmpty) return;
    transfer.cancelled = true;
    // Un nouvel essai ne doit pas rejoindre celui qui s'arrête.
    _running.removeWhere((_, running) => identical(running, transfer));
    transfer.games.cancelRomDownload(transfer.part.path);
  }

  static Future<void> _fetch(
    _Transfer transfer, {
    required String libraryId,
    required String gameId,
    required File file,
    required int expectedBytes,
    required bool keepsArchive,
  }) async {
    // Un .zip n'a pas toujours la taille annoncée : RomM en fabrique un pour
    // un jeu en plusieurs fichiers, Moonbase envoie parfois son contenu.
    final isZip = p.extension(file.path).toLowerCase() == '.zip';
    if (await _isComplete(file, isZip ? 0 : expectedBytes)) {
      if (!isZip || !keepsArchive || !await _isCutZip(file)) return;
      await _delete(file);
    }

    final missing = await makeRoomForGame(
      file.parent,
      // L'archive et son contenu vivent un moment côte à côte.
      isZip && !keepsArchive ? expectedBytes * 2 : expectedBytes,
    );
    if (missing > 0) throw GameDownloadException(gameRoomMessage(missing));
    if (transfer.cancelled) throw const GameDownloadCancelled();

    final part = transfer.part;
    var announced = 0;
    try {
      await transfer.games.downloadRom(
        libraryId,
        gameId,
        part.path,
        onProgress: (received, total) {
          if (total > 0) announced = total;
          for (final request in [...transfer.waiting]) {
            request._onProgress?.call(received, total);
          }
        },
      );
    } catch (_) {
      await _delete(part);
      if (transfer.cancelled) throw const GameDownloadCancelled();
      if (await deviceIsFull(file.parent)) {
        throw GameDownloadException(deviceFullMessage);
      }
      rethrow;
    }
    if (transfer.cancelled) {
      await _delete(part);
      throw const GameDownloadCancelled();
    }
    final wanted = announced > 0 ? announced : (isZip ? 0 : expectedBytes);
    if (await part.length() < wanted) {
      await _delete(part);
      throw GameDownloadException(
        'Le jeu n\'est pas arrivé en entier. Réessaie.',
      );
    }
    await part.rename(file.path);
  }

  /// [file] est là en entier. Les versions d'avant écrivaient directement
  /// dessus (parfois avec un témoin vide `<jeu>.part` à côté) : ce qu'elles
  /// ont laissé coupé est effacé.
  static Future<bool> _isComplete(File file, int expectedBytes) async {
    final witness = File('${file.path}.part');
    final interrupted = await witness.exists();
    if (interrupted) await _delete(witness);
    if (!await file.exists()) return false;
    if (!interrupted &&
        (expectedBytes <= 0 || await file.length() >= expectedBytes)) {
      return true;
    }
    await _delete(file);
    return false;
  }

  /// Un .zip coupé en route, laissé par une version d'avant : il lui manque sa
  /// table, à la fin. Personne n'ouvre ceux d'arcade avant l'émulateur, qui
  /// échouait donc à chaque fois.
  static Future<bool> _isCutZip(File file) async {
    final zip = await file.open();
    try {
      final start = await zip.read(2);
      if (start.length < 2 || start[0] != 0x50 || start[1] != 0x4b) {
        return false;
      }
      // Un commentaire de 64 Ko au plus peut suivre la table.
      final length = await zip.length();
      final from = length > 65557 ? length - 65557 : 0;
      await zip.setPosition(from);
      final end = await zip.read(length - from);
      for (var i = end.length - 22; i >= 0; i--) {
        if (end[i] == 0x50 &&
            end[i + 1] == 0x4b &&
            end[i + 2] == 0x05 &&
            end[i + 3] == 0x06) {
          return false;
        }
      }
      return true;
    } finally {
      await zip.close();
    }
  }

  static Future<void> _delete(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // Déjà parti, ou encore ouvert : le prochain essai s'en charge.
    }
  }
}

/// Le BIOS [bios] d'un jeu du serveur dans [file], téléchargé s'il manque ou
/// s'il est plus petit qu'annoncé (box éteinte en plein téléchargement, avec
/// une version d'avant) : un BIOS coupé empêchait tous les jeux de la console de
/// démarrer, sans jamais être repris.
Future<void> fetchGameBios(
  GamesApi games, {
  required String libraryId,
  required GameBios bios,
  required File file,
}) async {
  if (await file.exists() && await file.length() >= bios.sizeBytes) return;
  final part = File('${file.path}.part');
  await games.downloadBios(libraryId, bios.id, part.path);
  // Une source sans BIOS (RomM) ne donne rien : ceux de l'appareil servent.
  if (await part.exists()) await part.rename(file.path);
}
