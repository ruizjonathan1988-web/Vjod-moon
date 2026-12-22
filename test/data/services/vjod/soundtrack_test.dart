import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moonfin/data/services/vjod/soundtrack.dart';

Map<String, dynamic> _album(String name, int year, {int count = 15, int id = 1}) => {
  'collectionId': id,
  'collectionName': name,
  'trackCount': count,
  'releaseDate': '$year-06-01T07:00:00Z',
};

String? _pick(List<Map<String, dynamic>> albums, List<String> titles, int year, {bool series = false, int? season}) =>
    pickSoundtrack(albums, titles: titles, year: year, series: series, season: season)?['collectionName'] as String?;

void main() {
  test('le bon film parmi ses homonymes et ses suites', () {
    final albums = [
      _album('Dune: Part Two (Original Motion Picture Soundtrack)', 2024),
      _album('Dune (Soundtrack from the Motion Picture)', 2001),
      _album('Dune (Original Motion Picture Soundtrack)', 2021),
    ];
    expect(_pick(albums, ['Dune'], 2021), 'Dune (Original Motion Picture Soundtrack)');
    expect(_pick(albums, ['Dune'], 1984), isNull);
  });

  test('ni reprise, ni single, ni album sans rapport', () {
    expect(_pick([_album('Interstellar (Original Score) - Single', 2014, count: 1)], ['Interstellar'], 2014), isNull);
    expect(_pick([_album('Amélie (Best Piano Themes) [Music Inspired By the Film]', 2001)], ['Amélie'], 2001), isNull);
    expect(_pick([_album('Taxi', 1998)], ['Taxi'], 1998), isNull);
  });

  test('accents, titre original et réédition', () {
    expect(
      _pick([_album('Astérix et Obélix: Mission Cléopâtre (Bande originale du film)', 2002)],
          ['Asterix et Obelix : Mission Cleopatre'], 2002),
      isNotNull,
    );
    expect(_pick([_album('The Godfather (Soundtrack from the Motion Picture)', 1972)], ['Le Parrain', 'The Godfather'], 1972), isNotNull);
    expect(_pick([_album('Titanic (Original Motion Picture Soundtrack) [Anniversary Edition]', 2012)], ['Titanic'], 1997), isNotNull);
  });

  test('une série : l’album de la saison, sinon le premier', () {
    final albums = [
      _album('Stranger Things, Vol. 1 (A Netflix Original Series Soundtrack)', 2016),
      _album('Stranger Things: Soundtrack from the Netflix Series, Season 4', 2022),
    ];
    expect(_pick(albums, ['Stranger Things'], 2016, series: true, season: 4), contains('Season 4'));
    expect(_pick(albums, ['Stranger Things'], 2016, series: true, season: 1), contains('Vol. 1'));
  });

  test('l’album et ses titres, en deux demandes', () async {
    final asked = <Uri>[];
    final client = MockClient((request) async {
      asked.add(request.url);
      final results = request.url.path == '/lookup'
          ? [
              {'wrapperType': 'collection'},
              {'wrapperType': 'track', 'trackName': 'Été', 'artistName': 'Ana', 'previewUrl': 'https://a/b.m4a'},
            ]
          : [_album('Film (Bande originale du film)', 2020, id: 42)];
      return http.Response.bytes(utf8.encode(jsonEncode({'results': results})), 200);
    });
    final found = await Soundtracks(client: client).find(titles: ['Film', ''], year: 2020);
    expect(found!.tracks.single.name, 'Été');
    expect(asked, hasLength(2));
    expect(asked.last.queryParameters['id'], '42');
  });

  test('une panne se voit, pour réessayer', () {
    final client = MockClient((_) async => http.Response('', 503));
    expect(Soundtracks(client: client).find(titles: ['Film'], year: 2020), throwsA(isA<http.ClientException>()));
  });
}
