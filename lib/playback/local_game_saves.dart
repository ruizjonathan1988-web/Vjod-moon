import 'dart:io';

import 'package:server_core/server_core.dart';

import 'local_game_launch.dart';

/// Lance [write] ; s'il échoue et que [makeRoom] a libéré de la place, une
/// deuxième fois. Une copie de secours ne doit pas empêcher d'enregistrer la
/// partie elle-même.
Future<void> writeOrMakeRoom(
  Future<void> Function() write,
  Future<bool> Function() makeRoom,
) async {
  try {
    await write();
  } catch (_) {
    if (!await makeRoom()) rethrow;
    await write();
  }
}

/// A [GamesApi] that keeps saves on this device and has no server behind it.
///
/// The native player stores save states, emulator settings and controller
/// mappings through [getSave] / [putSave]. Handing it this object for a
/// device game keeps all of that in `<saveDir>/local/` (see
/// [localGameSaveFilePath]) with no network call, while every other code path
/// of the player stays the one the server games use.
///
/// Anything that would need a server (catalog, ROM and BIOS download, artwork)
/// throws [UnsupportedError]: the player never calls it for a device game.
class LocalDeviceGamesApi extends GamesApi {
  LocalDeviceGamesApi(this.saveDirPath);

  /// `GameStorage.saveDir()`; files go to its `local/` folder.
  final String saveDirPath;

  File _file(String key, String kind) =>
      File(localGameSaveFilePath(saveDirPath, key, kind: kind));

  @override
  Future<List<int>?> getSave(String gameId, {String kind = 'state'}) async {
    final file = _file(gameId, kind);
    if (!await file.exists()) return null;
    return file.readAsBytes();
  }

  @override
  Future<void> putSave(
    String gameId,
    List<int> data, {
    String kind = 'state',
  }) async {
    final file = _file(gameId, kind);
    await file.parent.create(recursive: true);
    // Written aside then renamed, so a crash mid-write leaves the previous
    // save intact rather than a truncated one.
    final tmp = File('${file.path}.tmp');
    try {
      await tmp.writeAsBytes(data, flush: true);
      await tmp.rename(file.path);
    } catch (_) {
      // Appareil plein : ce morceau garderait la place qui reste.
      try {
        if (await tmp.exists()) await tmp.delete();
      } on FileSystemException {
        // L'erreur d'écriture est celle qui compte.
      }
      rethrow;
    }
  }

  /// Oublie une sauvegarde de cet appareil. Vrai s'il y en avait une.
  Future<bool> deleteSave(String gameId, {String kind = 'state'}) async {
    final file = _file(gameId, kind);
    if (!await file.exists()) return false;
    await file.delete();
    return true;
  }

  static Never _noServer() =>
      throw UnsupportedError('Device games have no server.');

  @override
  Future<List<GameLibrary>> getLibraries() async => const [];

  @override
  Future<List<GameSystem>> getSystems(String libraryId) async => const [];

  @override
  Future<List<GameSummary>> getGames(
    String libraryId, {
    String? system,
  }) async => const [];

  @override
  Future<GameDetail?> getGame(String libraryId, String gameId) async => null;

  @override
  Future<GameDetail?> setGameCoreOverride(
    String libraryId,
    String gameId, {
    String? core,
  }) async => _noServer();

  @override
  Future<GameDetail?> setGameBackendOverride(
    String libraryId,
    String gameId, {
    String? backend,
  }) async => _noServer();

  @override
  String thumbUrl({
    required String libraryId,
    required String gameId,
    String kind = 'boxart',
  }) => '';

  @override
  String playerUrl({
    required String libraryId,
    required String gameId,
    required String core,
    String? romFileName,
    String? biosId,
    String? gameName,
    bool includeSaveUrl = false,
    String? saveId,
  }) => _noServer();

  @override
  Future<void> downloadRom(
    String libraryId,
    String gameId,
    String destPath, {
    void Function(int received, int total)? onProgress,
  }) async => _noServer();

  @override
  Future<void> downloadBios(
    String libraryId,
    String biosId,
    String destPath,
  ) async => _noServer();
}
