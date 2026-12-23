// Quand Ma TV ne répond pas, l'écran dit pourquoi en mots simples, pas
// avec le texte technique de l'erreur.
import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moonfin/data/services/vjod/ma_tv_replay.dart';
import 'package:moonfin/data/services/vjod/replay_keep.dart';
import 'package:moonfin/data/services/vjod/tv_sources.dart';
import 'package:moonfin/data/services/vjod/xtream_catalog.dart';
import 'package:moonfin/util/vjod_log.dart';

const _server = TvSourcesServer(url: 'https://exemple.test/iptv', key: 'K');

/// Une panne de réseau comme http la signale.
final _down = MockClient((req) async => throw http.ClientException('Connection refused', req.url));

void _plain(String text) {
  expect(text, contains('connexion impossible'));
  expect(text, isNot(contains('ClientException')));
  expect(text, isNot(contains('exemple.test')));
}

void main() {
  test('garder une émission : recherche et envoi', () async {
    final found = await ReplayKeep.search('Capital', client: _down, server: _server);
    _plain(found.error);
    _plain(await ReplayKeep.grab(const TrackerRelease(id: 'r', title: 'x'), client: _down, server: _server));
  });

  test('rattraper : garder les prochains épisodes, et la raison notée', () async {
    final replay = MaTvReplay(httpClient: _down, server: _server);
    _plain((await replay.setKeep('Capital', true))!);
    await replay.home();
    _plain(replay.lastError);
  });

  test('l’état du catalogue', () async {
    XtreamCatalog.resetFailuresForTesting();
    addTearDown(XtreamCatalog.resetFailuresForTesting);
    final catalog = XtreamCatalog.maTvUnlessResting(
      const XtreamAccount(portal: 'https://exemple.test/iptv/tv/xc', username: 'vjod', password: 'K'),
    )!;
    await http.runWithClient(catalog.ensureFresh, () => _down);
    expect(XtreamCatalog.status.value, startsWith('Ma TV : échec'));
    _plain(XtreamCatalog.status.value);
  });

  test('chaque sorte de panne a ses mots', () {
    expect(vjodErrorText(TimeoutException('x')), 'pas de réponse à temps');
    expect(vjodErrorText(const FormatException('x')), 'réponse illisible');
    expect(vjodErrorText(StateError('x')), 'erreur inattendue');
    final options = RequestOptions(path: '/');
    expect(vjodErrorText(DioException(requestOptions: options)), 'connexion impossible');
    expect(
      vjodErrorText(DioException(requestOptions: options, type: DioExceptionType.receiveTimeout)),
      'pas de réponse à temps',
    );
  });
}
