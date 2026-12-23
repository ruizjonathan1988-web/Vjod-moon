import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/playback/phone_pad/phone_pad_hub.dart';
import 'package:moonfin/playback/phone_pad/phone_pad_server.dart';

/// « Tout le monde joue » : vrai serveur de la box, vrais téléphones simulés
/// par des WebSocket sur l'appareil même.
void main() {
  late PhonePadServer server;
  late List<(int, PhonePadState)> states;
  late List<int> menus;
  late List<List<int>> seats;
  var visits = 0;
  var busy = <int>{};

  setUp(() async {
    states = [];
    menus = [];
    seats = [];
    busy = {};
    visits = 0;
    server = PhonePadServer(
      busyPorts: () => busy,
      onState: (port, state) => states.add((port, state)),
      onMenu: menus.add,
      onSeatsChanged: seats.add,
      onVisit: () => visits++,
      key: 'secret12',
    );
    expect(
      await server.start(port: 0, address: InternetAddress.loopbackIPv4),
      isTrue,
    );
  });

  tearDown(() => server.stop());

  Uri ws(String key) =>
      Uri.parse('ws://127.0.0.1:${server.port}/ws?k=$key');

  Future<(WebSocket, StreamIterator<dynamic>)> phone() async {
    final socket = await WebSocket.connect(ws('secret12').toString());
    return (socket, StreamIterator(socket));
  }

  Future<Map<String, dynamic>> next(StreamIterator<dynamic> it) async {
    expect(await it.moveNext().timeout(const Duration(seconds: 5)), isTrue);
    return jsonDecode(it.current as String) as Map<String, dynamic>;
  }

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 150));

  test('le lien du QR code porte le code secret', () {
    final link = server.link('192.168.1.20');
    expect(link.toString(), 'http://192.168.1.20:${server.port}/?k=secret12');
  });

  test('la page manette est servie avec le bon code seulement', () async {
    final client = HttpClient();
    try {
      Future<(int, String)> get(String path) async {
        final req = await client.get('127.0.0.1', server.port, path);
        final res = await req.close();
        return (res.statusCode, await res.transform(utf8.decoder).join());
      }

      final ok = await get('/?k=secret12');
      expect(ok.$1, 200);
      expect(ok.$2, contains('Manette VJOD'));
      expect(visits, 1, reason: 'la box sait qu\'un téléphone a la page');
      final wrong = await get('/?k=faux');
      expect(wrong.$1, 403);
      expect(wrong.$2, isNot(contains('Manette VJOD')));
      expect((await get('/favicon.ico')).$1, 404);
      expect(visits, 1);
    } finally {
      client.close(force: true);
    }
  });

  test('mauvais code : la WebSocket est refusée', () async {
    await expectLater(
      WebSocket.connect(ws('faux').toString()),
      throwsA(isA<WebSocketException>()),
    );
  });

  test('un téléphone devient joueur 2 et ses boutons arrivent', () async {
    busy = {0};
    final (socket, it) = await phone();
    expect(await next(it), {'p': 2});
    socket.add('{"b":256,"x":0,"y":0}');
    socket.add('{"m":1}');
    await settle();
    expect(states, [(1, const PhonePadState(256))]);
    expect(menus, [1]);
    expect(seats.last, [1]);
    await socket.close();
  });

  test('un téléphone qui part relâche ses boutons', () async {
    final (socket, it) = await phone();
    expect(await next(it), {'p': 1});
    socket.add('{"b":1}');
    await settle();
    await socket.close();
    await settle();
    expect(states.last, (0, const PhonePadState(0)));
    expect(seats.last, isEmpty);
  });

  test('cinquième téléphone : partie complète', () async {
    final phones = <WebSocket>[];
    for (var i = 1; i <= 4; i++) {
      final (socket, it) = await phone();
      expect(await next(it), {'p': i});
      phones.add(socket);
    }
    final (extra, it) = await phone();
    expect(await next(it), {'full': 1});
    expect(server.ports, [0, 1, 2, 3]);
    await extra.close();
    for (final p in phones) {
      await p.close();
    }
  });

  test('Wi-Fi coupé : ses boutons sont relâchés, puis sa place rendue', () async {
    final quick = PhonePadServer(
      busyPorts: () => busy,
      onState: (port, state) => states.add((port, state)),
      onMenu: menus.add,
      onSeatsChanged: seats.add,
      silence: const Duration(milliseconds: 150),
      gone: const Duration(milliseconds: 900),
      key: 'secret12',
    );
    addTearDown(quick.stop);
    expect(
      await quick.start(port: 0, address: InternetAddress.loopbackIPv4),
      isTrue,
    );
    final socket = await WebSocket.connect(
      'ws://127.0.0.1:${quick.port}/ws?k=secret12',
    );
    expect(await next(StreamIterator(socket)), {'p': 1});
    socket.add('{"b":128}');
    // Plus un mot, sans rien fermer : ce que voit la box d'un Wi-Fi coupé.
    await Future<void>.delayed(const Duration(milliseconds: 450));
    expect(states, [
      (0, const PhonePadState(128)),
      (0, const PhonePadState(0)),
    ]);
    expect(quick.ports, [0], reason: 'sa place l\'attend encore');
    await Future<void>.delayed(const Duration(milliseconds: 900));
    expect(quick.ports, isEmpty);
    expect(seats.last, isEmpty);
    await socket.close();
  });

  test('un téléphone qui revient retrouve sa place', () async {
    final url = '${ws('secret12')}&id=alice';
    final first = StreamIterator(await WebSocket.connect(url));
    expect(await next(first), {'p': 1});
    final (_, other) = await phone();
    expect(await next(other), {'p': 2});

    // La box n'a pas vu tomber l'ancienne liaison.
    final again = await WebSocket.connect(url);
    expect(await next(StreamIterator(again)), {'p': 1});
    expect(await next(first), {'twice': 1});
    await settle();
    expect(server.ports, [0, 1]);
    again.add('{"b":1}');
    await settle();
    expect(states.last, (0, const PhonePadState(1)));
    await again.close();
  });

  test('une vraie manette réclame sa place : le téléphone en change', () async {
    final (socket, it) = await phone();
    expect(await next(it), {'p': 1});
    socket.add('{"b":128}');
    await settle();
    busy = {0};
    server.giveWay();
    expect(states.last, (0, const PhonePadState(0)));
    expect(await next(it), {'p': 2});
    expect(server.ports, [1]);
    expect(seats.last, [1]);
    final changes = seats.length;
    server.giveWay();
    expect(server.ports, [1], reason: 'rien à céder, personne ne bouge');
    expect(seats.length, changes);
    await socket.close();
  });

  test('arrêt : les téléphones reçoivent « terminé »', () async {
    final (_, it) = await phone();
    expect(await next(it), {'p': 1});
    await server.stop();
    expect(await next(it), {'bye': 1});
    expect(server.running, isFalse);
  });
}
