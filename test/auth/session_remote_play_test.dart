import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:playback_core/playback_core.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:moonfin/auth/repositories/server_repository.dart';
import 'package:moonfin/auth/repositories/session_repository.dart';
import 'package:moonfin/auth/repositories/user_repository.dart';
import 'package:moonfin/auth/store/authentication_preferences.dart';
import 'package:moonfin/auth/store/authentication_store.dart';
import 'package:moonfin/auth/store/credential_store.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/services/download_notification_service.dart';
import 'package:moonfin/data/services/media_server_client_factory.dart';
import 'package:moonfin/data/services/plugin_sync_service.dart';
import 'package:moonfin/data/services/socket_handler.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/navigation/app_router.dart';
import 'package:moonfin/ui/navigation/destinations.dart';

class _AuthStore extends Fake implements AuthenticationStore {}

class _AuthPrefs extends Fake implements AuthenticationPreferences {}

class _Credentials extends Fake implements CredentialStore {}

class _Sockets extends Fake implements SocketHandler {}

class _Servers extends Fake implements ServerRepository {}

class _Users extends Fake implements UserRepository {}

class _PluginSync extends Fake implements PluginSyncService {}

/// Knows every item asked for, apart from the ones in [missing].
class _Items extends Fake implements ItemsApi {
  final missing = <String>{};
  Map<String, dynamic> extra = const {};

  @override
  Future<Map<String, dynamic>> getItem(
    String itemId, {
    String? mediaSourceId,
    String? fields,
  }) async {
    if (missing.contains(itemId)) throw StateError('not found');
    return {'Id': itemId, 'Type': 'Episode', ...extra};
  }
}

class _Client extends Fake implements MediaServerClient {
  final items = _Items();

  @override
  ItemsApi get itemsApi => items;
}

class _Factory extends Fake implements MediaServerClientFactory {
  _Factory(this.client);

  final _Client client;

  @override
  MediaServerClient? getClientIfExists(String id) => client;
}

class _Notifications extends Fake implements DownloadNotificationService {
  final messages = <String>[];

  @override
  Future<bool> showRemoteMessage({required String text, String? header}) async {
    messages.add(text);
    return true;
  }
}

/// Records what a title sent from elsewhere asked the player for.
class _Player extends Fake implements PlaybackManager {
  String? started;
  bool? audioExplicit;
  bool? subtitleExplicit;
  bool? transcodingAllowed;

  @override
  Future<void> playItems(
    List<dynamic> items, {
    int startIndex = 0,
    Duration startPosition = Duration.zero,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
    String? mediaSourceId,
    bool audioSelectionExplicit = false,
    bool subtitleSelectionExplicit = false,
    bool enableDirectPlay = true,
    bool enableDirectStream = true,
    bool enableTranscoding = true,
    bool autoPlay = true,
    bool carryTrackSelections = false,
  }) async {
    started = (items[startIndex] as AggregatedItem).id;
    audioExplicit = audioSelectionExplicit;
    subtitleExplicit = subtitleSelectionExplicit;
    transcodingAllowed = enableTranscoding;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Player player;
  late _Client client;
  late _Notifications notifications;
  late SessionRepository session;

  setUp(() async {
    await GetIt.instance.reset();
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    player = _Player();
    client = _Client();
    notifications = _Notifications();
    GetIt.instance
      ..registerSingleton<PlaybackManager>(player)
      ..registerSingleton<UserPreferences>(UserPreferences(store))
      ..registerSingleton<DownloadNotificationService>(notifications);
    session = SessionRepository(
      _AuthStore(),
      _AuthPrefs(),
      _Credentials(),
      _Factory(client),
      _Sockets(),
      _Servers(),
      _Users(),
      _PluginSync(),
    )..useServerForTest('server');
  });

  tearDown(() => GetIt.instance.reset());

  test('la langue et les sous-titres envoyés sont un choix', () async {
    await session.handleRemoteCommandForTest(
      const PlayMessage(
        itemIds: ['e1'],
        audioStreamIndex: 2,
        subtitleStreamIndex: -1,
      ),
    );

    expect(player.audioExplicit, isTrue);
    expect(player.subtitleExplicit, isTrue);
  });

  test('sans piste envoyée, cet appareil garde ses préférences', () async {
    await session.handleRemoteCommandForTest(
      const PlayMessage(itemIds: ['e1']),
    );

    expect(player.audioExplicit, isFalse);
    expect(player.subtitleExplicit, isFalse);
  });

  test('un titre illisible avant ne décale pas l’épisode demandé', () async {
    client.items.missing.add('e1');
    await session.handleRemoteCommandForTest(
      const PlayMessage(itemIds: ['e1', 'e2', 'e3'], startIndex: 1),
    );

    expect(player.started, 'e2');
  });

  test('le titre demandé ne se charge pas : c’est dit, rien ne part', () async {
    client.items.missing.add('e1');
    await session.handleRemoteCommandForTest(
      const PlayMessage(itemIds: ['e1', 'e2']),
    );

    expect(player.started, isNull);
    expect(notifications.messages, [contains('n’a pas pu être chargé')]);
  });

  test('un enregistrement peut être converti, comme un film', () async {
    await GetIt.instance<UserPreferences>().set(
      UserPreferences.liveTvDirectPlayEnabled,
      true,
    );
    client.items.extra = {'ChannelId': 'tf1', 'TimerId': 't'};
    await session.handleRemoteCommandForTest(
      const PlayMessage(itemIds: ['e1']),
    );

    expect(player.transcodingAllowed, isTrue);
  });

  testWidgets('un jeu est ouvert : la partie reste, le film envoyé attend', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: appRouter.routerDelegate.navigatorKey,
        // L'appli enveloppe ses pages de la même façon : ses messages passent
        // au-dessus de tout.
        builder: (_, child) =>
            Overlay(initialEntries: [OverlayEntry(builder: (_) => child!)]),
        locale: const Locale('fr'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const SizedBox.expand(),
      ),
    );
    await appRouter.routerDelegate.setNewRoutePath(
      appRouter.configuration.findMatch(
        Uri.parse(Destinations.localGamePlayerOf('mario')),
      ),
    );

    await session.handleRemoteCommandForTest(
      const PlayMessage(itemIds: ['e1']),
    );
    await tester.pump(const Duration(milliseconds: 500));

    expect(player.started, isNull);
    expect(find.textContaining('Un jeu est ouvert'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });
}
