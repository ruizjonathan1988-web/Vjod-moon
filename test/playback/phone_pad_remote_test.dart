import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/vjod/tv_sources.dart';
import 'package:moonfin/playback/phone_pad/phone_pad_hub.dart';
import 'package:moonfin/playback/phone_pad/phone_pad_remote.dart';
import 'package:moonfin/playback/phone_pad/phone_pad_server.dart';

/// « Tout le monde joue » à distance : un ami joue par Ma TV (jouer.py).
void main() {
  const server = TvSourcesServer(
    url: 'https://jon.usbx.me/iptv-checker',
    key: 'cle-ma-tv',
  );

  test('le lien de l\'ami est court et neutre', () {
    final link = phonePadRemoteLink(server, 'ab23cd', 'secret');
    expect(link.toString(), 'https://jon.usbx.me/jouer/?c=ab23cd&k=secret');
    expect(link.toString().toLowerCase(), isNot(contains('iptv')));
  });

  test('salon lu depuis Ma TV', () {
    final room = PhonePadRemoteRoom.fromJson({
      'code': 'ab23cd',
      'cle': 'secret',
      'cle_box': 'secretbox',
      'lien': '/jouer/?c=ab23cd&k=secret',
    }, server);
    expect(room, isNotNull);
    expect(room!.link.path, '/jouer/');
    final ws = phonePadRemoteSocketUri(server, room);
    expect(ws.scheme, 'wss');
    expect(ws.path, '/iptv-checker/tv/api/jouer/ws');
    expect(ws.queryParameters, {
      'code': 'ab23cd',
      'b': 'secretbox',
      'k': 'cle-ma-tv',
    });
    expect(PhonePadRemoteRoom.fromJson({'code': 'x'}, server), isNull);
  });

  test('cadence : moins d\'images quand l\'appareil peine', () {
    expect(phonePadRemoteSkip(10), 0);
    expect(phonePadRemoteSkip(30), 0);
    expect(phonePadRemoteSkip(45), 1);
    expect(phonePadRemoteSkip(70), 2);
    expect(phonePadRemoteSkip(500), 4);
  });

  test('messages de Ma TV', () {
    expect(
      decodePhonePadRelay('{"in":2}'),
      isA<PhonePadFriendIn>().having((e) => e.friend, 'ami', 2),
    );
    expect(
      decodePhonePadRelay('{"out":2}'),
      isA<PhonePadFriendOut>().having((e) => e.friend, 'ami', 2),
    );
    expect(
      decodePhonePadRelay('{"from":1,"d":"{\\"b\\":1}"}'),
      isA<PhonePadFriendSays>().having((e) => e.data, 'data', '{"b":1}'),
    );
    expect(decodePhonePadRelay('pas du json'), isNull);
    expect(decodePhonePadRelay('{"from":1}'), isNull);
    expect(encodePhonePadRelayTo(3, '{"p":2}'), '{"to":3,"d":"{\\"p\\":2}"}');
  });

  test('un ami au loin prend une place comme un téléphone de la maison', () {
    final states = <(int, PhonePadState)>[];
    final sent = <String>[];
    final pads = PhonePadServer(
      busyPorts: () => {0},
      onState: (port, state) => states.add((port, state)),
      onMenu: (_) {},
    );
    final client = pads.joinClient(sent.add);
    expect(client, isNotNull);
    expect(sent, ['{"p":2}']);
    pads.messageFrom(client!, '{"b":256}');
    expect(states.last, (1, const PhonePadState(256)));
    pads.leaveClient(client);
    expect(states.last, (1, const PhonePadState(0)));
    expect(pads.ports, isEmpty);
  });
}
