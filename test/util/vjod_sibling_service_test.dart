import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/vjod_home_server.dart';

void main() {
  group('siblingServiceAddress', () {
    test('remplace /jellyfin par le service', () {
      expect(
        siblingServiceAddress('https://ava.zen.usbx.me/jellyfin', 'seerrng'),
        'https://ava.zen.usbx.me/seerrng',
      );
      expect(
        siblingServiceAddress('https://ava.zen.usbx.me/jellyfin/', 'romm'),
        'https://ava.zen.usbx.me/romm',
      );
    });

    test('ajoute le service quand Jellyfin est à la racine', () {
      expect(
        siblingServiceAddress('https://media.exemple.fr', 'seerrng'),
        'https://media.exemple.fr/seerrng',
      );
    });

    test('garde le port', () {
      expect(
        siblingServiceAddress('http://192.168.1.5:8096', 'romm'),
        'http://192.168.1.5:8096/romm',
      );
    });

    test('rien pour une adresse inutilisable', () {
      expect(siblingServiceAddress('', 'romm'), '');
      expect(siblingServiceAddress('pas une adresse', 'romm'), '');
      expect(siblingServiceAddress('ftp://hote/jellyfin', 'romm'), '');
    });
  });
}
