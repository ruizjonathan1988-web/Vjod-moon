// VJOD 5.16: cancelling a Seerr request stops the download through Ma TV,
// unless someone else still asks for it.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moonfin/data/services/seerr/seerr_api_models.dart';
import 'package:moonfin/data/services/vjod/seerr_cancel_download.dart';
import 'package:moonfin/data/services/vjod/tv_sources.dart';

SeerrRequest req(int id, {int status = SeerrRequest.statusApproved, List<int>? seasons, bool is4k = false}) =>
    SeerrRequest(
      id: id,
      status: status,
      type: seasons == null ? 'movie' : 'tv',
      is4k: is4k,
      seasons: seasons == null
          ? null
          : [for (final s in seasons) SeerrSeasonRequest(id: id * 10 + s, seasonNumber: s, status: 2)],
    );

void main() {
  test('film : arrêté, sauf si quelqu\'un d\'autre le demande encore', () {
    expect(SeerrCancelDownload.forCancel(all: [req(1)], cancelled: {1}, isMovie: true, tmdbId: 42),
        {'type': 'movie', 'tmdb': 42});
    expect(SeerrCancelDownload.forCancel(all: [req(1), req(2)], cancelled: {1}, isMovie: true, tmdbId: 42), isNull);
    // une demande refusée, ou une 4K pas encore acceptée, ne retient pas le
    // téléchargement normal (acceptée, si : voir plus bas)
    expect(
      SeerrCancelDownload.forCancel(
          all: [req(1), req(2, status: SeerrRequest.statusDeclined), req(3, is4k: true, status: SeerrRequest.statusPending)],
          cancelled: {1}, isMovie: true, tmdbId: 42),
      isNotNull,
    );
  });

  test('série : seulement les saisons que plus personne ne demande', () {
    final p = SeerrCancelDownload.forCancel(
        all: [req(1, seasons: [1, 2, 3]), req(2, seasons: [3])], cancelled: {1}, isMovie: false, tmdbId: 7, tvdbId: 70);
    expect(p, {'type': 'tv', 'tmdb': 7, 'tvdb': 70, 'seasons': [1, 2]});
    expect(
      SeerrCancelDownload.forCancel(all: [req(1, seasons: [3]), req(2, seasons: [3])], cancelled: {1}, isMovie: false, tmdbId: 7),
      isNull,
    );
    expect(
      SeerrCancelDownload.forCancel(all: [req(1, seasons: [1]), req(2, seasons: [])], cancelled: {1}, isMovie: false, tmdbId: 7),
      isNull,
      reason: 'une autre demande de toute la série garde tout',
    );
  });

  group('version française et version russe', () {
    // Ma TV arrête le titre dans tous les Radarr / Sonarr : tant que l'autre
    // version se télécharge, on ne lui demande rien.
    ({Map<String, Object?>? stop, bool leftRunning, bool started}) plan(
      List<SeerrRequest> all, {
      bool isMovie = true,
      bool hdHere = false,
      bool uhdHere = false,
    }) => SeerrCancelDownload.plan(
      all: all,
      cancelled: {1},
      isMovie: isMovie,
      tmdbId: 42,
      hdHere: hdHere,
      uhdHere: uhdHere,
    );
    const film = {'type': 'movie', 'tmdb': 42};

    test('film : annuler l’une n’arrête pas l’autre', () {
      expect(plan([req(1, is4k: true), req(2)]), (stop: null, leftRunning: true, started: true));
      expect(plan([req(1), req(2, is4k: true)]), (stop: null, leftRunning: true, started: true));
    });

    test('film : l’autre pas encore acceptée, ou déjà là, ne gêne pas', () {
      final waiting = plan([req(1), req(2, is4k: true, status: SeerrRequest.statusPending)]);
      expect(waiting.stop, film);
      expect(waiting.leftRunning, isFalse);
      expect(plan([req(1, is4k: true), req(2)], hdHere: true).stop, film);
      expect(plan([req(1), req(2, is4k: true)], uhdHere: true).stop, film);
      // Là dans la version annulée : ça ne dit rien de l'autre.
      expect(plan([req(1), req(2, is4k: true)], hdHere: true).stop, isNull);
    });

    test('film : annulée avant d’être acceptée, rien ne tourne', () {
      expect(
        plan([req(1, is4k: true, status: SeerrRequest.statusPending), req(2)]),
        (stop: null, leftRunning: false, started: false),
      );
    });

    test('série : seulement les saisons que l’autre ne demande pas', () {
      final p = plan([req(1, seasons: [1, 2]), req(2, seasons: [2, 3], is4k: true)], isMovie: false);
      expect(p.stop, {'type': 'tv', 'tmdb': 42, 'seasons': [1]});
      expect(p.leftRunning, isTrue);
      final apart = plan([req(1, seasons: [1]), req(2, seasons: [2], is4k: true)], isMovie: false);
      expect(apart.stop, {'type': 'tv', 'tmdb': 42, 'seasons': [1]});
      expect(apart.leftRunning, isFalse);
      expect(
        plan([req(1, seasons: [2]), req(2, seasons: [2], is4k: true)], isMovie: false),
        (stop: null, leftRunning: true, started: true),
        reason: 'jamais une liste vide : elle voudrait dire toute la série',
      );
    });

    test('série déjà là, nouvelle saison demandée des deux côtés : l’autre continue', () {
      final all = [req(1, seasons: [3], is4k: true), req(2, seasons: [3])];
      expect(plan(all, isMovie: false, hdHere: true), (stop: null, leftRunning: true, started: true));
    });

    test('épisodes spéciaux seuls : jamais pris pour toute la série', () {
      expect(plan([req(1, seasons: [0])], isMovie: false).stop, isNull);
    });

    test('série entière d’un côté ou de l’autre : on ne touche à rien', () {
      expect(
        plan([req(1, seasons: []), req(2, seasons: [3], is4k: true)], isMovie: false),
        (stop: null, leftRunning: true, started: true),
      );
      expect(
        plan([req(1, seasons: [1]), req(2, seasons: [], is4k: true)], isMovie: false),
        (stop: null, leftRunning: true, started: true),
      );
    });
  });

  test('Ma TV n’a pas pu tout arrêter : pas « rien à arrêter »', () async {
    SeerrCancelDownload.serverOf = () => const TvSourcesServer(url: 'https://exemple.test/iptv', key: 'K');
    SeerrCancelDownload.httpClient = MockClient((_) async => http.Response.bytes(
        utf8.encode('{"downloads":0,"removed":[],"kept":[],"notes":["Radarr injoignable"]}'), 200));
    expect(await SeerrCancelDownload.stop({'type': 'movie', 'tmdb': 42}), SeerrDownloadStop.failed);
    // Une saison en un seul torrent : la première ligne retirée emporte les
    // autres, et ce n'est pas une panne.
    SeerrCancelDownload.httpClient = MockClient((_) async => http.Response.bytes(
        utf8.encode('{"downloads":1,"notes":["Sonarr : téléchargement non retiré (HTTP Error 404: Not Found)"]}'), 200));
    expect(await SeerrCancelDownload.stop({'type': 'tv', 'tmdb': 7}), SeerrDownloadStop.stopped);
    SeerrCancelDownload.httpClient = MockClient((_) async => http.Response('{"downloads":0,"notes":[]}', 200));
    expect(await SeerrCancelDownload.stop({'type': 'movie', 'tmdb': 42}), SeerrDownloadStop.nothing);
  });

  test('l\'appel à Ma TV, sans planter quand Ma TV est trop ancien', () async {
    SeerrCancelDownload.serverOf = () => TvSourcesServer.fromJson({'url': 'https://seedbox.example.com/iptv', 'key': 'K'});
    Map<String, dynamic>? sent;
    SeerrCancelDownload.httpClient = MockClient((r) async {
      expect(r.url.path, '/iptv/tv/api/seerr/cancel');
      expect(r.url.queryParameters['k'], 'K');
      sent = jsonDecode(r.body) as Map<String, dynamic>;
      return http.Response.bytes(utf8.encode('{"downloads":1,"removed":["Dune retiré de Radarr"],"kept":[]}'), 200,
          headers: {'content-type': 'application/json; charset=utf-8'});
    });
    expect(await SeerrCancelDownload.stop({'type': 'movie', 'tmdb': 42}), SeerrDownloadStop.stopped,
        reason: '${SeerrCancelDownload.lastError}');
    expect(sent, {'type': 'movie', 'tmdb': 42});
    SeerrCancelDownload.httpClient = MockClient((r) async => http.Response('not found', 404));
    expect(await SeerrCancelDownload.stop({'type': 'movie', 'tmdb': 42}), SeerrDownloadStop.nothing);
    SeerrCancelDownload.serverOf = () => null;
    expect(await SeerrCancelDownload.stop({'type': 'movie', 'tmdb': 42}), SeerrDownloadStop.nothing);
    // Une vraie panne n'est pas « rien à arrêter ».
    SeerrCancelDownload.serverOf = () => TvSourcesServer.fromJson({'url': 'https://seedbox.example.com/iptv', 'key': 'K'});
    SeerrCancelDownload.httpClient = MockClient((r) async => http.Response('erreur', 500));
    expect(await SeerrCancelDownload.stop({'type': 'movie', 'tmdb': 42}), SeerrDownloadStop.failed);
    SeerrCancelDownload.httpClient = MockClient((r) async => throw http.ClientException('coupure'));
    expect(await SeerrCancelDownload.stop({'type': 'movie', 'tmdb': 42}), SeerrDownloadStop.failed);
  });
}
