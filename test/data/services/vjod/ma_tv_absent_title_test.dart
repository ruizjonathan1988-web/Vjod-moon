// Un titre que Ma TV n'avait pas : redemandé au bout d'un moment, sans la
// questionner à chaque affichage.
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moonfin/data/services/vjod/tv_playlists.dart';
import 'package:moonfin/data/services/vjod/xtream_catalog.dart';

var _n = 0;

/// Un catalogue neuf à chaque essai : une autre clé, un autre catalogue.
XtreamCatalog _catalog() => XtreamCatalog.forPlaylists([
  TvPlaylist(
    id: 'm',
    name: 'Ma TV',
    url: 'https://exemple.test/iptv/tv/xc',
    kind: TvPlaylistKind.xtream,
    username: 'vjod',
    password: 'k${_n++}',
  ),
])!;

void main() {
  late String body;
  late int asked;
  late XtreamCatalog catalog;

  setUp(() {
    body = '{}';
    asked = 0;
    catalog = _catalog();
  });

  void run(void Function(FakeAsync async) test) => http.runWithClient(
    () => fakeAsync(test),
    () => MockClient((_) async {
      asked++;
      return http.Response(body, 200);
    }),
  );

  List<XtreamTitle> look(FakeAsync async) {
    catalog.copiesNow(XtreamKind.movie, '42');
    async.elapse(const Duration(seconds: 1));
    return catalog.copiesNow(XtreamKind.movie, '42');
  }

  final here = jsonEncode({
    '42': [
      {'kind': 'movie', 'id': 7, 'name': 'Le Phare', 'tmdb': '42'},
    ],
  });

  test('arrivé depuis chez Ma TV, le titre apparaît sans relancer l’appli', () {
    run((async) {
      expect(look(async), isEmpty);
      body = here;
      async.elapse(XtreamCatalog.absentFor);
      final loaded = XtreamCatalog.loaded.value;
      expect(look(async).single.id, '7');
      expect(XtreamCatalog.loaded.value, loaded + 1, reason: 'les pages regardent de nouveau');
    });
  });

  test('d’ici là, Ma TV n’est pas questionnée à chaque affichage', () {
    run((async) {
      for (var i = 0; i < 10; i++) {
        look(async);
      }
      expect(asked, 1);
      async.elapse(XtreamCatalog.absentFor);
      look(async);
      look(async);
      expect(asked, 2);
    });
  });

  test('un titre trouvé n’est pas redemandé', () {
    run((async) {
      body = here;
      expect(look(async), hasLength(1));
      async.elapse(XtreamCatalog.absentFor * 3);
      expect(look(async), hasLength(1));
      expect(asked, 1);
    });
  });

  test('une réponse illisible ne fait pas passer le titre pour absent', () {
    run((async) {
      body = '[]';
      expect(look(async), isEmpty);
      body = here;
      look(async);
      expect(look(async), hasLength(1));
    });
  });
}
