// Le téléchargement d'une mise à jour de VJOD, et ce qu'on dit quand il cale
// ou quand Android refuse l'installation.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// Ce que l'Android de l'appareil a répondu à la place d'installer.
class ApkInstallRefused implements Exception {
  const ApkInstallRefused(this.status, this.message);

  /// `PackageInstaller.STATUS_…`
  final int status;
  final String message;

  /// La personne a dit non elle-même : rien à signaler.
  bool get byUser => status == 3;

  @override
  String toString() => 'Installation refusée par Android ($status) : $message';
}

/// Un téléchargement qu'on peut arrêter, et qui s'arrête seul quand plus rien
/// n'arrive : la connexion d'un `HttpClient` attend sinon sans fin.
class UpdateDownload {
  UpdateDownload({this.stall = const Duration(seconds: 30)});

  /// Le silence au-delà duquel on abandonne.
  final Duration stall;

  final HttpClient _client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  bool _cancelled = false;
  bool get cancelled => _cancelled;

  void cancel() {
    _cancelled = true;
    _client.close(force: true);
  }

  /// Écrit [url] dans [file]. En cas d'échec, le fichier entamé est effacé :
  /// il prendrait la place qui manque peut-être déjà.
  Future<void> run(Uri url, File file, {void Function(double progress)? onProgress}) async {
    try {
      if (await file.exists()) await file.delete();
      final request = await _client.getUrl(url).timeout(stall);
      final response = await request.close().timeout(stall);
      if (response.statusCode != 200) {
        throw HttpException('réponse ${response.statusCode}', uri: url);
      }
      final total = response.contentLength;
      var received = 0;
      final sink = file.openWrite();
      try {
        await sink.addStream(response.timeout(stall).map((chunk) {
          received += chunk.length;
          if (total > 0) onProgress?.call(received / total);
          return chunk;
        }));
        await sink.close();
      } catch (_) {
        // Le fichier est déjà refermé : l'erreur à dire est la première.
        unawaited(sink.close().catchError((Object _) {}));
        rethrow;
      }
    } catch (_) {
      await deleteQuietly(file);
      rethrow;
    } finally {
      _client.close(force: true);
    }
  }
}

Future<void> deleteQuietly(File file) async {
  try {
    if (await file.exists()) await file.delete();
  } catch (e) {
    debugPrint('[Mise à jour] ${file.path} non effacé : $e');
  }
}

const _noRoom =
    'Plus assez de place sur cet appareil pour la mise à jour. '
    'Libérez environ 300 Mo (applis inutilisées, vidéos), puis recommencez.';

/// Pourquoi Android n'a pas installé la mise à jour, et quoi faire.
String installFailureText(int status, String message) {
  final m = message.toUpperCase();
  if (status == 6 || m.contains('INSUFFICIENT_STORAGE') || m.contains('ENOSPC')) return _noRoom;
  if (m.contains('DOWNGRADE')) {
    return 'La version installée est plus récente que celle-ci : Android refuse de revenir en arrière.';
  }
  return switch (status) {
    2 => 'Android a bloqué l’installation. Autorisez VJOD à installer des applis '
        'inconnues dans les réglages, puis recommencez.',
    3 => 'Installation annulée. VJOD la reproposera plus tard.',
    5 => 'Android refuse cette mise à jour : elle n’est pas signée comme la version '
        'installée. Il faut désinstaller VJOD, puis le réinstaller.',
    7 => 'Cette version de VJOD ne convient pas à cet appareil.',
    _ => 'Android a refusé l’installation${message.isEmpty ? '' : ' ($message)'}. Réessayez plus tard.',
  };
}

/// La phrase à montrer pour [error], ou null pour l'échec ordinaire du
/// téléchargement.
String? updateFailureText(Object error) => switch (error) {
  ApkInstallRefused(:final status, :final message) => installFailureText(status, message),
  // 28 : « No space left on device ».
  FileSystemException(osError: OSError(errorCode: 28)) => _noRoom,
  TimeoutException() => 'Le téléchargement n’avance plus : la connexion a calé. Réessayez plus tard.',
  _ => null,
};
