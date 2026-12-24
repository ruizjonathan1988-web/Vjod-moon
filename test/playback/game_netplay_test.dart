import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/playback/game_netplay.dart';
import 'package:moonfin/playback/game_netplay_relay.dart';
import 'package:moonfin/ui/navigation/destinations.dart';
import 'package:moonfin/ui/screens/games/netplay_sheet.dart';

/// Ma TV : ce que rend la liste des parties, demande après demande.
class _Rooms extends NetplayRelayApi {
  _Rooms(this.answers);

  final List<List<NetplayRoom>> answers;
  int asked = 0;

  @override
  Future<List<NetplayRoom>?> list() async => answers[asked++];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Consoles où jouer à deux', () {
    test('les consoles de salon et l\'arcade, sur Android', () {
      for (final system in ['nes', 'snes', 'segaMD', 'psx', 'n64', 'arcade']) {
        expect(netplaySupportedFor(system, android: true), isTrue,
            reason: system);
      }
    });

    test('pas les portables', () {
      for (final system in ['gb', 'gba', 'nds', 'psp']) {
        expect(netplaySupportedFor(system, android: true), isFalse,
            reason: system);
      }
    });

    test('pas hors d\'Android pour l\'instant', () {
      expect(netplaySupportedFor('snes', android: false), isFalse);
    });

    test('une console inconnue non plus', () {
      expect(netplaySupportedFor('inconnue', android: true), isFalse);
    });
  });

  group('Code tapé par l\'invité', () {
    test('une adresse Tailscale', () {
      final a = parseNetplayAddress(' 100.101.102.103 ');
      expect(a?.host, '100.101.102.103');
      expect(a?.port, netplayDefaultPort);
    });

    test('avec un port', () {
      final a = parseNetplayAddress('100.101.102.103:6000');
      expect(a?.host, '100.101.102.103');
      expect(a?.port, 6000);
    });

    test('un nom de machine Tailscale', () {
      expect(parseNetplayAddress('fold-de-jon')?.host, 'fold-de-jon');
      expect(
        parseNetplayAddress('fold-de-jon.tail1234.ts.net')?.host,
        'fold-de-jon.tail1234.ts.net',
      );
    });

    test('une IPv6, nue ou entre crochets', () {
      expect(parseNetplayAddress('fd7a:115c:a1e0::1')?.host, 'fd7a:115c:a1e0::1');
      final b = parseNetplayAddress('[fd7a:115c:a1e0::1]:7000');
      expect(b?.host, 'fd7a:115c:a1e0::1');
      expect(b?.port, 7000);
    });

    test('vide, avec des espaces ou un mauvais port : refusé', () {
      expect(parseNetplayAddress(''), isNull);
      expect(parseNetplayAddress('   '), isNull);
      expect(parseNetplayAddress('100.1.2.3 4'), isNull);
      expect(parseNetplayAddress('100.1.2.3:99999'), isNull);
      expect(parseNetplayAddress('100.1.2.3:abc'), isNull);
      expect(parseNetplayAddress('-pc'), isNull);
      expect(parseNetplayAddress('pc_de_jon'), isNull);
    });
  });

  group('Adresses à donner à son ami', () {
    test('Tailscale reconnu', () {
      expect(isTailscaleAddress('100.64.0.1'), isTrue);
      expect(isTailscaleAddress('100.127.255.254'), isTrue);
      expect(isTailscaleAddress('100.128.0.1'), isFalse);
      expect(isTailscaleAddress('100.63.0.1'), isFalse);
      expect(isTailscaleAddress('fd7a:115c:a1e0::5'), isTrue);
      expect(isTailscaleAddress('192.168.1.10'), isFalse);
      expect(isTailscaleAddress('n\'importe quoi'), isFalse);
    });

    test('réseau de la maison reconnu', () {
      expect(isHomeNetworkAddress('192.168.1.10'), isTrue);
      expect(isHomeNetworkAddress('10.0.0.3'), isTrue);
      expect(isHomeNetworkAddress('172.20.1.1'), isTrue);
      expect(isHomeNetworkAddress('172.32.1.1'), isFalse);
      expect(isHomeNetworkAddress('8.8.8.8'), isFalse);
    });

    test('Tailscale en IPv4 d\'abord, puis la maison, le reste écarté', () {
      final sorted = sortInviteAddresses([
        '8.8.8.8',
        '192.168.1.10',
        'fd7a:115c:a1e0::5',
        '100.101.102.103',
        '100.101.102.103',
      ]);
      expect(sorted.map((a) => a.address).toList(), [
        '100.101.102.103',
        'fd7a:115c:a1e0::5',
        '192.168.1.10',
      ]);
      expect(sorted.map((a) => a.tailscale).toList(), [true, true, false]);
    });
  });

  group('Réglage passé à l\'écran de jeu', () {
    test('créer, aller-retour', () {
      const setup = NetplaySetup.host();
      expect(NetplaySetup.fromQuery(setup.toQuery()), setup);
    });

    test('rejoindre, aller-retour, port compris', () {
      const setup = NetplaySetup.join('100.1.2.3', port: 6000);
      expect(NetplaySetup.fromQuery(setup.toQuery()), setup);
    });

    test('sans partie à deux, ou adresse illisible : rien', () {
      expect(NetplaySetup.fromQuery(const {}), isNull);
      expect(NetplaySetup.fromQuery(const {'np': 'join', 'npAddr': ' '}), isNull);
    });

    test('l\'adresse de l\'écran de jeu du serveur le transporte', () {
      final location = Destinations.gamePlayerOf(
        'lib',
        'jeu',
        core: 'snes',
        netplay: const NetplaySetup.join('100.1.2.3').toQuery(),
      );
      final query = Uri.parse(location).queryParameters;
      expect(NetplaySetup.fromQuery(query),
          const NetplaySetup.join('100.1.2.3'));
      expect(query['core'], 'snes');
    });

    test('celle d\'un jeu de l\'appareil aussi', () {
      final location = Destinations.localGamePlayerOf(
        'id',
        netplay: const NetplaySetup.host().toQuery(),
      );
      expect(
        NetplaySetup.fromQuery(Uri.parse(location).queryParameters),
        const NetplaySetup.host(),
      );
      expect(Destinations.localGamePlayerOf('id'), '/local-game-player/id');
    });
  });

  group('État de la partie à deux', () {
    NetplayStatus status(Map<String, Object> map) =>
        NetplayStatus.fromMap(map)!;

    test('lu depuis l\'hôte natif', () {
      final s = status({
        'active': true,
        'state': 2,
        'endReason': 0,
        'isHost': true,
        'delay': 3,
        'pingMs': 42,
        'resyncs': 1,
        'waitingMs': 0,
        'frame': 1200,
      });
      expect(s.phase, NetplayPhase.playing);
      expect(s.isHost, isTrue);
      expect(s.pingMs, 42);
      expect(s.frame, 1200);
      expect(netplayLabel(s), 'À deux · 42 ms');
      expect(NetplayStatus.fromMap(null), isNull);
    });

    test('l\'hôte qui attend montre son code', () {
      final s = status({'state': 0, 'isHost': true});
      expect(netplayLabel(s, invite: ['100.1.2.3']), contains('100.1.2.3'));
      expect(netplayLabel(s), contains('Tailscale'));
    });

    test('l\'autre qui tarde', () {
      final s = status({'state': 2, 'waitingMs': 1500});
      expect(s.stalled, isTrue);
      expect(netplayLabel(s), 'En attente d\'un autre joueur…');
    });

    test('à plusieurs : nombre de joueurs et places de cet appareil', () {
      final s = status({
        'state': 2,
        'isHost': false,
        'pingMs': 30,
        'devices': 3,
        'myPorts': 0x6,
        'usedPorts': 0xF,
      });
      expect(s.players, 4);
      expect(s.myPlayers, [2, 3]);
      expect(s.devices, 3);
      expect(netplayLabel(s), 'À 4 · joueurs 2 et 3 · 30 ms');
      final host = status({
        'state': 2,
        'isHost': true,
        'pingMs': 12,
        'myPorts': 1,
        'usedPorts': 0x3,
      });
      expect(netplayLabel(host), 'À deux · joueur 1 · 12 ms');
      // Une place libre : l'hôte voit le code pour un ami de plus.
      expect(netplayLabel(host, roomCode: '4827'), contains('code 4827'));
      final full = status({
        'state': 2,
        'isHost': true,
        'myPorts': 1,
        'usedPorts': 0xF,
      });
      expect(netplayLabel(full, roomCode: '4827'), isNot(contains('4827')));
      expect(
        netplayLabel(host, slowLink: true),
        contains('liaison lente'),
        reason: 'Ma TV sans WebSocket : on le dit',
      );
    });

    test('ports de cet appareil qui jouent', () {
      expect(netplayLocalPortsMask(const []), 1);
      expect(netplayLocalPortsMask(const [0, 2]), 0x5);
      expect(netplayLocalPortsMask(const [1, 3, 7, -1]), 0xB);
    });

    test('partie complète', () {
      final s = status({'state': 3, 'endReason': 8});
      expect(s.end, NetplayEnd.full);
      expect(netplayLabel(s), contains('complète'));
    });

    test('chaque fin a son message', () {
      for (final end in NetplayEnd.values) {
        expect(netplayEndMessage(end, isHost: true), isNotEmpty);
      }
      final s = status({'state': 3, 'endReason': 3});
      expect(s.end, NetplayEnd.otherGame);
      expect(netplayLabel(s), contains('même fichier'));
      // Une raison inconnue (VJOD plus récent en face) ne plante pas.
      expect(status({'state': 3, 'endReason': 42}).end, NetplayEnd.protocol);
    });
  });

  group('Pont vers l\'émulateur', () {
    const channel = MethodChannel('moonfin/native_game_control');
    final calls = <MethodCall>[];

    setUp(() {
      calls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        switch (call.method) {
          case 'netplayHost':
          case 'netplayJoin':
            return true;
          case 'netplayStatus':
            return {'active': true, 'state': 1, 'isHost': false};
        }
        return null;
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('créer envoie le port et le délai', () async {
      expect(await GameNetplay().begin(const NetplaySetup.host()), isTrue);
      expect(calls.single.method, 'netplayHost');
      expect(calls.single.arguments,
          {'port': netplayDefaultPort, 'delay': netplayDefaultDelay});
    });

    test('rejoindre envoie l\'adresse', () async {
      expect(await GameNetplay().begin(const NetplaySetup.join('100.1.2.3')),
          isTrue);
      expect(calls.single.method, 'netplayJoin');
      expect(calls.single.arguments,
          {'address': '100.1.2.3', 'port': netplayDefaultPort});
    });

    test('état et arrêt', () async {
      final s = await GameNetplay().status();
      expect(s?.phase, NetplayPhase.connecting);
      await GameNetplay().stop();
      expect(calls.last.method, 'netplayStop');
    });

    test('une plateforme sans jeu en réseau ne plante pas', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        throw MissingPluginException();
      });
      expect(await GameNetplay().begin(const NetplaySetup.host()), isFalse);
      expect(await GameNetplay().status(), isNull);
      await GameNetplay().stop();
    });
  });

  group('Fenêtre « Jouer à deux en ligne »', () {
    Future<NetplaySetup?> open(WidgetTester tester, {String initial = ''}) async {
      NetplaySetup? result;
      var closed = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    result = await showModalBottomSheet<NetplaySetup>(
                      context: context,
                      isScrollControlled: true,
                      builder: (_) => NetplaySheet(initialAddress: initial),
                    );
                    closed = true;
                  },
                  child: const Text('ouvrir'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('ouvrir'));
      await tester.pumpAndSettle();
      expect(closed, isFalse);
      return result;
    }

    testWidgets('« Créer une partie » rend l\'hôte', (tester) async {
      NetplaySetup? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async => result =
                    await showModalBottomSheet<NetplaySetup>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => const NetplaySheet(),
                ),
                child: const Text('ouvrir'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('ouvrir'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Créer une partie'));
      await tester.pumpAndSettle();
      expect(result, const NetplaySetup.host());
    });

    testWidgets('« Rejoindre » avec le dernier code', (tester) async {
      NetplaySetup? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async => result =
                    await showModalBottomSheet<NetplaySetup>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) =>
                      const NetplaySheet(initialAddress: '100.1.2.3:6000'),
                ),
                child: const Text('ouvrir'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('ouvrir'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rejoindre'));
      await tester.pumpAndSettle();
      expect(result, const NetplaySetup.join('100.1.2.3', port: 6000));
    });

    testWidgets('clavier ouvert, écran couché : le champ reste visible',
        (tester) async {
      tester.view.physicalSize = const Size(800, 360);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 200);
      addTearDown(tester.view.reset);
      await open(tester);
      final field = find.byType(TextField);
      await tester.ensureVisible(field);
      await tester.pumpAndSettle();
      expect(tester.getRect(field).bottom, lessThanOrEqualTo(160));
      expect(tester.getRect(field).top, greaterThanOrEqualTo(0));
    });

    testWidgets('rejoindre : une partie créée entre-temps est trouvée',
        (tester) async {
      final api = _Rooms([
        const [],
        const [NetplayRoom(code: '4827', title: 'Course', who: 'Sam')],
      ]);
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: JoinRoomsSheet(api: api))),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Aucune partie ouverte'), findsOneWidget);

      await tester.enterText(find.byType(TextField), '4827');
      await tester.tap(find.text('Rejoindre'));
      await tester.pumpAndSettle();
      expect(api.asked, 2);
      // Trouvée : ce jeu-là est sur l'appareil de l'ami, VJOD dit quoi faire.
      expect(find.textContaining('sur l\'appareil de Sam'), findsOneWidget);
      expect(find.textContaining('Aucune partie avec ce code'), findsNothing);
    });

    testWidgets('un code illisible est signalé et la fenêtre reste',
        (tester) async {
      await open(tester);
      await tester.enterText(find.byType(TextField), 'pas un code');
      await tester.tap(find.text('Rejoindre'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Code illisible'), findsOneWidget);
      expect(find.text('Créer une partie'), findsOneWidget);
    });
  });
}
