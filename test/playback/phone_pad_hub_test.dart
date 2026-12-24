import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:moonfin/playback/phone_pad/phone_pad_hub.dart';
import 'package:moonfin/playback/phone_pad/phone_pad_page.dart';
import 'package:moonfin/ui/screens/playback/phone_pad_card.dart';

/// « Tout le monde joue » : les téléphones servent de manettes.
void main() {
  group('messages du téléphone', () {
    test('état des boutons et du joystick', () {
      expect(
        decodePhonePadMessage('{"b":257,"x":100,"y":-200}'),
        const PhonePadState(257, lx: 100, ly: -200),
      );
    });

    test('bouton pause', () {
      expect(decodePhonePadMessage('{"m":1}'), isA<PhonePadMenu>());
    });

    test('boutons hors manette filtrés et joystick borné', () {
      expect(
        decodePhonePadMessage('{"b":${0xFFFFFF},"x":99999,"y":-99999}'),
        const PhonePadState(phonePadAllowedMask, lx: 32767, ly: -32767),
      );
    });

    test('message illisible ignoré', () {
      expect(decodePhonePadMessage('n importe quoi'), isNull);
      expect(decodePhonePadMessage('[1,2]'), isNull);
      expect(decodePhonePadMessage('{"b":"1"}'), isNull);
      expect(decodePhonePadMessage('{"b":1,"z":"${'a' * 300}"}'), isNull);
    });

    test('accueil : place du joueur ou partie complète', () {
      expect(encodePhonePadWelcome(1), '{"p":2}');
      expect(encodePhonePadWelcome(null), '{"full":1}');
    });
  });

  group('places des joueurs', () {
    test('sans manette sur la box, le premier téléphone est joueur 1', () {
      final seats = PhonePadSeats();
      expect(seats.join(1, {}), 0);
      expect(seats.join(2, {}), 1);
    });

    test('les vraies manettes gardent leur place', () {
      final seats = PhonePadSeats();
      expect(seats.join(1, {0, 2}), 1);
      expect(seats.join(2, {0, 2}), 3);
      expect(seats.join(3, {0, 2}), isNull);
    });

    test('un téléphone qui part libère sa place', () {
      final seats = PhonePadSeats();
      seats.join(1, {0});
      seats.join(2, {0});
      expect(seats.leave(1), 1);
      expect(seats.join(3, {0}), 1);
      expect(seats.ports, [1, 2]);
    });

    test('un même téléphone ne prend pas deux places', () {
      final seats = PhonePadSeats();
      expect(seats.join(1, {}), 0);
      expect(seats.join(1, {}), 0);
      expect(seats.ports, [0]);
    });

    test('celui qui revient retrouve sa place, si personne ne l\'a prise', () {
      final seats = PhonePadSeats();
      seats.join(1, {});
      seats.join(2, {});
      seats.leave(1);
      seats.leave(2);
      expect(seats.join(2, {}), 1);
      expect(seats.join(3, {}), 0);
      expect(seats.join(1, {}), 2);
    });

    test('quatre places au maximum', () {
      final seats = PhonePadSeats();
      for (var i = 0; i < phonePadMaxPorts; i++) {
        expect(seats.join(i, {}), i);
      }
      expect(seats.join(99, {}), isNull);
    });
  });

  group('vers le moteur', () {
    test('le joystick appuie sur la croix à mi-course', () {
      final r = phonePadEngineInput(
        const PhonePadState(1, lx: -20000, ly: 30000),
        analog: false,
      );
      expect(r.mask, 1 | (1 << 5) | (1 << 6));
      expect((r.lx, r.ly), (0, 0));
    });

    test('petit mouvement : pas de croix', () {
      final r = phonePadEngineInput(
        const PhonePadState(0, lx: 8000, ly: -8000),
        analog: false,
      );
      expect(r.mask, 0);
    });

    test('jeu à joystick : analogique en plus de la croix', () {
      final r = phonePadEngineInput(
        const PhonePadState(0, lx: 32767, ly: -100),
        analog: true,
      );
      expect(r.mask, 1 << 7);
      expect((r.lx, r.ly), (32767, -100));
    });

    test('menu pause piloté par les boutons enfoncés', () {
      expect(phonePadMenuActions(0, 1 << 5), ['down']);
      expect(phonePadMenuActions(1 << 5, 1 << 5), isEmpty);
      expect(phonePadMenuActions(0, 1), ['confirm']);
      expect(phonePadMenuActions(0, 1 << 8), ['cancel']);
      expect(phonePadMenuActions(1 << 8, 0), isEmpty);
    });
  });

  group('adresse de la box', () {
    test('Wi-Fi avant le reste, tunnels en dernier', () {
      expect(
        pickPhonePadAddress([
          (name: 'tun0', address: '10.8.0.2'),
          (name: 'eth0', address: '192.168.1.20'),
          (name: 'wlan0', address: '192.168.1.21'),
        ]),
        '192.168.1.21',
      );
    });

    test('adresses publiques et de Tailscale ignorées', () {
      expect(
        pickPhonePadAddress([
          (name: 'tailscale0', address: '100.64.1.2'),
          (name: 'rmnet0', address: '82.10.1.2'),
        ]),
        isNull,
      );
      expect(
        pickPhonePadAddress([(name: 'eth0', address: '172.20.0.5')]),
        '172.20.0.5',
      );
    });
  });

  test('code secret : 8 lettres sans ambiguïté', () {
    final key = newPhonePadKey(Random(1));
    expect(key, hasLength(8));
    expect(RegExp(r'^[a-hjkmnp-z2-9]+$').hasMatch(key), isTrue);
    expect(newPhonePadKey(Random(2)), isNot(key));
  });

  test('la page manette envoie le bon format et parle français', () {
    expect(phonePadPageHtml, contains('/ws?k='));
    expect(phonePadPageHtml, contains('&id='));
    expect(phonePadPageHtml, contains('{b:mask,x:sx,y:sy}'));
    expect(phonePadPageHtml, contains('{"m":1}'));
    expect(phonePadPageHtml, contains('Joueur '));
    expect(phonePadPageHtml, contains('lang="fr"'));
    // Aucun fichier externe : la page marche sans Internet.
    expect(phonePadPageHtml, isNot(contains('https://')));
  });

  group('carte QR code', () {
    test('titre selon les téléphones', () {
      expect(phonePadCardTitle([]), 'Scanne avec un téléphone pour jouer');
      expect(phonePadCardTitle([1]), '1 téléphone connecté');
      expect(phonePadCardTitle([1, 2]), '2 téléphones connectés');
    });

    test('adresse à taper, sans le code secret', () {
      expect(
        phonePadCardAddress('http://192.168.1.20:55437/?k=secret12'),
        'Adresse : 192.168.1.20:55437',
      );
      expect(phonePadCardAddress('pas une adresse'), '');
    });

    testWidgets('montre le QR code et les joueurs', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: PhonePadCard(link: 'http://192.168.1.2:55437/?k=abc', ports: [1, 2]),
          ),
        ),
      );
      expect(find.byType(QrImageView), findsOneWidget);
      expect(find.text('Joueur 2'), findsOneWidget);
      expect(find.text('Joueur 3'), findsOneWidget);
    });

    testWidgets('message à la place du QR code sans Wi-Fi', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: PhonePadCard(link: null, ports: [], error: 'Pas de Wi-Fi'),
          ),
        ),
      );
      expect(find.byType(QrImageView), findsNothing);
      expect(find.text('Pas de Wi-Fi'), findsOneWidget);
    });
  });
}
