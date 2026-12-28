// La recherche : dans une seule bibliothèque, au clavier de la télé et au
// micro.
import 'dart:async';
import 'dart:convert';

import 'package:custom_tv_text_field/custom_tv_text_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/data/repositories/search_repository.dart';
import 'package:moonfin/data/services/recent_searches_store.dart';
import 'package:moonfin/data/services/vjod/ma_tv.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/seerr_preferences.dart';
import 'package:moonfin/ui/screens/search/search_screen.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:server_core/server_core.dart';
import 'package:speech_to_text_platform_interface/speech_to_text_platform_interface.dart';

import '../../widgets/bottom_nav/bottom_nav_fakes.dart';

class _MockClient extends Mock implements MediaServerClient {}

class _MockImageApi extends Mock implements ImageApi {}

/// Trouve « Interstellar », et lui seul.
class _Items extends Fake implements ItemsApi {
  @override
  Future<Map<String, dynamic>> getPersons({
    required String searchTerm,
    int? limit,
    String? fields,
    String? enableImageTypes,
  }) async => {'Items': <Object>[]};

  @override
  dynamic noSuchMethod(Invocation call) => Future<Map<String, dynamic>>.value({
    'Items': [
      if (call.namedArguments[#searchTerm] == 'interstellar')
        {'Id': 'm1', 'Name': 'Interstellar', 'Type': 'Movie'},
    ],
  });
}

class _Speech extends SpeechToTextPlatform {
  bool broken = false;

  @override
  Future<bool> hasPermission() async => true;

  @override
  Future<bool> initialize({
    debugLogging = false,
    List<SpeechConfigOption>? options,
  }) async => true;

  @override
  Future<void> stop() async {}

  @override
  Future<void> cancel() async {}

  @override
  Future<bool> listen({
    String? localeId,
    partialResults = true,
    onDevice = false,
    int listenMode = 0,
    sampleRate = 0,
    SpeechListenOptions? options,
  }) async {
    if (broken) throw StateError('panne interne');
    onStatus?.call('listening');
    return true;
  }
}

void main() {
  // Un seul pour tous les essais : le greffon ne s'y branche qu'une fois.
  final speech = _Speech();

  setUp(() async {
    await setUpBottomNav();
    MaTvClient.forgetCache();
    final client = _MockClient();
    when(() => client.itemsApi).thenReturn(_Items());
    when(() => client.imageApi).thenReturn(_MockImageApi());
    when(() => client.gamesApi).thenReturn(null);
    when(() => client.baseUrl).thenReturn('http://jellyfin.test');
    when(() => client.userId).thenReturn('jon');
    final getIt = GetIt.instance;
    getIt
      ..registerSingleton<MediaServerClient>(client)
      ..registerSingleton<SearchRepository>(SearchRepository(client))
      ..registerSingleton<RecentSearchesStore>(
        RecentSearchesStore(getIt<PreferenceStore>(), () => 'jon'),
      );
  });

  tearDown(tearDownBottomNav);

  Future<void> wait(WidgetTester tester, [int tenths = 12]) async {
    for (var i = 0; i < tenths; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(
    WidgetTester tester,
    SearchScreen screen, {
    bool tv = false,
  }) async {
    if (tv) PlatformDetection.setInterfaceLayout(InterfaceLayout.tv);
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('fr'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: screen,
      ),
    );
    await wait(tester);
  }

  /// Ma TV a la chaîne « Livres TV ». Rend les adresses demandées.
  Future<List<String>> searchBooks(WidgetTester tester, String? library) async {
    final asked = <String>[];
    await http.runWithClient(
      () async {
        await GetIt.instance<SeerrPreferences>().setVjodTvSourcesJson(
          jsonEncode({'url': 'http://ma-tv.test', 'key': 'cle'}),
        );
        await open(
          tester,
          SearchScreen(initialQuery: 'livres', scopedLibraryId: library),
        );
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 10));
      },
      () => MockClient((request) async {
        asked.add(request.url.path);
        return http.Response('{}', 200);
      }),
    );
    return asked;
  }

  testWidgets('dans une bibliothèque, ni chaînes ni replays', (tester) async {
    expect(await searchBooks(tester, 'livres'), isEmpty);
  });

  testWidgets('partout ailleurs, Ma TV répond aussi', (tester) async {
    expect(await searchBooks(tester, null), isNotEmpty);
  });

  group('télé', () {
    FocusNode tabs() => FocusManager.instance.rootScope.descendants.firstWhere(
      (n) => n.debugLabel == 'search_tabs',
    );
    CustomTVTextFieldState field(WidgetTester tester) =>
        tester.state(find.byType(CustomTVTextField));
    TextEditingController text(WidgetTester tester) =>
        tester.widget<CustomTVTextField>(find.byType(CustomTVTextField))
            .controller;
    void submit(WidgetTester tester, String query) => tester
        .widget<CustomTVTextField>(find.byType(CustomTVTextField))
        .onFieldSubmitted!(query);

    testWidgets('chercher donne la main aux résultats', (tester) async {
      await open(tester, const SearchScreen(), tv: true);
      submit(tester, 'interstellar');
      await wait(tester);
      expect(tabs().hasFocus, isTrue);
    });

    testWidgets('corriger au clavier après « aucun résultat » : le clavier '
        'garde la télécommande', (tester) async {
      await open(tester, const SearchScreen(), tv: true);
      submit(tester, 'intrestellar');
      await wait(tester);
      field(tester).openKeyboard();
      await wait(tester, 5);
      expect(CustomTVTextField.isKeyboardVisibleNotifier.value, isTrue);
      text(tester).text = 'interstellar';
      await wait(tester);
      expect(find.text('Interstellar'), findsWidgets);
      expect(tabs().hasFocus, isFalse);
      expect(CustomTVTextField.isKeyboardVisibleNotifier.value, isTrue);
      field(tester).closeKeyboard(submit: false);
      await wait(tester);
    });

    /// Ouvre la recherche au micro, qui est permis.
    Future<void> listen(WidgetTester tester, {bool starts = true}) async {
      SpeechToTextPlatform.instance = speech;
      const permissions = MethodChannel(
        'flutter.baseflow.com/permissions/methods',
      );
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(permissions, (_) async => 1);
      addTearDown(() => messenger.setMockMethodCallHandler(permissions, null));
      await open(tester, const SearchScreen(startVoice: true), tv: true);
      if (starts) expect(find.byIcon(Icons.mic), findsOneWidget);
    }

    Future<void> fail(
      WidgetTester tester,
      String code, {
      List<String> order = const ['error', 'notListening'],
    }) async {
      for (final event in order) {
        event == 'error'
            ? speech.onError!('{"errorMsg":"$code","permanent":true}')
            : speech.onStatus!(event);
        await tester.pump();
      }
      await wait(tester, 5);
    }

    bool micHasFocus(WidgetTester tester) =>
        Focus.of(tester.element(find.byIcon(Icons.mic_none))).hasFocus;
    AppLocalizations words(WidgetTester tester) =>
        AppLocalizations.of(tester.element(find.byIcon(Icons.mic_none)));
    Future<void> finish(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 6));
      await wait(tester);
    }

    for (final (moment, order) in [
      ('avant la fin', ['error', 'notListening']),
      ('après la fin', ['notListening', 'error']),
    ]) {
      testWidgets('rien entendu, dit $moment : le micro le dit et reprend la '
          'télécommande', (tester) async {
        await listen(tester);
        await fail(tester, 'error_speech_timeout', order: order);
        expect(
          find.text(words(tester).voiceSearchNoSpeechDetected),
          findsOneWidget,
        );
        expect(micHasFocus(tester), isTrue);
        await finish(tester);
      });
    }

    for (final (code, message) in [
      (
        'error_permission',
        (AppLocalizations l10n) => l10n.voiceSearchPermissionRequired,
      ),
      (
        'error_server_disconnected',
        (AppLocalizations l10n) => l10n.voiceSearchServiceBusy,
      ),
      (
        'error_language_unavailable',
        (AppLocalizations l10n) => l10n.voiceSearchUnavailable,
      ),
    ]) {
      testWidgets('$code : une phrase, pas un code', (tester) async {
        await listen(tester);
        await fail(tester, code);
        expect(find.text(message(words(tester))), findsOneWidget);
        expect(find.text(code), findsNothing);
        await finish(tester);
      });
    }

    testWidgets('le micro ne démarre pas : une phrase, pas l’erreur brute', (
      tester,
    ) async {
      speech.broken = true;
      addTearDown(() => speech.broken = false);
      await listen(tester, starts: false);
      expect(find.text(words(tester).voiceSearchUnavailable), findsOneWidget);
      await finish(tester);
    });

    testWidgets('quelques mots entendus, puis plus rien : pas de message, et '
        'le micro reprend la télécommande', (tester) async {
      await listen(tester);
      speech.onTextRecognition!(
        '{"alternates":[{"recognizedWords":"intre","confidence":0.5}],'
        '"resultType":0,"finalResult":false}',
      );
      await tester.pump();
      await fail(tester, 'error_no_match');
      expect(find.text(words(tester).voiceSearchNoMatch), findsNothing);
      expect(micHasFocus(tester), isTrue);
      await finish(tester);
    });

    testWidgets('clavier ouvert entre-temps : il garde la télécommande', (
      tester,
    ) async {
      await listen(tester);
      field(tester).openKeyboard();
      await wait(tester, 5);
      await fail(tester, 'error_speech_timeout');
      expect(micHasFocus(tester), isFalse);
      field(tester).closeKeyboard(submit: false);
      await finish(tester);
    });
  });
}
