import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:clock/clock.dart';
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

  /// Le profil gardé par le serveur ; [profileStatus] quand il ne se lit pas.
  Map<String, dynamic> profile = {};
  int? profileStatus;

  /// Ce qu'il répond aux réglages envoyés quand il les refuse.
  int? sendStatus;

  /// Les profils envoyés par l'appareil.
  final sentProfiles = <Map<String, dynamic>>[];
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
    if (path.contains('/Settings/Resolved/') && profileStatus != null) {
      return ResponseBody.fromString('', profileStatus!);
    }
    if (options.method == 'POST' && path.contains('/Settings/Profile/')) {
      final refused = sendStatus;
      if (refused != null) return ResponseBody.fromString('', refused);
      final sent = jsonDecode(jsonEncode(options.data)) as Map<String, dynamic>;
      sentProfiles.add(sent['profile'] as Map<String, dynamic>);
    }
    final Map<String, dynamic> body;
    if (path.endsWith('/Moonfin/Ping')) {
      body = {'installed': true, 'settingsSyncEnabled': true};
    } else if (path.contains('/Settings/Resolved/')) {
      body = profile;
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
  late PreferenceStore store;
  late UserPreferences prefs;
  late PluginSyncService service;
  late _MockClient client;
  late bool seerrSignedIn;

  int read() =>
      plugin.requests.indexWhere((r) => r.contains('/Settings/Resolved/'));
  int sent() => plugin.requests.indexWhere(
    (r) => r.startsWith('POST') && r.contains('/Settings/Profile/'),
  );

  PluginSyncService newService() =>
      PluginSyncService(prefs, store, dio: Dio()..httpClientAdapter = plugin);

  /// VJOD fermé puis rouvert, sur le même appareil.
  Future<void> restart() async {
    service.dispose();
    service = newService();
    plugin.sentProfiles.clear();
    await service.syncOnLogin(client, serverId: 'srv1');
    await pumpEventQueue();
  }

  /// Le temps qu'un changement soit pris en compte (une seconde).
  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 1400));

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'pref_last_server_id': 'srv1',
      'pref_last_user_id': 'user1',
    });
    store = PreferenceStore();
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
    service = newService();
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

  test('un réglage changé pendant le silence est gardé, puis envoyé', () async {
    final before = prefs.homeSectionsConfig;
    // Un autre appareil a changé la mise au point des cartes.
    plugin.profile = {
      'fullScreenRows': false,
      'cardFocusExpansion': false,
      'homeSections': [for (final c in before) c.toJson()],
    };
    final hidden = before.firstWhere((c) => c.enabled).stableId;
    await prefs.set(UserPreferences.fullScreenRows, true);
    await prefs.setHomeSectionsConfig([
      for (final c in before)
        c.stableId == hidden ? c.copyWith(enabled: false) : c,
    ]);

    plugin.status = null;
    await service.askAgain(client);
    await pumpEventQueue();

    expect(prefs.get(UserPreferences.fullScreenRows), isTrue);
    expect(
      prefs.homeSectionsConfig.firstWhere((c) => c.stableId == hidden).enabled,
      isFalse,
    );
    // Le reste vient du serveur, et rien de vieux ne lui est renvoyé.
    expect(prefs.get(UserPreferences.cardFocusExpansion), isFalse);
    expect(sent(), greaterThan(read()));
    expect(read(), greaterThanOrEqualTo(0));
    for (final profile in plugin.sentProfiles) {
      expect(profile['fullScreenRows'], isTrue);
      expect(profile['cardFocusExpansion'], isFalse);
    }
  });

  test('sans changement ici, le profil du serveur s’applique', () async {
    plugin.profile = {'fullScreenRows': true, 'cardFocusExpansion': false};
    plugin.status = null;
    await service.askAgain(client);

    expect(prefs.get(UserPreferences.fullScreenRows), isTrue);
    expect(prefs.get(UserPreferences.cardFocusExpansion), isFalse);
  });

  group('un réglage jamais envoyé, appli fermée entre-temps', () {
    test('module muet : il reste, puis il part, et le reste vient du serveur', () async {
      await prefs.set(UserPreferences.fullScreenRows, true);
      await settle();
      await restart();
      expect(service.answeredAt, isNull, reason: 'toujours muet');

      // Un autre appareil a changé la mise au point des cartes.
      plugin
        ..status = null
        ..profile = {'fullScreenRows': false, 'cardFocusExpansion': false};
      await restart();

      expect(prefs.get(UserPreferences.fullScreenRows), isTrue);
      expect(prefs.get(UserPreferences.cardFocusExpansion), isFalse);
      expect(plugin.sentProfiles.single['fullScreenRows'], isTrue);
      expect(plugin.sentProfiles.single['cardFocusExpansion'], isFalse);

      // Envoyé : un changement fait ailleurs depuis s'applique ici.
      plugin.profile = {'fullScreenRows': false, 'cardFocusExpansion': false};
      await restart();
      expect(prefs.get(UserPreferences.fullScreenRows), isFalse);
      expect(plugin.sentProfiles, isEmpty);
    });

    test('envoi raté : pareil', () async {
      plugin.status = null;
      await service.askAgain(client);
      await pumpEventQueue();
      plugin.sendStatus = 500;
      await prefs.set(UserPreferences.fullScreenRows, true);
      await settle();

      plugin
        ..sendStatus = null
        ..profile = {'fullScreenRows': false, 'cardFocusExpansion': false};
      await restart();
      expect(prefs.get(UserPreferences.fullScreenRows), isTrue);
      expect(prefs.get(UserPreferences.cardFocusExpansion), isFalse);
      expect(plugin.sentProfiles.single['fullScreenRows'], isTrue);
      expect(plugin.sentProfiles.single['cardFocusExpansion'], isFalse);
    });

    test('plus de trente jours après, le serveur a raison', () async {
      await prefs.set(UserPreferences.fullScreenRows, true);
      await settle();

      plugin
        ..status = null
        ..profile = {'fullScreenRows': false};
      await withClock(
        Clock.fixed(DateTime.now().add(const Duration(days: 31))),
        restart,
      );
      expect(prefs.get(UserPreferences.fullScreenRows), isFalse);
      expect(plugin.sentProfiles, isEmpty);
    });

    test('une autre personne n\'en hérite pas, la première le retrouve', () async {
      Future<void> signIn(String user) async {
        await prefs.set(UserPreferences.lastUserId, user);
        when(() => client.accessToken).thenReturn('token-$user');
        await prefs.set(UserPreferences.pluginSyncEnabled, true);
        await restart();
      }

      await prefs.set(UserPreferences.fullScreenRows, true);
      await settle();

      plugin
        ..status = null
        ..profile = {'fullScreenRows': true};
      await signIn('user2');
      expect(prefs.get(UserPreferences.fullScreenRows), isTrue);
      expect(plugin.sentProfiles, isEmpty);

      plugin.profile = {'fullScreenRows': false};
      await signIn('user1');
      expect(prefs.get(UserPreferences.fullScreenRows), isTrue);
      expect(plugin.sentProfiles.single['fullScreenRows'], isTrue);
    });
  });

  test('après un envoi raté, le suivant relit d’abord le serveur', () async {
    plugin.status = null;
    await service.askAgain(client);
    await pumpEventQueue();
    plugin.sendStatus = 500;
    await prefs.set(UserPreferences.fullScreenRows, true);
    await settle();

    plugin
      ..sendStatus = null
      ..profile = {'fullScreenRows': false, 'cardFocusExpansion': false}
      ..sentProfiles.clear();
    final trailers = !prefs.get(UserPreferences.detailTrailersExternal);
    await prefs.set(UserPreferences.detailTrailersExternal, trailers);
    await settle();

    final sent = plugin.sentProfiles.single;
    expect(sent['fullScreenRows'], isTrue);
    expect(sent['detailTrailersExternal'], trailers);
    expect(sent['cardFocusExpansion'], isFalse);
  });

  test('des réglages refusés partent dans les signalements, une fois', () async {
    plugin.status = null;
    await service.askAgain(client);
    await pumpEventQueue();
    // La première synchronisation envoie déjà un profil.
    plugin
      ..sentProfiles.clear()
      ..sendStatus = 507;
    for (final expanded in [true, false, true]) {
      await prefs.set(UserPreferences.fullScreenRows, expanded);
      await settle();
    }
    expect(plugin.sentProfiles, isEmpty);
    expect(
      (await MaTvReports.instance.pending()).single.message,
      contains('refusés par le serveur (507)'),
    );
    expect(
      await service.pushSettingsForProfile(
        client,
        profile: service.syncProfile,
        force: true,
      ),
      507,
    );

    plugin.sendStatus = null;
    expect(
      await service.pushSettingsForProfile(
        client,
        profile: service.syncProfile,
        force: true,
      ),
      isNull,
    );
    expect(plugin.sentProfiles, isNotEmpty);
  });

  test('Jellyfin arrêté derrière son nginx : pas une réponse, pas un refus', () async {
    plugin.status = null;
    await service.askAgain(client);
    await pumpEventQueue();
    for (final stopped in [502, 503, 504]) {
      plugin.sendStatus = stopped;
      expect(
        await service.pushSettingsForProfile(
          client,
          profile: service.syncProfile,
          force: true,
        ),
        0,
      );
    }
    await pumpEventQueue();
    expect(await MaTvReports.instance.pending(), isEmpty);
  });

  test('un profil illisible part dans les signalements, une fois', () async {
    plugin
      ..status = null
      ..profileStatus = 500;
    Future<List<MaTvReport>> reports() async {
      await pumpEventQueue();
      return MaTvReports.instance.pending();
    }

    for (var ask = 1; ask < 5; ask++) {
      await service.askAgain(client);
    }
    expect(await reports(), isEmpty);
    for (var ask = 5; ask < 12; ask++) {
      await service.askAgain(client);
    }
    expect((await reports()).single.message, contains('illisibles : 500'));
    expect(sent(), -1, reason: 'rien ne part avant d’avoir lu');
  });

  test('un profil qui ne s’applique pas dit sa vraie raison', () async {
    plugin
      ..status = null
      ..profile = {
        'mdblistRatingSources': [1],
      };
    for (var ask = 0; ask < 8; ask++) {
      await service.askAgain(client);
    }
    await pumpEventQueue();
    expect(service.pluginAvailable, isTrue, reason: 'il a répondu');
    expect(
      (await MaTvReports.instance.pending()).single.message,
      contains('ne s’appliquent pas'),
    );
    expect(sent(), -1);
  });

  test('un serveur qui n’a jamais eu le module n’est pas signalé', () async {
    await prefs.set(
      UserPreferences.pluginSyncInitializedForServer('srv1'),
      false,
    );
    plugin.status = 500;
    for (var ask = 0; ask < 5; ask++) {
      await service.askAgain(client);
    }
    expect(service.answeredAt, isNotNull);
    await pumpEventQueue();
    expect(await MaTvReports.instance.pending(), isEmpty);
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
