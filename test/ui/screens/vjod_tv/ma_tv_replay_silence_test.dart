// Ma TV ou Seerr en panne : le replay le dit, au lieu de faire comme s'il n'y
// avait rien ou comme si l'appui avait compté.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moonfin/data/repositories/seerr_repository.dart';
import 'package:moonfin/data/services/seerr/seerr_api_models.dart';
import 'package:moonfin/data/services/vjod/ma_tv_health.dart';
import 'package:moonfin/data/services/vjod/ma_tv_replay.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/seerr_preferences.dart';
import 'package:moonfin/ui/screens/vjod_tv/ma_tv_replay_screen.dart';

import '../../widgets/bottom_nav/bottom_nav_fakes.dart';

const _episode = ReplayItem(id: 'iptv-abcdef01', kind: 'iptv', chan: 'm6', show: 'Capital');

const _json = {'content-type': 'application/json; charset=utf-8'};

http.Response _ok(Object body) => http.Response(jsonEncode(body), 200, headers: _json);

/// Un Seerr qui ne répond pas.
class _Seerr extends Fake implements SeerrRepository {
  @override
  Future<SeerrDiscoverPage> search(String query, {String? mediaType, int limit = 20, int offset = 0}) async =>
      throw TimeoutException('coupure');
}

void main() {
  /// Ce que Ma TV répond, par adresse ; rien ici : la connexion est coupée.
  late Map<String, http.Response> answers;
  late List<Map<String, dynamic>> prefs;

  setUp(() async {
    answers = {};
    prefs = [];
    await setUpBottomNav();
    await GetIt.instance<SeerrPreferences>().setVjodTvSourcesJson(
      jsonEncode({'url': 'http://ma-tv.test', 'key': 'CLE-SECRETE'}),
    );
  });

  tearDown(tearDownBottomNav);

  Future<http.Response> answer(http.Request request) async {
    if (request.method == 'POST' && request.url.path == '/tv/api/replay/pref') {
      prefs.add(jsonDecode(request.body) as Map<String, dynamic>);
    }
    return answers[request.url.path] ?? (throw http.ClientException('coupure', request.url));
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Laisse partir les messages, pour ne garder aucun minuteur.
  Future<void> letGo(WidgetTester tester) async {
    MaTvHealth.instance.answered();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  }

  Future<void> run(WidgetTester tester, Widget screen, Future<void> Function() body) => http.runWithClient(() async {
    usePhoneView(tester);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('fr'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: screen,
      ),
    );
    await settle(tester);
    await body();
    expect(find.textContaining('CLE-SECRETE'), findsNothing);
    await letGo(tester);
  }, () => MockClient(answer));

  final silent = find.textContaining('Ma TV ne répond pas');
  final retry = find.text('Réessayer');

  group('la page d’une chaîne', () {
    const screen = MaTvReplayChannelScreen(chan: 'm6', name: 'M6');
    const path = '/tv/api/replay/chan';
    final full = _ok({
      'chan': 'm6',
      'name': 'M6',
      'shows': [
        {
          'show': 'Capital',
          'items': [
            {'id': 'a', 'kind': 'iptv', 'chan': 'm6', 'show': 'Capital', 'aired': 1700000000},
          ],
        },
      ],
    });

    testWidgets('en panne : c’est dit, et « Réessayer » la ramène', (tester) => run(tester, screen, () async {
      expect(silent, findsOneWidget);
      expect(find.textContaining('Rien en replay'), findsNothing);
      answers[path] = full;
      await tester.tap(retry);
      await settle(tester);
      expect(silent, findsNothing);
      expect(find.text('Capital'), findsWidgets);
    }));

    testWidgets('vraiment vide : pas de panne annoncée', (tester) {
      answers[path] = _ok({'chan': 'm6', 'name': 'M6'});
      return run(tester, screen, () async {
        expect(find.textContaining('Rien en replay'), findsOneWidget);
        expect(silent, findsNothing);
      });
    });
  });

  group('la page Replay', () {
    const screen = MaTvReplayPageScreen();
    const path = '/tv/api/replay/page';
    final full = _ok({
      'categories': [
        {'genre': 'Cinéma'},
      ],
      'chans': [
        {'chan': 'm6', 'name': 'M6', 'count': 3},
      ],
    });

    testWidgets('en panne : ce n’est pas une question de version', (tester) => run(tester, screen, () async {
      expect(silent, findsOneWidget);
      expect(find.textContaining('3.70'), findsNothing);
      answers[path] = full;
      await tester.tap(retry);
      await settle(tester);
      expect(find.text('Cinéma'), findsOneWidget);
    }));

    testWidgets('Ma TV trop ancien : la version est demandée', (tester) {
      answers[path] = http.Response('not found', 404);
      return run(tester, screen, () async {
        expect(find.textContaining('3.70'), findsOneWidget);
        expect(silent, findsNothing);
      });
    });

    testWidgets('en panne pendant une actualisation : la page reste, et c’est dit', (tester) {
      answers[path] = full;
      return run(tester, screen, () async {
        answers.clear();
        unawaited(tester.state<RefreshIndicatorState>(find.byType(RefreshIndicator)).show());
        await settle(tester);
        expect(find.text('Cinéma'), findsOneWidget);
        expect(silent, findsOneWidget);
        expect(find.textContaining('dernière page reçue'), findsOneWidget);
      });
    });

    testWidgets('une catégorie en panne, puis vide', (tester) {
      answers[path] = full;
      return run(tester, screen, () async {
        await tester.tap(find.text('Cinéma'));
        await settle(tester);
        expect(silent, findsOneWidget);
        expect(find.text('0 émissions'), findsNothing);
        answers['/tv/api/replay/category'] = _ok({'items': <Object>[]});
        await tester.tap(retry);
        await settle(tester);
        expect(silent, findsNothing);
        expect(find.textContaining('Rien dans cette catégorie'), findsOneWidget);
      });
    });
  });

  testWidgets('« Mes émissions » en panne : c’est dit, sans parler de version', (tester) =>
      run(tester, const MaTvReplayMineScreen(), () async {
        expect(silent, findsOneWidget);
        expect(find.textContaining('3.62'), findsNothing);
        expect(retry, findsOneWidget);
        // Rien n'a été vu : les « NOUVEAU » ne s'effacent pas.
        expect(prefs, isEmpty);
      }));

  group('la fiche d’un épisode', () {
    var changed = 0;
    final page = Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () => unawaited(showReplaySheet(context, _episode, afterChange: () => changed++)),
          child: const Text('ouvrir'),
        ),
      ),
    );
    setUp(() => changed = 0);

    Future<void> press(WidgetTester tester, String label) async {
      await tester.ensureVisible(find.text(label));
      await tester.tap(find.text(label));
      await settle(tester);
    }

    testWidgets('« Suivre » raté : dit, et pas marqué suivi', (tester) => run(tester, page, () async {
      await press(tester, 'ouvrir');
      await press(tester, '+ Suivre');
      expect(silent, findsOneWidget);
      expect(find.text('+ Suivre'), findsOneWidget);
      expect(changed, 0);
      answers['/tv/api/replay/pref'] = _ok({});
      await press(tester, '+ Suivre');
      expect(find.text('✓ Suivi'), findsOneWidget);
      expect(changed, 1);
    }));

    testWidgets('« Pas pour nous » raté : dit, et la fiche reste', (tester) => run(tester, page, () async {
      await press(tester, 'ouvrir');
      await press(tester, 'Pas pour nous');
      expect(silent, findsOneWidget);
      expect(find.text('Pas pour nous'), findsOneWidget);
      expect(changed, 0);
      answers['/tv/api/replay/pref'] = _ok({});
      await press(tester, 'Pas pour nous');
      expect(find.text('Pas pour nous'), findsNothing);
      expect(changed, 1);
    }));

    testWidgets('l’appli de la chaîne ne s’ouvre pas : c’est dit', (tester) => run(tester, page, () async {
      await press(tester, 'ouvrir');
      await press(tester, 'Dans l’appli de la chaîne');
      expect(find.textContaining('n’a pas pu s’ouvrir'), findsOneWidget);
    }));

    testWidgets('Seerr en panne : pas « ne la connaît pas »', (tester) {
      GetIt.instance.registerLazySingletonAsync<SeerrRepository>(() async => _Seerr());
      return run(tester, page, () async {
        await press(tester, 'ouvrir');
        await press(tester, 'Garder dans ma bibliothèque');
        expect(find.textContaining('Seerr n’a pas pu chercher'), findsOneWidget);
        expect(find.textContaining('pas de réponse à temps'), findsOneWidget);
        expect(find.textContaining('ne la connaît pas'), findsNothing);
      });
    });
  });
}
