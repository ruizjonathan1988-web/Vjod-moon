// Le catalogue Ma TV après une panne : une seule réponse ratée ne l'écarte
// plus une demi-heure, et il revient dès qu'il répond.
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moonfin/data/services/vjod/xtream_catalog.dart';

const _maTv = XtreamAccount(portal: 'https://exemple.test/iptv/tv/xc', username: 'vjod', password: 'k');

void main() {
  setUp(XtreamCatalog.resetFailuresForTesting);
  tearDown(XtreamCatalog.resetFailuresForTesting);

  var up = false;
  var asked = 0;
  final client = MockClient((req) async {
    asked++;
    if (!up) throw http.ClientException('coupure', req.url);
    return http.Response(jsonEncode({'langs': [['FR', 120]]}), 200);
  });
  final start = DateTime(2026, 12, 23, 20);

  Future<T> at<T>(Duration after, Future<T> Function() body) =>
      withClock(Clock.fixed(start.add(after)), () => http.runWithClient(body, () => client));

  /// Demande le catalogue, puis laisse finir la vérification qu'il lance.
  Future<XtreamCatalog?> ask(Duration after) => at(after, () async {
    final catalog = XtreamCatalog.maTvUnlessResting(_maTv);
    await pumpEventQueue();
    return catalog;
  });

  Future<void> firstFailure() async {
    up = false;
    asked = 0;
    await at(Duration.zero, () => XtreamCatalog.maTvUnlessResting(_maTv)!.ensureFresh());
  }

  test('une coupure passagère : Ma TV revient au bout d’une minute', () async {
    await firstFailure();
    expect(await ask(const Duration(seconds: 30)), isNull);
    expect(asked, 1, reason: 'rien de demandé pendant la pause');
    up = true;
    final loaded = XtreamCatalog.loaded.value;
    // Vérifié d'abord, utilisé ensuite.
    expect(await ask(const Duration(seconds: 70)), isNull);
    expect(XtreamCatalog.loaded.value, loaded + 1, reason: 'les pages regardent de nouveau');
    expect(await ask(const Duration(seconds: 71)), isNotNull);
  });

  test('une panne qui dure : essais de plus en plus espacés', () async {
    await firstFailure();
    await ask(const Duration(minutes: 2));
    expect(asked, 2);
    await ask(const Duration(minutes: 4));
    expect(asked, 2);
    await ask(const Duration(minutes: 8));
    expect(asked, 3);
    await ask(const Duration(minutes: 30));
    expect(asked, 3);
    await ask(const Duration(minutes: 39));
    expect(asked, 4);
  });

  test('un autre profil, avec sa clé, n’attend pas', () async {
    await firstFailure();
    const other = XtreamAccount(portal: 'https://exemple.test/iptv/tv/xc', username: 'vjod', password: 'k2');
    expect(await at(Duration.zero, () async => XtreamCatalog.maTvUnlessResting(other)), isNotNull);
    expect(await ask(Duration.zero), isNull);
  });

  test('une seule vérification à la fois', () async {
    await firstFailure();
    await at(const Duration(minutes: 2), () async {
      expect(XtreamCatalog.maTvUnlessResting(_maTv), isNull);
      expect(XtreamCatalog.maTvUnlessResting(_maTv), isNull);
      await pumpEventQueue();
    });
    expect(asked, 2);
  });
}
