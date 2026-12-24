// VJOD 5.57 : le jeu à deux passe par Ma TV (3.127), sans Tailscale. Le pont
// de chaque appareil relie le moteur de jeu à deux (TCP local) à Ma TV
// (WebSocket, ou requêtes ordinaires si le serveur web ne la laisse pas
// passer).
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/vjod/tv_sources.dart';
import 'package:moonfin/playback/game_netplay.dart';
import 'package:moonfin/playback/game_netplay_relay.dart';
import 'package:moonfin/ui/navigation/destinations.dart';

/// Un Ma TV de test : il relie l'hôte (h) et l'invité (i) d'une partie.
class _FakeRelay {
  _FakeRelay({this.webSocket = true});

  final bool webSocket;
  late HttpServer server;
  final Map<String, WebSocket> _ws = {};
  final Map<String, BytesBuilder> _box = {'h': BytesBuilder(), 'i': BytesBuilder()};
  final Map<String, List<String>> _events = {'h': [], 'i': []};
  final Set<String> _present = {};

  TvSourcesServer get tv =>
      TvSourcesServer(url: 'http://127.0.0.1:${server.port}', key: 'cle');

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(_handle);
  }

  String _other(String role) => role == 'h' ? 'i' : 'h';

  void _arrive(String role) {
    _present.add(role);
    if (_present.contains(_other(role))) _tell(_other(role), 'ami');
  }

  void _tell(String role, String event) {
    final ws = _ws[role];
    if (ws != null) {
      ws.add(event);
    } else {
      _events[role]!.add(event);
    }
  }

  void _give(String from, List<int> data) {
    final to = _other(from);
    final ws = _ws[to];
    if (ws != null) {
      ws.add(Uint8List.fromList(data));
    } else {
      _box[to]!.add(data);
    }
  }

  void _leave(String role) {
    if (!_present.remove(role)) return;
    _tell(_other(role), 'parti');
  }

  Future<void> _handle(HttpRequest req) async {
    final q = req.uri.queryParameters;
    final role = q['role'] ?? '';
    expect(q['k'], 'cle');
    expect(q['code'], '4827');
    switch (req.uri.path) {
      case '/tv/api/jeu2/ws':
        if (!webSocket || !WebSocketTransformer.isUpgradeRequest(req)) {
          req.response.statusCode = 426;
          await req.response.close();
          return;
        }
        final ws = await WebSocketTransformer.upgrade(req);
        _ws[role] = ws;
        _arrive(role);
        ws.listen(
          (m) {
            if (m is List<int>) _give(role, m);
          },
          onDone: () {
            _ws.remove(role);
            _leave(role);
          },
        );
      case '/tv/api/jeu2/envoi':
        if (!_present.contains(role)) _arrive(role);
        final body = await req.fold<BytesBuilder>(BytesBuilder(), (b, c) => b..add(c));
        _give(role, body.takeBytes());
        await req.response.close();
      case '/tv/api/jeu2/recoit':
        for (var i = 0; i < 20; i++) {
          if (_box[role]!.isNotEmpty || _events[role]!.isNotEmpty) break;
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
        req.response.headers.set('X-Jeu2', _events[role]!.join(','));
        _events[role]!.clear();
        req.response.add(_box[role]!.takeBytes());
        await req.response.close();
      case '/tv/api/jeu2/quitter':
        _leave(role);
        await req.response.close();
      default:
        req.response.statusCode = 404;
        await req.response.close();
    }
  }

  Future<void> stop() => server.close(force: true);
}

/// Un Ma TV d'aujourd'hui, sans WebSocket : les paquets sont numérotés. La
/// première réponse de chaque paquet se perd en route.
class _RelayAvecPertes extends _FakeRelay {
  _RelayAvecPertes() : super(webSocket: false);

  final Map<String, ({int n, List<int> octets, String ami})> _rendu = {};
  final Map<String, int> _recu = {};
  final Set<String> _perdus = {};
  int pertes = 0;

  /// Vrai la première fois : la connexion est coupée sans réponse.
  Future<bool> _perd(HttpRequest req, String quoi) async {
    if (!_perdus.add(quoi)) return false;
    pertes++;
    (await req.response.detachSocket(writeHeaders: false)).destroy();
    return true;
  }

  @override
  Future<void> _handle(HttpRequest req) async {
    final q = req.uri.queryParameters;
    final role = q['role'] ?? '';
    final n = int.tryParse(q['n'] ?? '');
    if (req.uri.path == '/tv/api/jeu2/envoi') {
      if (!_present.contains(role)) _arrive(role);
      final body = await req.fold<BytesBuilder>(BytesBuilder(), (b, c) => b..add(c));
      if (n! > (_recu[role] ?? 0)) {
        _recu[role] = n;
        _give(role, body.takeBytes());
        if (await _perd(req, 'envoi $role $n')) return;
      }
      req.response.write('{"ok":true,"n":1}');
      await req.response.close();
      return;
    }
    if (req.uri.path == '/tv/api/jeu2/recoit') {
      if ((_rendu[role]?.n ?? 0) <= n!) {
        for (var i = 0; i < 20; i++) {
          if (_box[role]!.isNotEmpty || _events[role]!.isNotEmpty) break;
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
        if (_box[role]!.isNotEmpty || _events[role]!.isNotEmpty) {
          _rendu[role] = (
            n: n + 1,
            octets: _box[role]!.takeBytes(),
            ami: _events[role]!.join(','),
          );
          _events[role]!.clear();
        }
      }
      final paquet = _rendu[role];
      final neuf = paquet != null && paquet.n > n;
      if (neuf && await _perd(req, 'recoit $role ${paquet.n}')) return;
      req.response.headers.set('X-Jeu2-N', '${neuf ? paquet.n : n}');
      req.response.headers.set('X-Jeu2', neuf ? paquet.ami : '');
      if (neuf) req.response.add(paquet.octets);
      await req.response.close();
      return;
    }
    return super._handle(req);
  }
}

/// Les deux moteurs : celui de l'hôte écoute, celui de l'invité se connecte
/// au pont ; ce qui part d'un côté doit arriver de l'autre.
Future<void> _playBothWays(_FakeRelay relay) async {
  final engine = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final hostSide = Completer<Socket>();
  engine.listen(hostSide.complete);
  final host = await NetplayRelayBridge.host(relay.tv, '4827', enginePort: engine.port);
  expect(host, isNotNull);
  final guest = await NetplayRelayBridge.join(relay.tv, '4827');
  expect(guest, isNotNull);
  final guestEngine = await Socket.connect(InternetAddress.loopbackIPv4, guest!.localPort);
  final hostEngine = await hostSide.future.timeout(const Duration(seconds: 5));

  final atHost = StreamIterator(hostEngine);
  final atGuest = StreamIterator(guestEngine);
  guestEngine.add('HELLO VJNP'.codeUnits);
  await guestEngine.flush();
  expect(await atHost.moveNext().timeout(const Duration(seconds: 5)), isTrue);
  expect(String.fromCharCodes(atHost.current), 'HELLO VJNP');
  hostEngine.add('WELCOME'.codeUnits);
  await hostEngine.flush();
  expect(await atGuest.moveNext().timeout(const Duration(seconds: 5)), isTrue);
  expect(String.fromCharCodes(atGuest.current), 'WELCOME');

  // L'invité s'en va : le moteur de l'hôte voit la liaison se fermer.
  await guest.close();
  final more = await atHost.moveNext().timeout(const Duration(seconds: 5));
  expect(more, isFalse);
  await host!.close();
  await engine.close();
  guestEngine.destroy();
}

void main() {
  group('réglages de la partie par Ma TV', () {
    test('créer et rejoindre passent par l\'adresse de l\'écran de jeu', () {
      const host = NetplaySetup.hostViaMaTv();
      expect(NetplaySetup.fromQuery(host.toQuery()), host);
      expect(host.delay, netplayRelayDelay);
      const join = NetplaySetup.joinViaMaTv('4827');
      expect(join.toQuery(), {'np': 'join', 'npCode': '4827'});
      expect(NetplaySetup.fromQuery(join.toQuery()), join);
      final local = join.localJoin(40123);
      expect(local.address, '127.0.0.1');
      expect(local.port, 40123);
      expect(local.viaMaTv, isFalse);
    });

    test('rejoindre ouvre le même jeu que l\'hôte, sans « recommencer »', () {
      final hostRoute = Destinations.gamePlayerOf(
        'lib1',
        'jeu 7',
        core: 'snes',
        name: 'Street Fighter II',
        startFresh: true,
        netplay: const NetplaySetup.hostViaMaTv().toQuery(),
      );
      final route = netplayJoinRoute(hostRoute, '4827');
      final uri = Uri.parse(route);
      expect(uri.path, '/game-player/lib1/jeu%207');
      expect(uri.queryParameters['core'], 'snes');
      expect(uri.queryParameters['np'], 'join');
      expect(uri.queryParameters['npCode'], '4827');
      expect(uri.queryParameters.containsKey('fresh'), isFalse);
      expect(uri.queryParameters.containsKey('npVia'), isFalse);
      expect(NetplaySetup.fromQuery(uri.queryParameters), const NetplaySetup.joinViaMaTv('4827'));
      // Un jeu de l'appareil de l'hôte : rien à ouvrir chez l'ami.
      expect(netplayJoinRoute('', '4827'), '');
      expect(netplayJoinRoute('/local-game-player/x', '4827'), '');
    });

    test('code de partie et adresse de la WebSocket', () {
      expect(isNetplayRoomCode('4827'), isTrue);
      expect(isNetplayRoomCode('482'), isFalse);
      expect(isNetplayRoomCode('100.64.1.2'), isFalse);
      const tv = TvSourcesServer(url: 'https://maison.exemple/iptv-checker', key: 'a b');
      final uri = netplayRelaySocketUri(tv, '4827', 'h');
      expect(uri.scheme, 'wss');
      expect(uri.path, '/iptv-checker/tv/api/jeu2/ws');
      expect(uri.queryParameters, {'code': '4827', 'role': 'h', 'k': 'a b'});
    });

    test('partie lue dans la liste de Ma TV', () {
      final room = NetplayRoom.fromJson({
        'code': '0042',
        'titre': 'Mario Kart 64',
        'systeme': 'n64',
        'route': '/game-player/a/b?core=n64',
        'qui': 'ava88',
        'depuis': 12,
      })!;
      expect(room.code, '0042');
      expect(room.who, 'ava88');
      expect(NetplayRoom.fromJson({'code': 'abcd'}), isNull);
    });

    test('le badge donne le code de la partie à l\'hôte', () {
      const waiting = NetplayStatus(
        active: true,
        phase: NetplayPhase.waiting,
        end: NetplayEnd.none,
        isHost: true,
        delay: 4,
        pingMs: -1,
        resyncs: 0,
        waitingMs: 0,
        frame: 0,
      );
      expect(netplayLabel(waiting, roomCode: '4827'), contains('4827'));
      expect(netplayLabel(waiting, roomCode: '4827'), isNot(contains('Tailscale')));
      // Entre deux salons, pas de code, mais toujours pas de Tailscale.
      expect(netplayLabel(waiting, viaMaTv: true), contains('se rouvre'));
    });
  });

  group('pont entre le moteur et Ma TV', () {
    test('par WebSocket', () async {
      final relay = _FakeRelay();
      await relay.start();
      try {
        await _playBothWays(relay);
      } finally {
        await relay.stop();
      }
    });

    test('sans WebSocket, des réponses se perdent : la partie continue, rien '
        'en moins ni en double', () async {
      final relay = _RelayAvecPertes();
      await relay.start();
      try {
        await _playBothWays(relay);
        // HELLO et WELCOME, chacun à l'aller et au retour.
        expect(relay.pertes, greaterThanOrEqualTo(4));
      } finally {
        await relay.stop();
      }
    });

    // Le Ma TV de ce test ignore les numéros, comme les plus anciens.
    test('sans WebSocket : requêtes ordinaires', () async {
      final relay = _FakeRelay(webSocket: false);
      await relay.start();
      try {
        await _playBothWays(relay);
      } finally {
        await relay.stop();
      }
    });
  });

  group('à plusieurs par Ma TV : un salon par invité', () {
    test('un salon de plus à chaque ami, jusqu\'à trois', () async {
      var next = 1000;
      final bridges = <String, _FakeBridge>{};
      final codes = <String?>[];
      final host = NetplayRelayHost(
        openRoom: () async => NetplayRoom(code: '${next++}'),
        openBridge: (code, {required onFriend, required onClosed}) async {
          final b = _FakeBridge(onFriend, onClosed);
          bridges[code] = b;
          return b;
        },
        onCode: codes.add,
        retryDelay: Duration.zero,
      );
      expect(await host.start(), isTrue);
      expect(host.code, '1000');
      bridges['1000']!.friendArrives();
      await pumpEventQueue();
      expect(host.guests, 1);
      expect(host.code, '1001');
      bridges['1001']!.friendArrives();
      await pumpEventQueue();
      bridges['1002']!.friendArrives();
      await pumpEventQueue();
      expect(host.guests, 3);
      expect(host.code, isNull, reason: 'quatre joueurs : plus de salon');
      expect(bridges.length, 3);
      // Un ami s'en va : sa place se rouvre avec un nouveau code.
      await bridges['1001']!.close();
      await pumpEventQueue();
      expect(host.guests, 2);
      expect(host.code, '1003');
      await host.close();
      expect(host.code, isNull);
      expect(bridges.values.every((b) => b.closed), isTrue);
      expect(codes, ['1000', null, '1001', null, '1002', null, '1003', null]);
    });

    test('la partie finit au départ d\'un ami : aucun nouveau salon', () async {
      var rooms = 0;
      final bridges = <_FakeBridge>[];
      final host = NetplayRelayHost(
        openRoom: () async => NetplayRoom(code: '${1000 + rooms++}'),
        openBridge: (code, {required onFriend, required onClosed}) async {
          final b = _FakeBridge(onFriend, onClosed);
          bridges.add(b);
          return b;
        },
        maxGuests: 1,
        retryDelay: Duration.zero,
      );
      expect(await host.start(), isTrue);
      bridges.single.friendArrives();
      await pumpEventQueue();
      expect(rooms, 1);
      // Le moteur s'arrête avec son dernier invité : l'écran ferme tout.
      await bridges.single.close();
      await host.close();
      await pumpEventQueue();
      expect(rooms, 1);
      expect(host.code, isNull);
    });

    test('fermée pendant l\'ouverture d\'un salon : il est rendu à Ma TV', () async {
      final room = Completer<NetplayRoom?>();
      final bridges = <_FakeBridge>[];
      final codes = <String?>[];
      final host = NetplayRelayHost(
        openRoom: () => room.future,
        openBridge: (code, {required onFriend, required onClosed}) async {
          final b = _FakeBridge(onFriend, onClosed);
          bridges.add(b);
          return b;
        },
        onCode: codes.add,
        retryDelay: Duration.zero,
      );
      final started = host.start();
      await host.close();
      room.complete(const NetplayRoom(code: '1000'));
      expect(await started, isFalse);
      await pumpEventQueue();
      expect(bridges.single.closed, isTrue);
      expect(codes, isEmpty, reason: 'le code n\'a jamais été montré');
    });

    test('Ma TV redémarre pendant l\'attente : la partie se rouvre', () async {
      var asked = 0;
      final bridges = <_FakeBridge>[];
      final host = NetplayRelayHost(
        // Elle a répondu la première fois, puis se tait deux fois.
        openRoom: () async {
          asked++;
          if (asked == 2 || asked == 3) return null;
          return NetplayRoom(code: '${1000 + asked}');
        },
        openBridge: (code, {required onFriend, required onClosed}) async {
          final b = _FakeBridge(onFriend, onClosed);
          bridges.add(b);
          return b;
        },
        retryDelay: Duration.zero,
      );
      expect(await host.start(), isTrue);
      expect(host.code, '1001');
      await bridges.single.close();
      expect(host.code, isNull);
      await pumpEventQueue();
      expect(asked, 4);
      expect(host.code, '1004');
      await host.close();
    });

    test('Ma TV muette : pas de partie', () async {
      final host = NetplayRelayHost(
        openRoom: () async => null,
        openBridge: (code, {required onFriend, required onClosed}) async =>
            null,
      );
      expect(await host.start(), isFalse);
      expect(host.code, isNull);
    });
  });
}

class _FakeBridge implements NetplayClosable {
  _FakeBridge(this._onFriend, this._onClosed);

  final void Function() _onFriend;
  final void Function() _onClosed;
  bool closed = false;

  void friendArrives() => _onFriend();

  @override
  Future<void> close() async {
    if (closed) return;
    closed = true;
    _onClosed();
  }
}
