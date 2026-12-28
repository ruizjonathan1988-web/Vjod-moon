// Un jeu qui échoue : la personne lit une phrase simple, Ma TV reçoit un
// détail sans adresse, sans chemin et sans nom de fichier.
import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/vjod/ma_tv_reports.dart';
import 'package:moonfin/playback/game_failure.dart';
import 'package:moonfin/util/games/game_keep.dart';
import 'package:moonfin/util/games/romm_service.dart';

const _adresse = 'https://serveur.exemple/jeux/Zelda.zip?cle=secret';

DioException _dio(DioExceptionType type, {int? status, Object? cause}) {
  final options = RequestOptions(path: _adresse);
  return DioException(
    requestOptions: options,
    type: type,
    error: cause,
    response: status == null
        ? null
        : Response<dynamic>(requestOptions: options, statusCode: status),
  );
}

FileSystemException _disque(int code) => FileSystemException(
  'write failed',
  '/data/jeux/Zelda.zip',
  OSError('erreur', code),
);

void main() {
  test('sauvegarde pas copiée : la phrase le dit, sans chemin pour Ma TV', () {
    const refused = GameSaveCopyException(
      FileSystemException('x', '/secret/jeu', OSError('', 13)),
    );
    expect(gameFailureMessage(refused), gameSaveNotCopiedMessage);
    expect(gameFailureSummary(refused), 'copie de sauvegarde, fichier, code 13');
    const full = GameSaveCopyException(
      FileSystemException('x', '/secret/jeu', OSError('', 28)),
    );
    expect(gameFailureMessage(full), deviceFullMessage);
  });

  test('chaque panne a sa phrase', () {
    expect(
      gameFailureMessage(_dio(DioExceptionType.receiveTimeout)),
      gameConnectionLostMessage,
    );
    expect(
      gameFailureMessage(const SocketException('coupé')),
      gameConnectionLostMessage,
    );
    expect(
      gameFailureMessage(TimeoutException('long')),
      gameConnectionLostMessage,
    );
    expect(
      gameFailureMessage(_dio(DioExceptionType.badResponse, status: 500)),
      gameServerRefusedMessage,
    );
    expect(gameFailureMessage(StateError('casse')), gameWontStartMessage);
    expect(
      gameFailureMessage(PlatformException(code: 'start_failed')),
      gameWontStartMessage,
    );
    expect(
      gameFailureMessage(PlatformException(code: 'load_failed')),
      'L\'émulateur de ce jeu ne démarre pas.',
    );
    expect(
      gameFailureMessage(PlatformException(code: 'core_missing')),
      contains('n\'est pas inclus'),
    );
    expect(
      gameFailureMessage(RommException('RomM ne répond pas.', 502)),
      'RomM ne répond pas.',
    );
  });

  test('appareil plein : on le dit, même quand l\'erreur vient de l\'envoi', () {
    expect(gameFailureMessage(_disque(28)), deviceFullMessage);
    expect(
      gameFailureMessage(_dio(DioExceptionType.unknown, cause: _disque(28))),
      deviceFullMessage,
    );
    // Un fichier refusé n'est pas un appareil plein.
    expect(gameFailureMessage(_disque(13)), gameWontStartMessage);
  });

  test('le détail pour Ma TV ne dit ni l\'adresse ni le nom du jeu', () {
    final details = {
      _dio(DioExceptionType.badResponse, status: 404): 'réseau, badResponse 404',
      _dio(DioExceptionType.connectionTimeout): 'réseau, connectionTimeout',
      _dio(DioExceptionType.unknown, cause: _disque(28)): 'fichier, code 28',
      _disque(5): 'fichier, code 5',
      SocketException('coupé', osError: const OSError('x', 104)):
          'réseau, code 104',
      PlatformException(code: 'load_failed', message: _adresse):
          'moteur, load_failed',
      RommException('RomM ne répond pas.'): 'RomM, pas de réponse',
      StateError(_adresse): 'StateError',
    };
    details.forEach((error, said) => expect(gameFailureSummary(error), said));
  });

  test('ce que dit le moteur : gardé s\'il aide, sans nom de fichier', () {
    expect(gameStopDetail(null), isNull);
    expect(gameStopDetail('  '), isNull);
    expect(gameStopDetail('Failed to restart libretro core'), isNull);
    expect(gameStopDetail(' BIOS manquant '), 'BIOS manquant');

    expect(withoutPrivateNames('BIOS manquant'), 'BIOS manquant');
    expect(
      withoutPrivateNames("rejected '/data/jeux/Zelda.zip': bad\nsuite"),
      "rejected … bad",
    );
    expect(withoutPrivateNames('Missing "Mon jeu perso" here'), 'Missing … here');
    expect(withoutPrivateNames('no scph5501.bin found'), 'no … found');
  });

  test('le même souci sur le même jeu n\'est signalé qu\'une fois', () {
    final keys = <String>[];
    final reports = <MaTvReport>[];
    final before = sendGameFailure;
    addTearDown(() => sendGameFailure = before);
    sendGameFailure = (report, key) {
      reports.add(report);
      keys.add(key);
    };
    void tell(String title) => reportGameFailure(
      'ne se lance pas',
      system: 'snes',
      engine: 'snes9x',
      title: title,
    );
    tell('Zelda');
    tell('Zelda');
    tell('Mario');
    // La clé fait le tri (voir [MaTvReports.report]) : même panne, même clé.
    expect(keys.toSet(), hasLength(2));
    expect(reports.first.kind, 'play');
    expect(reports.first.message, 'Jeu snes : ne se lance pas');
    expect(reports.first.player, 'snes9x');
    expect(reports.first.title, 'Zelda');
  });
}
