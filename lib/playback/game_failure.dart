// VJOD : un jeu qui échoue. La personne lit une phrase simple qui dit quoi
// faire ; le détail technique part à Ma TV, sans adresse ni nom de fichier.
import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../data/services/vjod/ma_tv_reports.dart';
import '../util/games/game_keep.dart';
import '../util/games/romm_service.dart';
import 'native_game_player.dart';

const String gameConnectionLostMessage =
    'Le jeu n\'est pas arrivé : la connexion a coupé. Réessaie.';
const String gameServerRefusedMessage =
    'Le serveur n\'a pas donné le jeu. Réessaie dans un moment.';
const String gameWontStartMessage = 'Ce jeu ne démarre pas. Réessaie.';
const String gameStoppedMessage = 'L\'émulateur s\'est arrêté. Relance le jeu.';

const String gameSaveNotCopiedMessage =
    'Ta sauvegarde n\'a pas pu être préparée : le jeu ne démarre pas, pour ne '
    'pas repartir de zéro. Réessaie.';

/// La sauvegarde du joueur n'a pas pu être copiée dans son dossier.
class GameSaveCopyException implements Exception {
  const GameSaveCopyException(this.cause);
  final FileSystemException cause;
}

/// Les phrases en anglais que VJOD envoie lui-même quand un moteur s'arrête
/// sans rien dire : elles n'apprennent rien à la personne.
const Set<String> _saysNothing = {
  'The emulator core stopped unexpectedly.',
  'Failed to restart libretro core',
  'The graphics context for this core could not be created.',
};

/// Ce que le moteur dit de son arrêt, quand ça peut aider (un fichier qui
/// manque), sinon null.
String? gameStopDetail(String? message) {
  final text = message?.trim() ?? '';
  return text.isEmpty || _saysNothing.contains(text) ? null : text;
}

/// La phrase à montrer quand un jeu ne se lance pas.
String gameFailureMessage(Object error) {
  switch (GameLoadError.of(error)) {
    case GameLoadError.coreMissing:
      return 'L\'émulateur de cette console n\'est pas inclus dans cette '
          'version de VJOD.';
    case GameLoadError.loadFailed:
      return 'L\'émulateur de ce jeu ne démarre pas.';
    case GameLoadError.unknown:
      break;
  }
  if (error is GameSaveCopyException) {
    return _isDiskFull(error.cause)
        ? deviceFullMessage
        : gameSaveNotCopiedMessage;
  }
  if (error is RommException) return error.message;
  if (error is DioException) {
    if (error.type == DioExceptionType.badResponse) {
      return gameServerRefusedMessage;
    }
    // Le fichier s'écrit pendant l'envoi : le disque peut être en cause.
    final cause = error.error;
    return cause is FileSystemException
        ? gameFailureMessage(cause)
        : gameConnectionLostMessage;
  }
  if (error is FileSystemException) {
    return _isDiskFull(error) ? deviceFullMessage : gameWontStartMessage;
  }
  if (error is IOException || error is TimeoutException) {
    return gameConnectionLostMessage;
  }
  return gameWontStartMessage;
}

/// ENOSPC, ou son équivalent sur Windows.
bool _isDiskFull(FileSystemException error) {
  final code = error.osError?.errorCode;
  return code == 28 || (Platform.isWindows && code == 112);
}

/// La même panne pour Ma TV : son genre et ses codes. Le texte des erreurs
/// contient souvent l'adresse du serveur ou le chemin du jeu, il reste ici.
String gameFailureSummary(Object error) {
  if (error is PlatformException) return 'moteur, ${error.code}';
  if (error is GameSaveCopyException) {
    return 'copie de sauvegarde, ${gameFailureSummary(error.cause)}';
  }
  if (error is RommException) return 'RomM, ${error.status ?? 'pas de réponse'}';
  if (error is DioException) {
    final cause = error.error;
    if (cause is FileSystemException) return gameFailureSummary(cause);
    final status = error.response?.statusCode;
    return 'réseau, ${error.type.name}${status == null ? '' : ' $status'}';
  }
  if (error is FileSystemException) {
    return 'fichier, code ${error.osError?.errorCode ?? 'inconnu'}';
  }
  if (error is SocketException) {
    return 'réseau, code ${error.osError?.errorCode ?? 'inconnu'}';
  }
  return '${error.runtimeType}';
}

/// [text] sans adresse, chemin ni nom de fichier.
String withoutPrivateNames(String text) => text
    .split('\n')
    .first
    .replaceAll(RegExp('["\u00ab\u201c].*?["\u00bb\u201d]'), '…')
    .replaceAll(RegExp(r'\S*[/\\]\S*'), '…')
    .replaceAll(RegExp(r'\S+\.\w+'), '…');

void _sendToMaTv(MaTvReport report, String key) =>
    MaTvReports.instance.report(report, key: key);

/// Remplaçable dans les tests.
@visibleForTesting
void Function(MaTvReport report, String key) sendGameFailure = _sendToMaTv;

/// Signale une panne de jeu à Ma TV. [title] : seulement celui d'un jeu du
/// serveur ; sur l'appareil, c'est le nom du fichier de la personne.
void reportGameFailure(
  String what, {
  required String system,
  String engine = '',
  String title = '',
}) {
  // Le même souci sur le même jeu : une fois par tranche de six heures, comme
  // les pannes de lecture (voir playback_trouble.dart).
  final slot =
      DateTime.now().millisecondsSinceEpoch ~/
      const Duration(hours: 6).inMilliseconds;
  sendGameFailure(
    MaTvReport(
      kind: 'play',
      message: 'Jeu $system : $what',
      where: 'jeu',
      title: title,
      player: engine,
    ),
    'play|jeu|$system|$title|$what|$slot',
  );
}
