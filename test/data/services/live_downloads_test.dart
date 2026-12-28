import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/seerr/my_requests.dart';
import 'package:moonfin/data/services/seerr/seerr_api_models.dart';
import 'package:moonfin/data/services/vjod/ma_tv.dart';
import 'package:moonfin/ui/screens/seerr/en_route_screen.dart';

MyRequestEntry _entry(
  int tmdb, {
  String type = 'movie',
  MyRequestState state = MyRequestState.approved,
  double? progress,
  bool is4k = false,
  DateTime? updated,
}) =>
    MyRequestEntry(
      request: SeerrRequest(
        id: tmdb,
        status: SeerrRequest.statusApproved,
        type: type,
        is4k: is4k,
        updatedAt: updated?.toIso8601String(),
        media: SeerrMedia(id: tmdb, tmdbId: tmdb, title: 'T$tmdb'),
      ),
      state: state,
      progress: progress,
    );

void main() {
  test('Ma TV lit la file de Radarr et de Sonarr', () {
    final d = parseMaTvDownloads({
      'items': [
        {'type': 'movie', 'tmdb': 603, 'progress': 0.75, 'eta': '2026-11-08T20:40:00Z'},
        {'type': 'tv', 'tmdb': 1399, 'season': 2, 'progress': 0.5, 'stalled': true},
        {'type': 'movie'},
      ],
    });
    expect(d.length, 2);
    expect(d.first.progress, 0.75);
    expect(d.first.eta, isNotNull);
    expect(d.last.isTv && d.last.stalled, isTrue);
  });

  test('une demande « approuvée » qui se télécharge déjà passe en téléchargement, avec sa progression', () {
    final out = applyLiveDownloads(
      [_entry(603), _entry(7)],
      const [MaTvDownload(isTv: false, tmdbId: 603, progress: 0.4)],
    );
    expect(out.first.state, MyRequestState.downloading);
    expect(out.first.progress, 0.4);
    expect(out.last.state, MyRequestState.approved);
  });

  test('un titre déjà prêt ne repart pas en téléchargement, et un film ne prend pas la file d’une série', () {
    final out = applyLiveDownloads(
      [_entry(603, state: MyRequestState.ready), _entry(5)],
      const [
        MaTvDownload(isTv: false, tmdbId: 603, progress: 0.4),
        MaTvDownload(isTv: true, tmdbId: 5, progress: 0.4),
      ],
    );
    expect(out.first.state, MyRequestState.ready);
    expect(out.last.state, MyRequestState.approved);
  });

  test('le temps restant se dit simplement', () {
    final now = DateTime(2026, 11, 8, 20);
    expect(enRouteEtaLabel(now.add(const Duration(minutes: 4)), now), 'fini dans 4 min');
    expect(enRouteEtaLabel(DateTime(2026, 11, 8, 21, 40), now), 'fin vers 21:40');
    expect(enRouteEtaLabel(DateTime(2026, 11, 9, 1, 5), now), 'fin demain vers 01:05');
    expect(enRouteEtaLabel(now.subtract(const Duration(minutes: 1)), now), '');
  });

  group('téléchargé mais resté dans la file', () {
    final now = DateTime(2026, 12, 28, 17);

    test('Ma TV donne la raison du refus, et une ancienne Ma TV n’en donne pas', () {
      final d = parseMaTvDownloads({
        'items': [
          {'type': 'movie', 'tmdb': 1, 'progress': 1, 'blocked': 'pris pour un extrait', 'stored': false},
          {'type': 'movie', 'tmdb': 2, 'progress': 1, 'blocked': null, 'stored': true},
          {'type': 'movie', 'tmdb': 3, 'progress': 1},
        ],
      });
      expect(d.map((x) => x.blocked), ['pris pour un extrait', null, null]);
      expect(d.map((x) => x.stored), [false, true, false]);
    });

    test('un rangement refusé garde sa raison', () {
      final out = applyLiveDownloads(
        [_entry(1)],
        const [MaTvDownload(isTv: false, tmdbId: 1, progress: 1, blocked: 'pris pour un extrait')],
        now: now,
      );
      expect(out.single.state, MyRequestState.downloading);
      expect(out.single.blocked, 'pris pour un extrait');
    });

    test('rien à signaler tant qu’une autre saison demandée arrive encore', () {
      final out = applyLiveDownloads(
        [_entry(1, type: 'tv')],
        const [
          MaTvDownload(isTv: true, tmdbId: 1, season: 1, progress: 1, blocked: 'pris pour un extrait'),
          MaTvDownload(isTv: true, tmdbId: 1, season: 2, progress: 0.5),
        ],
        now: now,
      );
      expect(out.single.blocked, isNull);
      expect(out.single.progress, 0.75);
    });

    test('un film déjà rangé est prêt, en tête ; demandé il y a longtemps, après les autres', () {
      const stored = [
        MaTvDownload(isTv: false, tmdbId: 1, progress: 1, stored: true),
        MaTvDownload(isTv: false, tmdbId: 2, progress: 1, stored: true),
      ];
      final out = applyLiveDownloads(
        [
          _entry(9, state: MyRequestState.ready),
          _entry(1, updated: now.subtract(const Duration(days: 1))),
          _entry(2, updated: now.subtract(const Duration(days: 40))),
        ],
        stored,
        now: now,
      );
      expect(out.map((e) => e.media.tmdbId), [1, 9, 2]);
      expect(out.map((e) => e.state).toSet(), {MyRequestState.ready});
    });

    test('une série rangée dans la file n’est pas dite prête : d’autres épisodes peuvent manquer', () {
      final out = applyLiveDownloads(
        [_entry(1, type: 'tv', updated: now.subtract(const Duration(days: 40)))],
        const [MaTvDownload(isTv: true, tmdbId: 1, season: 2, progress: 1, stored: true)],
        now: now,
      );
      expect(out.single.state, MyRequestState.downloading);
      expect(out.single.episodesIn, isTrue);
    });

    test('une saison déjà là ne suffit pas quand une autre est refusée', () {
      final out = applyLiveDownloads(
        [_entry(1, type: 'tv')],
        const [
          MaTvDownload(isTv: true, tmdbId: 1, season: 1, progress: 1, stored: true),
          MaTvDownload(isTv: true, tmdbId: 1, season: 2, progress: 1, blocked: 'pris pour un extrait'),
        ],
        now: now,
      );
      expect(out.single.state, MyRequestState.downloading);
      expect(out.single.blocked, isNotNull);
      expect(out.single.episodesIn, isFalse);
    });

    test('un film à 100 % se cherche dans la bibliothèque ; ni une série, ni la 4K, ni un film en route', () {
      const down = MyRequestState.downloading;
      final film = _entry(1, state: down, progress: 1);
      final all = [
        film,
        _entry(2, state: down, progress: 1, type: 'tv'),
        _entry(3, state: down, progress: 1, is4k: true),
        _entry(4, state: down, progress: 0.9),
      ];
      expect(libraryCandidates(all), [film]);
      final out = promoteInLibrary(all, {for (final e in all) e.key}, now: now);
      expect(out.first.media.tmdbId, 1);
      expect(out.first.state, MyRequestState.ready);
      expect(out.skip(1).map((e) => e.state).toSet(), {down});
    });
  });
}
