import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moonfin/data/services/vjod/iptv_progress.dart';
import 'package:moonfin/data/services/vjod/iptv_subtitles.dart';
import 'package:moonfin/data/services/vjod/ma_tv.dart';
import 'package:moonfin/data/services/vjod/tv_sources.dart';

const _srt = '1\n00:00:01,000 --> 00:00:03,500\nBonjour\nà tous\n\n'
    '2\n00:00:03,000 --> 00:00:05,000\nПривет\n\n'
    '3\n01:00:00,250 --> 01:00:01,000\nFin\n';

void main() {
  const server = TvSourcesServer(url: 'https://h.example/checker', key: 'KEY');
  const episode = IptvWatch(kind: 'series', id: '7', name: 'Lupin', tmdb: '96677', season: 1, episode: 2);

  IptvSubtitles answering(Object? body, {int code = 200, void Function(Uri)? seen}) => IptvSubtitles(
    maTv: MaTvClient(server: server),
    httpClient: MockClient((r) async {
      seen?.call(r.url);
      return http.Response.bytes(utf8.encode(jsonEncode(body)), code);
    }),
  );

  test('les répliques, à la bonne seconde', () {
    final cues = SubtitleCues.parse(_srt);
    expect(cues.all, hasLength(3));
    expect(cues.textAt(Duration.zero), '');
    expect(cues.textAt(const Duration(milliseconds: 1000)), 'Bonjour\nà tous');
    expect(cues.textAt(const Duration(milliseconds: 3200)), 'Bonjour\nà tous\nПривет');
    expect(cues.textAt(const Duration(milliseconds: 3500)), 'Привет');
    expect(cues.textAt(const Duration(seconds: 5)), '');
    expect(cues.textAt(const Duration(hours: 1, milliseconds: 300)), 'Fin');
    expect(cues.textAt(const Duration(seconds: -1)), '');
    expect(SubtitleCues.parse('n\'importe quoi').all, isEmpty);
  });

  test('la demande dit quel épisode, et la réponse dit s\'il y en a d\'autres', () async {
    late Uri asked;
    final sub = await answering({'srt': _srt, 'pick': 2, 'more': true}, seen: (u) => asked = u)
        .fetch(episode, 'ru', pick: 1, duration: const Duration(minutes: 42));
    expect(asked.path, '/checker/tv/api/vod/subs');
    expect(asked.queryParameters, {
      'kind': 'series', 'id': '7', 'lang': 'ru', 'tmdb': '96677', 'name': 'Lupin',
      'season': '1', 'episode': '2', 'pick': '1', 'dur': '2520', 'k': 'KEY',
    });
    expect((sub.lang, sub.pick, sub.more, sub.cues.all.length), ('ru', 2, true, 3));
  });

  test('menu ouvert : la recherche part, et une panne se tait', () async {
    late Uri asked;
    await answering({'ok': true}, seen: (u) => asked = u).warm(episode, 'fr');
    expect(asked.path, '/checker/tv/api/vod/subs_warm');
    expect(asked.queryParameters['lang'], 'fr');
    expect(asked.queryParameters['episode'], '2');
    await answering({}, code: 404).warm(episode, 'fr');
    await IptvSubtitles(
      maTv: MaTvClient(server: server),
      httpClient: MockClient((_) async => throw http.ClientException('coupé')),
    ).warm(episode, 'fr');
  });

  test('la réplique en cours, sinon la dernière d\'avant', () {
    final cues = SubtitleCues.parse(_srt);
    expect(cues.indexAt(Duration.zero), 0);
    expect(cues.indexAt(const Duration(seconds: 4)), 1);
    expect(cues.indexAt(const Duration(minutes: 5)), 1);
    expect(cues.indexAt(const Duration(hours: 3)), 2);
  });

  test('sans sous-titre, la raison donnée par Ma TV', () async {
    Future<String> problem(IptvSubtitles s) async {
      try {
        await s.fetch(episode, 'fr');
      } on IptvSubtitleProblem catch (e) {
        return e.message;
      }
      return '';
    }

    expect(await problem(answering({'error': 'Aucun sous-titre'})), 'Aucun sous-titre');
    expect(await problem(answering({}, code: 404)), contains('mise à jour'));
    expect(await problem(answering({}, code: 500)), contains('pas répondu'));
    expect(await problem(answering({'srt': ''})), contains('vide'));
  });
}
