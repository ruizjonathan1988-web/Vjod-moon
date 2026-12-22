import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/sport/match_stats.dart';
import 'package:moonfin/data/services/vjod/ma_tv_sports.dart';
import 'package:moonfin/data/services/vjod/soundtrack.dart';
import 'package:moonfin/playback/second_screen/second_screen.dart';
import 'package:moonfin/playback/second_screen/second_screen_state.dart';

SportEvent _match({List<String> score = const ['2', '1']}) => SportEvent(
  id: '7',
  sport: 'football',
  sportName: 'Football',
  competition: 'Ligue 1',
  country: 'France',
  home: 'Marseille',
  away: 'Lyon',
  start: DateTime(2026, 12, 21, 21),
  state: 'live',
  score: score,
  minute: 63,
);

final _stats = MatchStats.fromJson({
  'stats': [
    {'k': 'Corners', 'h': 4, 'a': 2},
    {'k': 'Cartons', 'h': 1},
  ],
  'periods': [
    [17, 14],
    [1],
  ],
  'goals': [
    {'at': DateTime(2026, 12, 21, 21, 12).millisecondsSinceEpoch ~/ 1000, 'side': 'h', 'score': [1, 0]},
    {'at': 0, 'side': 'a', 'score': [1, 1]},
  ],
});

/// Un téléphone : ce qu'il a reçu, page et position mêlées.
class _Phone {
  _Phone(this.socket) {
    socket.listen((data) {
      final m = jsonDecode(data as String) as Map<String, dynamic>;
      if (m['s'] is Map) page = Map<String, dynamic>.from(m['s'] as Map);
      time = Map<String, dynamic>.from(m['t'] as Map);
    });
  }

  final WebSocket socket;
  Map<String, dynamic>? page;
  Map<String, dynamic>? time;

  Future<void> until(bool Function() ok) async {
    final end = DateTime.now().add(const Duration(seconds: 5));
    while (!ok()) {
      if (DateTime.now().isAfter(end)) fail('jamais reçu ; page : $page');
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }
}

final phonesOwner = Object();

void main() {
  group('ce que la télé raconte', () {
    test('le score caché ne sort pas, ni les stats', () {
      final hidden = SecondScreenNow(key: 'a', title: 'Football', match: _match().withoutScore());
      final page = jsonEncode(secondScreenPage(hidden, stats: _stats));
      final match = (jsonDecode(page) as Map)['match'] as Map;
      expect(match['hidden'], isTrue);
      expect(match['score'], '');
      expect(match['clock'], '');
      expect(match['stats'], isEmpty);
      expect(match['goals'], isEmpty);
      expect(match['periods'], isEmpty);
    });

    test('le match en direct : score, stats, heure des buts', () {
      final page = secondScreenPage(SecondScreenNow(key: 'a', title: 'Football', match: _match()), stats: _stats);
      final match = page['match']! as Map;
      expect(match['score'], '2 – 1');
      expect(match['clock'], '63’');
      expect(match['stats'], [
        ['Corners', 4, 2],
      ]);
      expect(match['periods'], [
        [17, 14],
      ]);
      expect(match['goals'], [
        ['1 – 0', 'Marseille', '21 h 12'],
      ]);
    });

    test('une image dont l’adresse porte une clé reste à la télé', () {
      expect(secondScreenImage('https://image.tmdb.org/t/p/w342/a.jpg'), isNotEmpty);
      expect(secondScreenImage('https://s/Items/1/Images/Primary?maxHeight=420&tag=ab'), isNotEmpty);
      expect(secondScreenImage('https://s/img?api_key=1'), '');
      expect(secondScreenImage('https://s/img?k=1&Token=2'), '');
      expect(secondScreenImage('http://moi:secret@s/a.png'), '');
      expect(secondScreenImage('file:///a.png'), '');
      expect(secondScreenImage(null), '');
    });

    test('les invités de l’épisode d’abord, personne en double', () {
      final people = secondScreenPeople(
        [
          {'Name': 'Ana', 'Type': 'Actor', 'Role': 'Léa', 'Id': '1', 'PrimaryImageTag': 't'},
          {'Name': 'Réal', 'Type': 'Director'},
          {'Name': 'Bob', 'Type': 'Actor'},
        ],
        episode: [
          {'Name': 'Zoé', 'Type': 'GuestStar', 'Role': 'La voisine'},
          {'Name': 'ana', 'Type': 'Actor'},
        ],
        image: (id, tag) => 'https://s/$id?tag=$tag',
      );
      expect([for (final p in people) p.name], ['Zoé', 'Ana', 'Bob']);
      expect(people.first.guest, isTrue);
      expect(people[1].image, 'https://s/1?tag=t');
      expect(people[2].image, '');
    });

    test('la position d’un film, les heures d’un direct', () {
      final clock = DateTime(2026, 12, 21, 21, 30);
      const film = SecondScreenNow(
        key: 'f',
        title: 'Film',
        position: Duration(minutes: 5),
        duration: Duration(minutes: 90),
        playing: false,
      );
      expect(secondScreenTime(film, clock), {'p': 300000, 'd': 5400000, 'v': 0});
      final live = SecondScreenNow(
        key: 'l',
        title: 'JT',
        start: DateTime(2026, 12, 21, 21),
        end: DateTime(2026, 12, 21, 22),
      );
      expect(secondScreenTime(live, clock), {'p': 1800000, 'd': 3600000, 'v': 1, 'from': '21 h 00', 'to': '22 h 00'});
      expect(secondScreenTime(null, clock), isEmpty);
    });
  });

  group('la télé et ses téléphones', () {
    late SecondScreen screen;

    setUp(() async {
      screen = SecondScreen(address: () async => '127.0.0.1');
      await screen.open(port: 0);
      expect(screen.link, isNotNull);
    });

    tearDown(() => screen.close());

    Future<_Phone> scan() async {
      final link = Uri.parse(screen.link!);
      return _Phone(await WebSocket.connect(link.replace(scheme: 'ws', path: '/ws').toString()));
    }

    Future<int> status(Uri uri) async {
      final client = HttpClient();
      try {
        final response = await (await client.getUrl(uri)).close();
        await response.drain<void>();
        return response.statusCode;
      } finally {
        client.close(force: true);
      }
    }

    test('sans le code du QR, rien ne sort', () async {
      final link = Uri.parse(screen.link!);
      expect(await status(link), 200);
      expect(await status(link.replace(queryParameters: {'k': 'faux'})), 403);
      await expectLater(
        WebSocket.connect('ws://127.0.0.1:${link.port}/ws?k=faux'),
        throwsA(isA<WebSocketException>()),
      );
    });

    test('le téléphone suit d’un titre à l’autre, puis « rien ne joue »', () async {
      final phone = await scan();
      await phone.until(() => phone.page?['idle'] == true);
      expect(screen.phones, 1);

      final film = Object(), next = Object();
      screen.attach(film, SecondScreenSource(
        read: () => const SecondScreenNow(key: 'f', title: 'Film', duration: Duration(hours: 2)),
        details: () async => const SecondScreenDetails(people: [SecondScreenPerson(name: 'Ana', role: 'Léa')]),
        music: () async => const Soundtrack(album: 'Film (BO)', tracks: [SoundtrackSong(name: 'Ouverture')]),
      ));
      await phone.until(() => (phone.page?['people'] as List?)?.isNotEmpty ?? false);
      expect(phone.page!['title'], 'Film');
      await phone.until(() => (phone.page?['music'] as Map?)?['album'] == 'Film (BO)');
      expect(phone.time!['d'], 7200000);

      // Le lecteur suivant s'ouvre avant que l'ancien se ferme.
      screen.attach(next, SecondScreenSource(read: () => const SecondScreenNow(key: 'g', title: 'Suite')));
      screen.detach(film);
      await phone.until(() => phone.page?['title'] == 'Suite');
      expect(phone.page!['people'], isEmpty);
      expect(phone.page!['music'], isNull);

      screen.detach(next);
      await phone.until(() => phone.page?['idle'] == true);
      await phone.socket.close();
    });

    test('rien n’est demandé à Ma TV tant que le score est caché', () async {
      var asked = 0;
      var hidden = true;
      screen.attach(phonesOwner, SecondScreenSource(
        read: () => SecondScreenNow(key: 'l', title: 'Foot', match: hidden ? _match().withoutScore() : _match()),
        stats: (id) async {
          asked++;
          return _stats;
        },
      ));
      final phone = await scan();
      await phone.until(() => phone.page?['match'] != null);
      expect(asked, 0);
      hidden = false;
      await phone.until(() => ((phone.page?['match'] as Map)['stats'] as List).isNotEmpty);
      expect(asked, 1);
      hidden = true;
      await phone.until(() => (phone.page?['match'] as Map)['hidden'] == true);
      expect((phone.page!['match'] as Map)['goals'], isEmpty);
      await phone.socket.close();
    });
  });

  test('sans réseau, un message clair', () async {
    final screen = SecondScreen(address: () async => null);
    await screen.open(port: 0);
    expect(screen.link, isNull);
    expect(screen.error, contains('Wi-Fi'));
  });
}
