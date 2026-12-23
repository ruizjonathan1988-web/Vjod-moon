// VJOD's own bits of logging: where an error used to be dropped without a
// word, it now lands in the diagnostic log (when logging is on), so a crash
// on a device can be explained; and the IPTV secrets are kept out of it.
import 'dart:async';
import 'dart:io' show IOException;

import 'package:dio/dio.dart' show DioException, DioExceptionType;
import 'package:flutter/foundation.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' show ClientException;

import '../data/services/log_service.dart';

/// Notes an error VJOD recovers from, with where it happened.
void vjodLogError(String where, Object error) {
  debugPrint(redactIptvSecrets('[VJOD] $where: $error'));
  final getIt = GetIt.instance;
  if (!getIt.isRegistered<LogService>()) return;
  getIt<LogService>().log(
    LogCategory.general,
    '[VJOD] $where',
    level: LogLevel.warning,
    error: error,
  );
}

/// Pourquoi une demande au serveur a échoué, en mots simples pour l'écran.
/// Le détail technique va dans le journal ([vjodLogError]).
String vjodErrorText(Object error) => switch (error) {
  DioException(:final type) => switch (type) {
    DioExceptionType.connectionTimeout ||
    DioExceptionType.sendTimeout ||
    DioExceptionType.receiveTimeout => 'pas de réponse à temps',
    DioExceptionType.badResponse => 'réponse inattendue du serveur',
    _ => 'connexion impossible',
  },
  TimeoutException() => 'pas de réponse à temps',
  ClientException() || IOException() => 'connexion impossible',
  FormatException() => 'réponse illisible',
  _ => 'erreur inattendue',
};

// The Ma TV key travels as `k=` (or `key=`), the provider's account as
// `username=`/`password=` in its API and in the path of every stream
// (`/movie/<user>/<password>/<id>.mkv`, the same under /series, /live and
// /timeshift, and Ma TV's own `/tv/xc/movie/vjod/<key>/`). Jellyfin's own
// addresses carry the person's token as `api_key=` or `ApiKey=`. The services
// Ma TV relays have its key in the path: `/tv/api/svc/<key>/<service>`.
final _iptvQuery = RegExp(
  r'([?&;](?:k|key|api_?key|access_?token|token|username|user|password|pass|pwd)=)[^&\s"\x27<>]+',
  caseSensitive: false,
);
final _iptvPath = RegExp(
  r'/(movie|series|live|timeshift)/[^/\s"\x27<>]+/[^/\s"\x27<>]+/',
  caseSensitive: false,
);
final _relayPath = RegExp(r'(/tv/api/svc/)[^/?#\s"\x27<>]+');

/// [text] with the IPTV key, account and password replaced.
String redactIptvSecrets(String text) {
  if (!text.contains('=') && !text.contains('/')) return text;
  return text
      .replaceAllMapped(_iptvQuery, (m) => '${m.group(1)}[REDACTED]')
      .replaceAllMapped(_iptvPath, (m) => '/${m.group(1)}/[REDACTED]/[REDACTED]/')
      .replaceAllMapped(_relayPath, (m) => '${m.group(1)}[REDACTED]');
}
