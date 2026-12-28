// Bibliothèque ouverte pendant une panne du serveur : la liste gardée sur
// l'appareil reste affichée, l'écran le dit, et « Réessayer » s'atteint à la
// télécommande.
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/data/repositories/mdblist_repository.dart';
import 'package:moonfin/data/services/background_service.dart';
import 'package:moonfin/data/services/media_server_client_factory.dart';
import 'package:moonfin/data/services/vjod/vjod_snapshots.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/preference_constants.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/navigation/route_lifecycle_observer.dart';
import 'package:moonfin/ui/screens/browse/library_browse_screen.dart';
import 'package:moonfin/ui/screens/browse/library_old_list_notice.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeItemsApi extends Fake implements ItemsApi {
  /// La panne, ou null quand le serveur répond.
  Object? failure;
  int lists = 0;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #getItem) {
      return Future<Map<String, dynamic>>.value({'Name': 'Films', 'CollectionType': 'movies'});
    }
    if (invocation.memberName == #getItems) {
      lists++;
      if (failure case final failure?) return Future<Map<String, dynamic>>.error(failure);
      return Future<Map<String, dynamic>>.value({
        'TotalRecordCount': 3,
        'Items': [
          for (final id in ['Alien', 'Brazil', 'Casino']) {'Id': id, 'Name': id, 'Type': 'Movie'},
        ],
      });
    }
    return super.noSuchMethod(invocation);
  }
}

class _FakeImageApi extends Fake implements ImageApi {}

class _FakeClient extends Fake implements MediaServerClient {
  _FakeClient(this.itemsApi);

  @override
  final ItemsApi itemsApi;

  @override
  final ImageApi imageApi = _FakeImageApi();

  @override
  String get baseUrl => 'http://server';

  @override
  String? get userId => 'user';
}

class _FakeClientFactory extends Fake implements MediaServerClientFactory {
  _FakeClientFactory(this.client);

  final MediaServerClient client;

  @override
  MediaServerClient clientForServerOrActive(String? serverId) => client;
}

class _FakeBackground extends Fake implements BackgroundService {
  @override
  Stream<String?> get backgroundStream => const Stream.empty();

  @override
  String? get currentUrl => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeMdbList extends Fake implements MdbListRepository {}

void main() {
  late _FakeItemsApi api;
  late Directory saved;

  setUp(() async {
    await GetIt.instance.reset();
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    api = _FakeItemsApi();
    final client = _FakeClient(api);
    GetIt.instance
      ..registerSingleton<UserPreferences>(UserPreferences(store))
      ..registerSingleton<MediaServerClient>(client)
      ..registerSingleton<MediaServerClientFactory>(_FakeClientFactory(client))
      ..registerSingleton<BackgroundService>(_FakeBackground())
      ..registerSingleton<MdbListRepository>(_FakeMdbList());
    saved = Directory.systemTemp.createTempSync('vjod_lists');
    VjodSnapshots.directoryForTests = saved;
  });

  tearDown(() async {
    PlatformDetection.setTvMode(false);
    VjodSnapshots.directoryForTests = null;
    // La page est gardée sans qu'on l'attende : son écriture peut encore être
    // en cours et empêcher d'effacer le dossier.
    for (var tries = 0; ; tries++) {
      try {
        saved.deleteSync(recursive: true);
        break;
      } on FileSystemException {
        if (tries == 100) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }
    await GetIt.instance.reset();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> open(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      locale: const Locale('fr'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      navigatorObservers: [routeLifecycleObserver],
      home: const LibraryBrowseScreen(libraryId: 'films'),
    ));
    await settle(tester);
  }

  final down = DioException(
    requestOptions: RequestOptions(path: '/Items'),
    type: DioExceptionType.connectionError,
  );

  for (final (name, size) in [
    ('télé', const Size(1150, 647)),
    ('téléphone', const Size(400, 850)),
    ('Fold fermé', const Size(360, 640)),
  ]) {
    testWidgets('$name : la panne est dite, la liste reste, « Réessayer » la remet à jour', (tester) async {
      PlatformDetection.setTvMode(name == 'télé');
      await open(tester, size);
      expect(find.byType(LibraryOldListNotice), findsNothing);

      api.failure = down;
      await open(tester, size);
      expect(find.textContaining('Le serveur ne répond pas'), findsOneWidget);
      expect(find.textContaining('Alien'), findsWidgets);
      expect(tester.takeException(), isNull);

      final before = api.lists;
      await tester.tap(find.text('Réessayer'));
      await settle(tester);
      expect(api.lists, greaterThan(before));
      expect(find.text('Réessayer'), findsOneWidget, reason: 'toujours en panne');

      api.failure = null;
      await tester.tap(find.text('Réessayer'));
      await settle(tester);
      expect(find.byType(LibraryOldListNotice), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });
  }

  testWidgets('télécommande : atteint depuis la liste, quitté des deux côtés, rien de perdu ensuite', (tester) async {
    PlatformDetection.setTvMode(true);
    await open(tester, const Size(1150, 647));
    api.failure = down;
    await open(tester, const Size(1150, 647));
    String? focused() => FocusManager.instance.primaryFocus?.debugLabel;

    // Du haut de l'écran vers la liste, puis de la liste vers le bouton.
    for (var i = 0; i < 6 && !(focused()?.startsWith('grid_item') ?? false); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await settle(tester);
    }
    expect(focused(), startsWith('grid_item'));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await settle(tester);
    expect(focused(), 'library_old_list_retry');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await settle(tester);
    expect(focused(), startsWith('grid_item'));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await settle(tester);
    expect(focused(), isNot('library_old_list_retry'));
    expect(focused(), isNot(startsWith('grid_item')));

    for (var i = 0; i < 6 && !(focused()?.startsWith('grid_item') ?? false); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await settle(tester);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await settle(tester);
    expect(focused(), 'library_old_list_retry');
    api.failure = null;
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await settle(tester);
    expect(find.byType(LibraryOldListNotice), findsNothing);
    expect(focused(), startsWith('grid_item'));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('télécommande, défilement de côté : Haut mène au bouton depuis la première carte', (tester) async {
    PlatformDetection.setTvMode(true);
    await GetIt.instance<UserPreferences>().set(
      UserPreferences.libraryScrollDirection('films'),
      LibraryScrollDirection.horizontal,
    );
    await open(tester, const Size(1150, 647));
    api.failure = down;
    await open(tester, const Size(1150, 647));
    String? focused() => FocusManager.instance.primaryFocus?.debugLabel;
    for (var i = 0; i < 6 && !(focused()?.startsWith('grid_item') ?? false); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await settle(tester);
    }
    if (!(focused()?.startsWith('grid_item') ?? false)) {
      expect(focused(), 'library_old_list_retry');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await settle(tester);
    }
    expect(focused(), startsWith('grid_item'));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await settle(tester);
    expect(focused(), 'library_old_list_retry');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });
}
