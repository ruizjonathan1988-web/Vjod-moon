import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/auth/repositories/session_repository.dart';
import 'package:moonfin/data/repositories/seerr_repository.dart';
import 'package:moonfin/data/services/home_highlights.dart';
import 'package:moonfin/data/services/seerr/for_you_service.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Session extends Fake implements SessionRepository {
  @override
  String? get activeUserId => 'parent';
}

class _Client extends Fake implements MediaServerClient {
  _Client(this.baseUrl);

  @override
  final String baseUrl;

  @override
  String? get accessToken => 'jeton';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late HttpServer server;
  late SeerrRepository repo;
  late List<String> asked;
  late bool down;
  late int requests;

  setUp(() async {
    // Le test parle à un vrai petit serveur, sur cette machine.
    HttpOverrides.global = null;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    asked = [];
    down = false;
    requests = 0;
    server.listen((request) {
      final path = request.uri.path;
      final Object body;
      if (path.endsWith('/Status')) {
        body = {'enabled': true, 'authenticated': true};
      } else {
        asked.add(path.split('/Api/').last);
        body = path.contains('/request')
            ? {'id': ++requests, 'status': 2, 'type': 'movie'}
            : path.contains('/tv/')
            ? {
                'id': 7,
                'name': 'Une série',
                'contentRatings': {
                  'results': [
                    {'iso_3166_1': 'FR', 'rating': '12'},
                  ],
                },
              }
            : {
                'id': 1,
                'title': 'Un film',
                'releases': {
                  'results': [
                    {
                      'iso_3166_1': 'FR',
                      'release_dates': [
                        {
                          'type': 3,
                          'release_date': '2020-02-01T00:00:00.000Z',
                          'certification': '16',
                        },
                        {
                          'type': 4,
                          'release_date': '2020-06-01T00:00:00.000Z',
                          'certification': '16',
                        },
                      ],
                    },
                  ],
                },
              };
      }
      request.response
        ..statusCode = down && !path.endsWith('/Status') ? 500 : 200
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(body))
        ..close();
    });
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = PreferenceStore();
    await store.init();
    repo = SeerrRepository(
      store,
      _Session(),
      _Client('http://127.0.0.1:${server.port}'),
    );
  });

  tearDown(() => server.close(force: true));

  test('la carte, les dates et l’âge d’un film viennent d’une seule demande', () async {
    final (card, releases, age) = await (
      repo.getDiscoverItem('movie', 1),
      repo.getMovieReleases(1),
      repo.getAgeInfo('movie', 1),
    ).wait;

    expect(card.title, 'Un film');
    expect(isOutAtHome(releases, DateTime(2026)), isTrue);
    expect(age.certification, '16');
    expect(asked, ['movie/1']);
  });

  test('la carte et l’âge d’une série aussi', () async {
    final card = await repo.getDiscoverItem('tv', 7);
    final age = await repo.getAgeInfo('tv', 7);

    expect(card.name, 'Une série');
    expect(age.certification, '12');
    expect(asked, ['tv/7']);
  });

  test('demande annulée ou refusée : le titre n’est plus dit demandé', () async {
    final known = ForYouService.instance..reset();
    addTearDown(known.reset);
    final hd = await repo.createRequest(mediaId: 1, mediaType: 'movie');
    final uhd = await repo.createRequest(
      mediaId: 1,
      mediaType: 'movie',
      is4k: true,
    );
    down = true;
    await expectLater(repo.deleteRequest(hd.id), throwsA(anything));
    down = false;
    await repo.deleteRequest(hd.id);
    expect(known.requestedKeys, {'movie:1'}, reason: 'la 4K tient encore');
    await repo.declineRequest(uhd.id);
    expect(known.requestedKeys, isEmpty);
  });

  test('une panne n’est pas gardée : l’âge est redemandé', () async {
    down = true;
    await expectLater(repo.getAgeInfo('movie', 1), throwsA(anything));
    down = false;
    expect((await repo.getAgeInfo('movie', 1)).certification, '16');
  });

  test('après une demande, tout se relit', () async {
    await repo.getMovieReleases(1);
    repo.forgetDetails();
    await repo.getMovieReleases(1);
    expect(asked, ['movie/1', 'movie/1']);
  });
}
