// Une session Seerr expirée n'est pas « jamais connecté » : « Ma liste » doit
// pouvoir le dire.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/auth/repositories/session_repository.dart';
import 'package:moonfin/data/repositories/seerr_repository.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Session extends Mock implements SessionRepository {}

class _Client extends Mock implements MediaServerClient {}

void main() {
  late HttpServer server;
  late SeerrRepository repo;
  late bool signedIn;

  setUp(() async {
    signedIn = true;
    server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((request) {
      request.response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'enabled': true, 'authenticated': signedIn, 'success': true}))
        ..close();
    });
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    final session = _Session();
    when(() => session.activeUserId).thenReturn('jon');
    final client = _Client();
    when(() => client.baseUrl).thenReturn('http://127.0.0.1:${server.port}');
    when(() => client.accessToken).thenReturn('jeton');
    repo = SeerrRepository(store, session, client);
  });
  tearDown(() => server.close(force: true));

  test('connecté, puis session expirée : elle est dite perdue', () async {
    await repo.ensureInitialized();
    expect((repo.isAvailable, repo.signInLost), (true, false));
    signedIn = false;
    await repo.ensureInitialized(force: true);
    expect((repo.isAvailable, repo.signInLost), (false, true));
  });

  test('jamais connecté : rien de perdu', () async {
    signedIn = false;
    await repo.ensureInitialized();
    expect(repo.signInLost, isFalse);
  });

  test('déconnecté exprès : rien de perdu', () async {
    await repo.ensureInitialized();
    signedIn = false;
    await repo.logoutMoonfin();
    await repo.ensureInitialized(force: true);
    expect(repo.signInLost, isFalse);
  });
}
