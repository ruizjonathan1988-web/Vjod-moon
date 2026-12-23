// Plusieurs profils sur le même appareil : chacun a son droit et sa clé, dès
// le changement de profil.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/auth/models/user.dart';
import 'package:moonfin/auth/repositories/session_repository.dart';
import 'package:moonfin/auth/repositories/user_repository.dart';
import 'package:moonfin/data/services/vjod/ma_tv.dart';
import 'package:moonfin/data/services/vjod/provider_catalog_access.dart';
import 'package:moonfin/data/services/vjod/provider_catalog_refresher.dart';
import 'package:moonfin/data/services/vjod/tv_sources.dart';
import 'package:moonfin/data/services/vjod/xtream_catalog.dart';
import 'package:moonfin/preference/seerr_preferences.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Session extends Mock implements SessionRepository {}

class _Client extends Mock implements MediaServerClient {}

class _Users extends Mock implements UsersApi {}

class _User extends Fake implements PrivateUser {
  _User(this.id);

  @override
  final String id;
}

void main() {
  late _Session session;
  late _Client client;
  late _Users users;
  var profile = 'u-lea';

  setUp(() async {
    profile = 'u-lea';
    SharedPreferences.setMockInitialValues({});
    await GetIt.instance.reset();
    final store = PreferenceStore();
    await store.init();
    session = _Session();
    when(() => session.activeUserId).thenAnswer((_) => profile);
    client = _Client();
    users = _Users();
    when(() => client.baseUrl).thenReturn('https://exemple.test');
    when(() => client.userId).thenAnswer((_) => profile);
    when(() => client.usersApi).thenReturn(users);
    GetIt.instance
      ..registerSingleton<SeerrPreferences>(SeerrPreferences(store, session))
      ..registerSingleton<MediaServerClient>(client);
    await saveTvSourcesServer(const TvSourcesServer(url: 'https://exemple.test/iptv', key: 'MAISON'));
  });

  test('le droit de regarder les chaînes suit le profil', () async {
    when(() => users.getCurrentUser()).thenAnswer(
      (_) async => ServerUser(id: profile, name: profile, policy: UserPolicy(enableLiveTvAccess: profile == 'u-lea')),
    );
    expect(await MaTvAccess.allowed(), isTrue);
    profile = 'u-tom';
    expect(await MaTvAccess.allowed(), isFalse);
    profile = 'u-lea';
    expect(await MaTvAccess.allowed(), isTrue);
    verify(() => users.getCurrentUser()).called(2);
  });

  test('chaque profil reçoit sa clé sans attendre celle du précédent', () async {
    final asked = <String>[];
    final maTv = MockClient((req) async {
      final token = jsonDecode(req.body)['token'] as String;
      asked.add(token);
      return http.Response(jsonEncode({'key': 'cle-$token'}), 200);
    });
    expect(await enrollMaTv(token: 'lea', client: maTv), isTrue);
    profile = 'u-tom';
    expect(await enrollMaTv(token: 'tom', client: maTv), isTrue);
    expect(TvSourcesClient().server!.key, 'cle-tom');
    // Le même profil ne redemande pas à chaque fois.
    expect(await enrollMaTv(token: 'tom', client: maTv), isFalse);
    expect(asked, ['lea', 'tom']);
  });

  test('Ma TV absente un instant : la clé est redemandée à la prochaine occasion', () async {
    profile = 'u-ana';
    final down = MockClient((_) async => http.Response('erreur', 502));
    expect(await enrollMaTv(token: 'ana', client: down), isFalse);
    final back = MockClient((_) async => http.Response(jsonEncode({'key': 'cle-ana'}), 200));
    expect(await enrollMaTv(token: 'ana', client: back), isTrue);
  });

  test('sans autre source, Ma TV reste le catalogue même après une panne', () async {
    XtreamCatalog.resetFailuresForTesting();
    addTearDown(XtreamCatalog.resetFailuresForTesting);
    final down = MockClient((req) async => throw http.ClientException('coupure', req.url));
    await http.runWithClient(() => currentProviderCatalog()!.ensureFresh(), () => down);
    expect(XtreamCatalog.status.value, contains('échec'));
    expect(currentProviderCatalog()?.isMaTv, isTrue);
  });

  test('une réponse arrivée après le changement de profil est laissée', () async {
    profile = 'u-max';
    final gate = Completer<void>();
    final maTv = MockClient((_) async {
      await gate.future;
      return http.Response(jsonEncode({'key': 'cle-max'}), 200);
    });
    final pending = enrollMaTv(token: 'max', client: maTv);
    profile = 'u-zoe';
    gate.complete();
    expect(await pending, isFalse);
    expect(TvSourcesClient().server!.key, 'MAISON');
  });

  test('le changement de profil lance la mise à jour, une fois', () async {
    final repo = UserRepository()..setCurrentUser(_User('u-lea'));
    var changes = 0;
    final sub = ProviderCatalogRefresher.followProfiles(repo, () => changes++);
    addTearDown(sub.cancel);
    repo.setCurrentUser(_User('u-lea'));
    repo.setCurrentUser(null);
    await pumpEventQueue();
    expect(changes, 0);
    repo.setCurrentUser(_User('u-tom'));
    repo.setCurrentUser(_User('u-tom'));
    await pumpEventQueue();
    expect(changes, 1);
  });
}
