// Une mise à jour ne reste plus figée quand le réseau cale, et un refus
// d'Android dit pourquoi.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/update_install.dart';

void main() {
  late HttpServer server;
  late Directory dir;
  late File file;
  late void Function(HttpResponse) answer;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('maj');
    file = File('${dir.path}/vjod_update.apk');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) => answer(r.response));
  });
  tearDown(() async {
    await server.close(force: true);
    await dir.delete(recursive: true);
  });

  Uri url() => Uri.parse('http://127.0.0.1:${server.port}/vjod.apk');
  void stall(HttpResponse r) {
    r
      ..contentLength = 100
      ..bufferOutput = false
      ..add(List.filled(10, 1));
  }

  test('le fichier arrive en entier, avec son avancement', () async {
    answer = (r) => r
      ..contentLength = 100
      ..add(List.filled(100, 7))
      ..close();
    final seen = <double>[];
    await UpdateDownload().run(url(), file, onProgress: seen.add);
    expect(await file.length(), 100);
    expect(seen.last, 1);
  });

  test('le réseau cale : abandon au bout du délai, rien ne reste sur l’appareil', () async {
    answer = stall;
    await expectLater(
      UpdateDownload(stall: const Duration(milliseconds: 300)).run(url(), file),
      throwsA(isA<TimeoutException>()),
    );
    expect(await file.exists(), isFalse);
  });

  test('« Plus tard » arrête le téléchargement tout de suite', () async {
    answer = stall;
    final download = UpdateDownload();
    final run = download.run(url(), file, onProgress: (_) => download.cancel());
    await expectLater(run.timeout(const Duration(seconds: 5)), throwsA(isNot(isA<TimeoutException>())));
    expect(await file.exists(), isFalse);
  });

  test('chaque refus d’Android a sa phrase', () {
    expect(installFailureText(6, 'INSTALL_FAILED_INSUFFICIENT_STORAGE'), contains('place'));
    expect(installFailureText(1, 'write failed: ENOSPC (No space left on device)'), contains('place'));
    expect(installFailureText(4, 'INSTALL_FAILED_VERSION_DOWNGRADE'), contains('plus récente'));
    expect(installFailureText(5, 'INSTALL_FAILED_UPDATE_INCOMPATIBLE'), contains('signée'));
    expect(installFailureText(2, ''), contains('bloqué'));
    expect(installFailureText(3, ''), contains('annulée'));
    expect(installFailureText(7, ''), contains('ne convient pas'));
    expect(installFailureText(1, 'motif'), contains('motif'));
    expect(updateFailureText(const FileSystemException('', '', OSError('', 28))), contains('place'));
    expect(updateFailureText(TimeoutException('')), contains('calé'));
    expect(updateFailureText(const HttpException('')), isNull);
  });
}
