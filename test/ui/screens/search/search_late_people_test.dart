import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/auth/models/user.dart';
import 'package:moonfin/auth/repositories/session_repository.dart';
import 'package:moonfin/auth/repositories/user_repository.dart';
import 'package:moonfin/data/models/aggregated_library.dart';
import 'package:moonfin/data/repositories/search_repository.dart';
import 'package:moonfin/data/repositories/seerr_repository.dart';
import 'package:moonfin/data/repositories/user_views_repository.dart';
import 'package:moonfin/data/services/media_server_client_factory.dart';
import 'package:moonfin/data/services/plugin_sync_service.dart';
import 'package:moonfin/data/services/recent_searches_store.dart';
import 'package:moonfin/data/services/seerr/seerr_api_models.dart';
import 'package:moonfin/data/services/server_messages_service.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/seerr_preferences.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/screens/search/search_screen.dart';
import 'package:moonfin/ui/widgets/navigation_layout.dart';
import 'package:moonfin/util/game_library.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:playback_core/playback_core.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

// The search screen renders inside the navigation chrome, so the whole
// chrome's dependency set has to be standing.
class _FakeUserRepository extends Fake implements UserRepository {
  @override
  User? get currentUser => null;

  @override
  Stream<User?> get currentUserStream => const Stream.empty();
}

class _FakeUserViewsRepository extends ChangeNotifier
    implements UserViewsRepository {
  @override
  Future<List<AggregatedLibrary>> getUserViews() async => [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePluginSyncService extends ChangeNotifier
    implements PluginSyncService {
  @override
  bool get seerrAvailable => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSessionRepository extends Fake implements SessionRepository {
  @override
  String? get activeUserId => null;
}

class _FakeGameLibraryRegistry extends Fake implements GameLibraryRegistry {
  @override
  Future<void> refresh() async {}
}

class _FakePlaybackManager extends Fake implements PlaybackManager {
  @override
  final PlayerState state = PlayerState();

  @override
  final QueueService queueService = QueueService();
}

class _FakeClientFactory extends Fake implements MediaServerClientFactory {}

class _FakeServerMessages extends ChangeNotifier
    implements ServerMessagesService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MockClient extends Mock implements MediaServerClient {}

class _MockImageApi extends Mock implements ImageApi {}

/// Finds a movie and a folder straight away and holds the people search until
/// the test lets it answer.
class _FakeItemsApi extends Fake implements ItemsApi {
  // Made on the first search so it completes inside the test's fake clock.
  Completer<Map<String, dynamic>>? people;
  bool empty = false;
  bool down = false;

  @override
  Future<Map<String, dynamic>> getPersons({
    required String searchTerm,
    int? limit,
    String? fields,
    String? enableImageTypes,
  }) => (people ??= Completer()).future;

  @override
  dynamic noSuchMethod(Invocation invocation) => down
      ? Future<Map<String, dynamic>>.error(StateError('coupure'))
      : Future<Map<String, dynamic>>.value({
          'Items': [
            if (!empty) ...const [
              {'Id': 'm1', 'Name': 'Movie One', 'Type': 'Movie'},
              {'Id': 'f1', 'Name': 'Folder One', 'Type': 'Folder'},
            ],
          ],
        });
}

/// Trouve toujours un titre que le serveur n'a pas.
class _FakeSeerr extends Fake implements SeerrRepository {
  int asked = 0;

  /// Retient la réponse.
  Completer<SeerrDiscoverPage>? answer;

  @override
  bool get isAvailable => true;

  @override
  Future<void> ensureInitialized({bool force = false}) async {}

  @override
  Future<SeerrDiscoverPage> search(
    String query, {
    String? mediaType,
    int limit = 20,
    int offset = 0,
  }) async {
    asked++;
    final held = answer;
    if (held != null) return held.future;
    return const SeerrDiscoverPage(
      results: [
        SeerrDiscoverItem(id: 603, mediaType: 'movie', title: 'One à demander'),
      ],
    );
  }
}

void main() {
  late _FakeItemsApi itemsApi;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = PreferenceStore();
    await store.init();
    itemsApi = _FakeItemsApi();

    final client = _MockClient();
    when(() => client.itemsApi).thenReturn(itemsApi);
    when(() => client.imageApi).thenReturn(_MockImageApi());
    when(() => client.gamesApi).thenReturn(null);

    final getIt = GetIt.instance;
    getIt.registerSingleton<PreferenceStore>(store);
    getIt.registerSingleton<UserPreferences>(UserPreferences(store));
    getIt.registerSingleton<UserRepository>(_FakeUserRepository());
    getIt.registerSingleton<UserViewsRepository>(_FakeUserViewsRepository());
    getIt.registerSingleton<PluginSyncService>(_FakePluginSyncService());
    getIt.registerSingleton<SeerrPreferences>(
      SeerrPreferences(store, _FakeSessionRepository()),
    );
    getIt.registerSingleton<GameLibraryRegistry>(_FakeGameLibraryRegistry());
    getIt.registerSingleton<PlaybackManager>(_FakePlaybackManager());
    getIt.registerSingleton<MediaServerClientFactory>(_FakeClientFactory());
    getIt.registerSingleton<ServerMessagesService>(_FakeServerMessages());
    getIt.registerSingleton<MediaServerClient>(client);
    getIt.registerSingleton<SearchRepository>(SearchRepository(client));
    getIt.registerSingleton<RecentSearchesStore>(RecentSearchesStore(store, () => null));
    PlatformDetection.setInterfaceLayout(InterfaceLayout.desktop);
  });

  tearDown(() async {
    PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
    NavigationLayout.chromeFocusRoots.clear();
    await GetIt.instance.reset();
  });

  Future<void> searchWithPeoplePending(
    WidgetTester tester, {
    bool settle = true,
  }) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const SearchScreen(initialQuery: 'one'),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    if (settle) await tester.pumpAndSettle();
  }

  Future<void> peopleAnswer(WidgetTester tester) async {
    itemsApi.people!.complete({
      'Items': [
        {'Id': 'p1', 'Name': 'Person One'},
      ],
    });
    await tester.pumpAndSettle();
  }

  testWidgets('results show while people are still searching', (tester) async {
    await searchWithPeoplePending(tester);

    expect(find.text('Movie One'), findsOneWidget);
    expect(find.text('Person One'), findsNothing);

    await peopleAnswer(tester);

    expect(find.text('Person One'), findsOneWidget);
  });

  testWidgets('people arriving late keep the picked tab selected', (
    tester,
  ) async {
    await searchWithPeoplePending(tester);
    await tester.tap(find.text('Folders: 1'));
    await tester.pumpAndSettle();
    expect(find.text('Folder One'), findsOneWidget);

    await peopleAnswer(tester);

    expect(find.text('Folder One'), findsOneWidget);
    expect(find.text('Person One'), findsNothing);
  });

  testWidgets('people arriving late leave focus on the card that had it', (
    tester,
  ) async {
    await searchWithPeoplePending(tester);
    Focus.of(tester.element(find.text('Folder One').first)).requestFocus();
    await tester.pumpAndSettle();

    await peopleAnswer(tester);

    expect(find.text('Person One'), findsOneWidget);
    expect(
      FocusManager.instance.primaryFocus,
      Focus.of(tester.element(find.text('Folder One').first)),
    );
  });

  group('les titres à demander', () {
    late _FakeSeerr seerr;

    setUp(() {
      seerr = _FakeSeerr();
      GetIt.instance.registerLazySingletonAsync<SeerrRepository>(
        () async => seerr,
      );
    });

    testWidgets('sont parmi les résultats', (tester) async {
      await searchWithPeoplePending(tester);
      expect(find.text('One à demander'), findsOneWidget);

      await peopleAnswer(tester);
      // La rangée des personnes a poussé la leur sous le bas de l'écran.
      await tester.drag(find.text('Movie One'), const Offset(0, -600));
      await tester.pumpAndSettle();

      expect(find.text('One à demander'), findsOneWidget);
      expect(seerr.asked, 1);
    });

    Future<void> nothingElseFound(WidgetTester tester) async {
      itemsApi.empty = true;
      seerr.answer = Completer();
      await searchWithPeoplePending(tester, settle: false);
      itemsApi.people!.complete({'Items': <Object>[]});
      await tester.pump(const Duration(milliseconds: 500));
    }

    const silent =
        'Nothing found, but Seerr isn\'t answering. Try again in a moment.';

    testWidgets('en retard ou en panne, ne passent pas pour « Aucun résultat »', (
      tester,
    ) async {
      await GetIt.instance<UserPreferences>().set(
        UserPreferences.seerrEnabled,
        true,
      );
      await nothingElseFound(tester);
      expect(find.textContaining('No results for'), findsNothing);
      expect(find.text(silent), findsNothing);

      seerr.answer!.completeError(StateError('coupure'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text(silent), findsOneWidget);
      expect(find.textContaining('No results for'), findsNothing);
    });

    testWidgets('très en retard : c’est dit au bout de dix secondes, et ils paraissent quand même', (
      tester,
    ) async {
      await GetIt.instance<UserPreferences>().set(
        UserPreferences.seerrEnabled,
        true,
      );
      await nothingElseFound(tester);
      await tester.pump(const Duration(seconds: 11));
      await tester.pump();
      expect(find.text(silent), findsOneWidget);

      seerr.answer!.complete(
        const SeerrDiscoverPage(
          results: [
            SeerrDiscoverItem(
              id: 603,
              mediaType: 'movie',
              title: 'One à demander',
            ),
          ],
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text(silent), findsNothing);
      expect(find.text('One à demander'), findsOneWidget);
    });

    testWidgets('Seerr éteint dans les réglages : pas un mot sur lui', (
      tester,
    ) async {
      await nothingElseFound(tester);
      seerr.answer!.completeError(StateError('coupure'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.textContaining('Seerr'), findsNothing);
      expect(find.textContaining('No results for'), findsOneWidget);
    });

    testWidgets('le serveur en panne, une ligne dit qu’il peut en manquer', (
      tester,
    ) async {
      itemsApi.down = true;
      await searchWithPeoplePending(tester);
      expect(find.text('One à demander'), findsOneWidget);
      expect(
        find.text(
          'Your server isn\'t answering: some titles may be missing.',
        ),
        findsOneWidget,
      );
      await peopleAnswer(tester);
    });

    testWidgets('ne paraissent pas en mode enfant', (tester) async {
      await GetIt.instance<UserPreferences>().set(
        UserPreferences.kidsModeEnabled,
        true,
      );
      await searchWithPeoplePending(tester);
      await peopleAnswer(tester);

      expect(find.text('Movie One'), findsOneWidget);
      expect(find.text('One à demander'), findsNothing);
      // La question n'est même pas posée.
      expect(seerr.asked, 0);
    });
  });

  // The mic is the trailing icon in the pill, so right reaches it and left
  // comes back.
  testWidgets('TV D-pad moves from the field to the mic and back', (
    tester,
  ) async {
    PlatformDetection.setInterfaceLayout(InterfaceLayout.tv);
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const SearchScreen(),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    bool micFocused() =>
        Focus.of(tester.element(find.byIcon(Icons.mic_none))).hasFocus;
    expect(micFocused(), isFalse);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(micFocused(), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(micFocused(), isFalse);
  });
}
