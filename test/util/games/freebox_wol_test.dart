import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/games/freebox_wol.dart';

/// Allumer le PC de jeu par la Freebox de l'ami.
void main() {
  final version = {
    'uid': 'abc',
    'device_name': 'Freebox Server',
    'api_version': '8.0',
    'api_base_url': '/api/',
    'device_type': 'FreeboxServer1,2',
    'api_domain': 'xyz123.fbxos.fr',
    'https_available': true,
    'https_port': 34567,
  };

  group('Accès à la Freebox (/api_version)', () {
    test('adresses locale et distante', () {
      final access = FreeboxAccess.parse(version)!;
      expect(access.major, 8);
      expect(access.localBase.toString(),
          'https://mafreebox.freebox.fr/api/v8/');
      expect(access.remoteBase.toString(),
          'https://xyz123.fbxos.fr:34567/api/v8/');
      expect(access.remoteBase!.resolve('lan/wol/pub/').toString(),
          'https://xyz123.fbxos.fr:34567/api/v8/lan/wol/pub/');
    });

    test('sans accès à distance : pas d\'adresse distante', () {
      final access =
          FreeboxAccess.parse({...version, 'https_available': false})!;
      expect(access.remoteBase, isNull);
    });

    test('réponse qui n\'est pas une Freebox', () {
      expect(FreeboxAccess.parse(null), isNull);
      expect(FreeboxAccess.parse({'api_version': 'x'}), isNull);
      expect(FreeboxAccess.parse({'api_base_url': '/api/'}), isNull);
    });

    test('aller-retour', () {
      final access = FreeboxAccess.parse(version)!;
      final back = FreeboxAccess.parse(access.toJson())!;
      expect(back.remoteBase, access.remoteBase);
      expect(back.localBase, access.localBase);
    });
  });

  test('mot de passe de session = HMAC-SHA1(jeton, défi)', () {
    // Valeur de référence : HMAC-SHA1 de clé "key" sur le message
    // "The quick brown fox jumps over the lazy dog".
    expect(
      freeboxSessionPassword(
          'key', 'The quick brown fox jumps over the lazy dog'),
      'de7c9b85b8b78aa6bc8a7a36f70a90701c9db4d9',
    );
  });

  test('demande d\'association', () {
    final body = freeboxAuthorizeBody(' ');
    expect(body['app_id'], freeboxAppId);
    expect(body['device_name'], 'VJOD');
    expect(body.keys, containsAll(['app_name', 'app_version']));
  });

  test('réponses de la Freebox', () {
    final ok = FreeboxReply.parse({
      'success': true,
      'result': {'app_token': 'tok', 'track_id': 42},
    });
    expect(ok.success, isTrue);
    expect(ok.field('app_token'), 'tok');
    expect(ok.field('track_id'), '42');
    final ko = FreeboxReply.parse({
      'success': false,
      'error_code': 'insufficient_rights',
      'msg': 'Accès refusé',
    });
    expect(ko.success, isFalse);
    expect(ko.errorCode, 'insufficient_rights');
    expect(FreeboxReply.parse('n\'importe quoi').errorCode, 'bad_reply');
  });

  test('validation sur l\'écran de la Freebox', () {
    expect(parseFreeboxGrant('pending'), FreeboxGrant.pending);
    expect(parseFreeboxGrant('granted'), FreeboxGrant.granted);
    expect(parseFreeboxGrant('denied'), FreeboxGrant.denied);
    expect(parseFreeboxGrant('timeout'), FreeboxGrant.timeout);
    expect(parseFreeboxGrant(null), FreeboxGrant.unknown);
  });

  group('Appareils de la Freebox', () {
    test('adresse MAC', () {
      expect(normalizeMac('A1-B2-C3-D4-E5-F6'), 'a1:b2:c3:d4:e5:f6');
      expect(normalizeMac(' a1:b2:c3:d4:e5:f6 '), 'a1:b2:c3:d4:e5:f6');
      expect(normalizeMac('a1:b2:c3'), isNull);
      expect(normalizeMac('zz:b2:c3:d4:e5:f6'), isNull);
    });

    test('allumés d\'abord, puis par nom, sans doublon', () {
      final hosts = parseFreeboxHosts([
        {
          'primary_name': 'Téléphone',
          'reachable': true,
          'l2ident': {'id': 'AA:AA:AA:AA:AA:01', 'type': 'mac_address'},
        },
        {
          'primary_name': 'PC-MAX',
          'reachable': false,
          'l2ident': {'id': 'AA:AA:AA:AA:AA:02', 'type': 'mac_address'},
        },
        {
          'primary_name': 'PC-MAX (wifi)',
          'reachable': true,
          'l2ident': {'id': 'aa:aa:aa:aa:aa:02', 'type': 'mac_address'},
        },
        {
          'primary_name': '',
          'reachable': false,
          'l2ident': {'id': 'AA:AA:AA:AA:AA:03', 'type': 'mac_address'},
        },
        {'primary_name': 'Sans MAC'},
      ]);
      expect(hosts, const [
        FreeboxHost('PC-MAX (wifi)', 'aa:aa:aa:aa:aa:02'),
        FreeboxHost('Téléphone', 'aa:aa:aa:aa:aa:01'),
        FreeboxHost('aa:aa:aa:aa:aa:03', 'aa:aa:aa:aa:aa:03'),
      ]);
      expect(parseFreeboxHosts(null), isEmpty);
    });
  });

  test('demande de réveil', () {
    expect(freeboxWolBody('aa:aa:aa:aa:aa:02'),
        {'mac': 'aa:aa:aa:aa:aa:02', 'password': ''});
  });

  group('Lien gardé', () {
    test('prêt seulement avec la Freebox et une adresse MAC valable', () {
      final access = FreeboxAccess.parse(version)!;
      expect(const FreeboxLink().paired, isFalse);
      expect(FreeboxLink(access: access).ready, isFalse);
      expect(FreeboxLink(access: access, mac: 'AA-AA-AA-AA-AA-02').ready,
          isTrue);
    });

    test('aller-retour, sans jeton dans les préférences', () {
      final link = FreeboxLink(
        access: FreeboxAccess.parse(version),
        mac: 'aa:aa:aa:aa:aa:02',
        hostName: 'PC-MAX',
      );
      final raw = link.encode();
      expect(raw, isNot(contains('token')));
      final back = FreeboxLink.decode(raw);
      expect(back.ready, isTrue);
      expect(back.hostName, 'PC-MAX');
      expect(back.access!.remoteBase, link.access!.remoteBase);
      expect(FreeboxLink.decode('{cassé').paired, isFalse);
      expect(FreeboxLink.decode(null).paired, isFalse);
    });
  });

  test('messages d\'erreur clairs', () {
    expect(freeboxErrorText('insufficient_rights'), contains('Gestion des accès'));
    expect(freeboxErrorText('unreachable'), contains('accès à distance'));
    expect(freeboxErrorText('not_local'), contains('Wi-Fi'));
    expect(freeboxErrorText('xyz'), contains('xyz'));
  });
}
