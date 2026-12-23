import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/http_overrides_io.dart';
import 'package:server_core/server_core.dart';

// Un certificat fait pour ce test, signé par personne, comme celui d'un serveur
// à la maison.
const _certificate = '''
-----BEGIN CERTIFICATE-----
MIIBnTCCAUOgAwIBAgIUJYWa0FcJ4UvoN68dl2EpHddVMIUwCgYIKoZIzj0EAwIw
FTETMBEGA1UEAwwKRXNzYWkgVkpPRDAgFw0yNjEyMjMxMTEyMzdaGA8yMTI2MTEy
OTExMTIzN1owFTETMBEGA1UEAwwKRXNzYWkgVkpPRDBZMBMGByqGSM49AgEGCCqG
SM49AwEHA0IABKwS9mqvAxGGRg76Ibc3uD+BTjTzP9JZAB+neb2asVOg+0quDOLV
+dXjN8U9frL9AuQCS+MDd5uSNvCxFFs9zPyjbzBtMB0GA1UdDgQWBBSfqegjyrQ/
9dtSZ/C6EIzlCqebhDAfBgNVHSMEGDAWgBSfqegjyrQ/9dtSZ/C6EIzlCqebhDAP
BgNVHRMBAf8EBTADAQH/MBoGA1UdEQQTMBGCCWxvY2FsaG9zdIcEfwAAATAKBggq
hkjOPQQDAgNIADBFAiActUSi0QkspAQbdWn+Ys/+gsW6onT1E4NZ8PT/9wYZCAIh
ALGBqYnlPZOy69UeQn2XmlqxbidilqgDabEzyPS9YbWP
-----END CERTIFICATE-----
''';

const _privateKey = '''
-----BEGIN PRIVATE KEY-----
MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgYMHo9K7KbU4vFyDT
MkSeo2AonItyU4J/BM8RlchQldihRANCAASsEvZqrwMRhkYO+iG3N7g/gU408z/S
WQAfp3m9mrFToPtKrgzi1fnV4zfFPX6y/QLkAkvjA3ebkjbwsRRbPcz8
-----END PRIVATE KEY-----
''';

void main() {
  late HttpServer server;
  late HttpServer proxy;

  setUp(() async {
    server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      SecurityContext()
        ..useCertificateChainBytes(utf8.encode(_certificate))
        ..usePrivateKeyBytes(utf8.encode(_privateKey)),
    );
    server.listen((request) => request.response.close());
    // Mène toutes les connexions à ce serveur, quel que soit le site demandé :
    // le test essaie de vrais noms de sites sans sortir de la machine.
    proxy = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    proxy.listen((request) async {
      final client = await request.response.detachSocket();
      final target = await Socket.connect(server.address, server.port);
      unawaited(client.cast<List<int>>().pipe(target).catchError((_) {}));
      unawaited(target.cast<List<int>>().pipe(client).catchError((_) {}));
    });
    configureHttpOverrides();
  });

  tearDown(() async {
    gAllowSelfSignedCertificates = false;
    HttpOverrides.global = null;
    await proxy.close(force: true);
    await server.close(force: true);
  });

  Future<int> open(String url, {bool direct = false}) async {
    final client = HttpClient()
      ..findProxy = (_) => direct ? 'DIRECT' : 'PROXY 127.0.0.1:${proxy.port}';
    try {
      final response = await (await client.getUrl(Uri.parse(url))).close();
      await response.drain<void>();
      return response.statusCode;
    } finally {
      client.close(force: true);
    }
  }

  final refused = throwsA(isA<HandshakeException>());

  test('sans l’option, un certificat non signé est refusé partout', () async {
    await expectLater(open('https://maison.example/'), refused);
    await expectLater(open('https://api.github.com/'), refused);
    await expectLater(open('https://127.0.0.1:${server.port}/', direct: true), refused);
  });

  test('avec l’option, le serveur de la maison passe', () async {
    gAllowSelfSignedCertificates = true;
    expect(await open('https://maison.example/'), HttpStatus.ok);
    expect(await open('https://127.0.0.1:${server.port}/', direct: true), HttpStatus.ok);
    expect(await open('https://localhost:${server.port}/', direct: true), HttpStatus.ok);
  });

  test('avec l’option, les sites des programmes et des comptes restent vérifiés', () async {
    gAllowSelfSignedCertificates = true;
    for (final site in [
      'api.github.com',
      'github.com',
      'release-assets.githubusercontent.com',
      'buildbot.libretro.com',
      'www.ppsspp.org',
      'dl.dolphin-emu.org',
      'connect.emby.media',
      'api.trakt.tv',
      'api.betaseries.com',
    ]) {
      await expectLater(open('https://$site/'), refused, reason: site);
    }
  });

  test('un nom qui ressemble à ces sites n’est pas concerné', () {
    gAllowSelfSignedCertificates = true;
    expect(acceptsUntrustedCertificate('GitHub.com'), isFalse);
    expect(acceptsUntrustedCertificate('monserveur-github.com'), isTrue);
    expect(acceptsUntrustedCertificate('github.com.maison.example'), isTrue);
    expect(acceptsUntrustedCertificate('192.168.1.20'), isTrue);
    expect(acceptsUntrustedCertificate('nas.local'), isTrue);
  });
}
