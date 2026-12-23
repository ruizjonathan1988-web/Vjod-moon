import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/auth/repositories/session_repository.dart';
import 'package:moonfin/data/repositories/seerr_repository.dart';
import 'package:moonfin/data/services/plugin_sync_service.dart';
import 'package:moonfin/data/services/vjod/ma_tv_reports.dart';
import 'package:moonfin/preference/seerr_preferences.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockClient extends Mock implements MediaServerClient {}

class _MockSessionRepository extends Mock implements SessionRepository {}

class _MockSeerrRepository extends Mock implements SeerrRepository {}

/// Le module du serveur : [status] tant qu'il ne répond pas (404 : absent).
class _Plugin implements HttpClientAdapter {
  int? status;
  final requests = <String>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    requests.add('${options.method} $path');
    final silent = status;
    if (silent != null) return ResponseBody.fromString('', silent);
    if (path.endsWith('/Moonfin/Settings/Stream')) {
      return Completer<ResponseBody>().future;
    }
    final Map<String, dynamic> body;
    if (path.endsWith('/Moonfin/Ping')) {
      body = {'installed': true, 'settingsSyncEnabled': true};
    } else if (path.contains('/Moonfin/Settings/')) {
      body = {};
    } else {
      return ResponseBody.fromString('', 404);
    }
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Plugin plugin;
  late UserPreferences prefs;
  late PluginSyncService service;
  late _MockClient client;
  late bool seerrSignedIn;

  int read() =>
      plugin.requests.indexWhere((r) => r.contains('/Settings/Resolved/'));
  int sent() => plugin.requests.indexWhere(
    (r) => r.startsWith('POST') && r.contains('/Settings/Profile/'),
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({'pref_last_server_id': 'srv1'});
    final store = PreferenceStore();
    await store.init();
    prefs = UserPreferences(store);

    final session = _MockSessionRepository();
    when(() => session.activeUserId).thenReturn('user1');
    GetIt.instance.registerSingleton<SeerrPreferences>(
      SeerrPreferences(store, session),
    );

    client = _MockClient();
    when(() => client.baseUrl).thenReturn('http://plugin.test');
    when(() => client.accessToken).thenReturn('token');
    when(() => client.serverType).thenReturn(ServerType.jellyfin);
    when(() => client.deviceInfo).thenReturn(
      const DeviceInfo(
        id: 'dev1',
        name: 'test',
        appName: 'moonfin',
        appVersion: '0.0.0',
      ),
    );
    GetIt.instance.registerSingleton<MediaServerClient>(client);

    final seerr = _MockSeerrRepository();
    seerrSignedIn = false;
    when(
      () => seerr.ensureInitialized(force: any(named: 'force')),
    ).thenAnswer((_) async {});
    when(() => seerr.isAvailable).thenAnswer((_) => seerrSignedIn);
    when(
      () => seerr.bootstrapMoonfinSso(
        jellyfinBaseUrl: any(named: 'jellyfinBaseUrl'),
        jellyfinToken: any(named: 'jellyfinToken'),
        username: any(named: 'username'),
        password: any(named: 'password'),
      ),
    ).thenAnswer((_) async => seerrSignedIn = true);
    GetIt.instance.registerLazySingletonAsync<SeerrRepository>(
      () async => seerr,
    );

    // Un appareil déjà réglé, qui s'allume avant que le module réponde.
    plugin = _Plugin()..status = 503;
    service = PluginSyncService(
      prefs,
      store,
      dio: Dio()..httpClientAdapter = plugin,
    );
    await prefs.set(UserPreferences.pluginSyncEnabled, true);
    await prefs.set(
      UserPreferences.pluginSyncInitializedForServer('srv1'),
      true,
    );
    await service.syncOnLogin(client, serverId: 'srv1');
    expect(service.answeredAt, isNull);
    plugin.requests.clear();
  });

  tearDown(() async {
    service.dispose();
    await GetIt.instance.reset();
  });

  test('au retour du module, son profil est relu avant tout envoi', () async {
    plugin.status = null;
    expect(await service.askAgain(client), isTrue, reason: 'Seerr est revenu');
    expect(service.pluginAvailable, isTrue);
    await prefs.set(UserPreferences.use24HourClock, false);
    await service.pushSettings(client);

    expect(read(), greaterThanOrEqualTo(0));
    expect(sent(), greaterThan(read()));

    // Tout est su : plus rien à redemander.
    plugin.requests.clear();
    expect(await service.askAgain(client), isFalse);
    expect(plugin.requests, isEmpty);
  });

  test('la connexion à Seerr n’envoie pas les réglages d’avant', () async {
    plugin.status = null;
    expect(await service.configureSeerr(client), isTrue);

    expect(sent(), greaterThan(read()));
    expect(read(), greaterThanOrEqualTo(0));
  });

  test('tant que le profil du serveur n’est pas lu, rien ne part', () async {
    plugin.status = null;
    await service.refreshAvailability(client);
    expect(service.pluginAvailable, isTrue);

    await service.pushSettings(client);
    expect(sent(), -1);
  });

  test('un module absent est reconnu à la deuxième fois, et revient', () async {
    plugin.status = 404;
    await service.askAgain(client);
    expect(service.answeredAt, isNull, reason: 'il démarre peut-être');

    var told = 0;
    service.addListener(() => told++);
    await service.askAgain(client);
    expect(service.answeredAt, isNotNull);
    expect(service.pluginAvailable, isFalse);
    expect(told, greaterThan(0));
    await pumpEventQueue();
    expect(
      (await MaTvReports.instance.pending()).single.message,
      contains('404'),
    );

    await service.askAgain(client);
    expect(service.answeredAt, isNotNull);

    plugin.status = null;
    await service.askAgain(client);
    expect(service.pluginAvailable, isTrue);
  });

  test('un module en panne garde ses rangées une dizaine de minutes', () async {
    for (var ask = 1; ask < 5; ask++) {
      await service.askAgain(client);
      expect(service.answeredAt, isNull);
    }
    await service.askAgain(client);
    expect(service.answeredAt, isNotNull);
    expect(service.pluginAvailable, isFalse);
  });
}
