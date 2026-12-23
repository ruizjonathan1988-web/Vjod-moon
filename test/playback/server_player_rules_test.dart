import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/playback/server_player_rules.dart';
import 'package:playback_core/playback_core.dart';

void main() {
  const five = Duration(minutes: 5);

  test('un saut reste entre le début et la fin, quand la fin est connue', () {
    expect(clampSeek(const Duration(seconds: -3), five), Duration.zero);
    expect(clampSeek(const Duration(minutes: 9), five), five);
    expect(
      clampSeek(const Duration(minutes: 2), five),
      const Duration(minutes: 2),
    );
  });

  test('sans durée connue, un saut en avant ne ramène pas au début', () {
    expect(clampSeek(five, Duration.zero), five);
    expect(
      clampSeek(const Duration(seconds: -3), Duration.zero),
      Duration.zero,
    );
  });

  test('chaque échec se dit en français, sans le mot technique', () {
    expect(playbackFailureMessage('mediaNotReady'), contains('jamais arrivée'));
    for (final e in [
      'Connection reset by peer',
      'SocketException',
      'TimeoutException',
      'Connection refused',
    ]) {
      expect(
        playbackFailureMessage(e),
        contains('serveur ne répond pas'),
        reason: e,
      );
    }
    for (final e in [null, '', 'Source error', 'StateError', 'DioException', 'Unsupported audio codec']) {
      expect(
        playbackFailureMessage(e),
        startsWith('Lecture impossible'),
        reason: '$e',
      );
    }
  });

  test('serveur injoignable et refus du serveur ne se confondent pas', () {
    String? said(DioExceptionType type) => playbackFailureMessage(
      playbackErrorName(
        DioException(requestOptions: RequestOptions(), type: type),
      ),
    );

    for (final type in [
      DioExceptionType.connectionError,
      DioExceptionType.connectionTimeout,
      DioExceptionType.receiveTimeout,
    ]) {
      expect(said(type), contains('ne répond pas'));
    }
    expect(said(DioExceptionType.badResponse), contains('Lecture impossible'));
  });

  test('rien n’est dit quand la personne a arrêté elle-même', () {
    expect(playbackFailureMessage('startupRecoveryAborted'), isNull);
  });

  test('un film mis en pause pendant qu’il charge n’est pas bloqué', () {
    bool waiting({
      bool starting = false,
      bool failed = false,
      bool buffering = false,
      bool paused = false,
    }) => isServerFilmWaiting(
      starting: starting,
      failed: failed,
      buffering: buffering,
      paused: paused,
    );
    expect(waiting(buffering: true), isTrue);
    expect(waiting(buffering: true, paused: true), isFalse);
    // Certains lecteurs se disent en pause tant que rien n'a démarré.
    expect(waiting(starting: true, paused: true), isTrue);
    expect(waiting(failed: true, paused: true), isTrue);
    expect(waiting(), isFalse);
  });
}
