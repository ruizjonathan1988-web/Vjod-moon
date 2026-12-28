// Ma TV ou Seerr en panne : le replay le dit, au lieu de faire comme s'il n'y
// avait rien ou comme si l'appui avait compté.
import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart' show DioException, RequestOptions, Response;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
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

/// Un Seerr qui ne donne rien : [problem] dit pourquoi.
class _Seerr extends Fake implements SeerrRepository {
  _Seerr(this.problem);
  final Object problem;

  @override
  Future<SeerrDiscoverPage> search(String query, {String? mediaType, int limit = 20, int offset = 0}) async =>
      throw problem;
}

void main() {
  /// Ce que Ma TV répond, par adresse ; rien ici : la connexion est coupée.
  late Map<String, http.Response> answers;
  late List<Map<String, dynamic>> prefs;

  /// Pour faire attendre une demande de page.
  Future<http.Response>? Function()? slowPage;

  setUp(() async {
    answers = {};
    prefs = [];
    slowPage = null;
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
    final slow = request.url.path == '/tv/api/replay/page' ? slowPage?.call() : null;
    if (slow != null) return slow;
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
      MaterialApp.router(
        locale: const Locale('fr'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: GoRouter(
          routes: [GoRoute(path: '/', builder: (_, _) => screen)],
          errorBuilder: (_, state) => Scaffold(body: Text('ouvert ${state.uri}')),
        ),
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

    testWidgets('clé refusée : dit, sans promettre que ça reviendra', (tester) {
      answers[path] = http.Response('Unauthorized', 401);
      return run(tester, screen, () async {
        expect(find.textContaining('refuse la clé'), findsOneWidget);
        expect(silent, findsNothing);
      });
    });

    testWidgets('rien à rattraper : c’est dit, sans panne', (tester) {
      answers[path] = _ok({});
      return run(tester, screen, () async {
        expect(find.textContaining('Rien à rattraper'), findsOneWidget);
        expect(silent, findsNothing);
        expect(retry, findsOneWidget);
      });
    });

    testWidgets('une vieille demande qui échoue ne cache pas une réussite', (tester) {
      answers[path] = full;
      return run(tester, screen, () async {
        final old = Completer<http.Response>();
        slowPage = () => old.future;
        final refresh = tester.state<RefreshIndicatorState>(find.byType(RefreshIndicator)).widget.onRefresh;
        unawaited(refresh());
        await settle(tester);
        slowPage = null;
        unawaited(refresh());
        await settle(tester);
        old.complete(http.Response('', 500));
        await settle(tester);
        expect(silent, findsNothing);
        expect(find.text('Cinéma'), findsOneWidget);
      });
    });

    testWidgets('à la télécommande : la panne ne déplace pas la sélection, son retour non plus', (tester) {
      answers[path] = full;
      return run(tester, screen, () async {
        bool on(String label) => Focus.of(tester.element(find.text(label))).hasFocus;
        final refresh = tester.state<RefreshIndicatorState>(find.byType(RefreshIndicator)).widget.onRefresh;
        Focus.of(tester.element(find.text('M6'))).requestFocus();
        await settle(tester);
        expect(on('M6'), isTrue);

        answers.clear();
        unawaited(refresh());
        await settle(tester);
        expect(silent, findsOneWidget);
        expect(on('M6'), isTrue);

        Focus.of(tester.element(retry)).requestFocus();
        await settle(tester);
        final waiting = Completer<http.Response>();
        slowPage = () => waiting.future;
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await settle(tester);
        expect(find.text('Nouvel essai…'), findsOneWidget);
        expect(on('Nouvel essai…'), isTrue);
        waiting.complete(full);
        await settle(tester);
        expect(silent, findsNothing);
        expect(on('Cinéma'), isTrue);
      });
    });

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
        answers['/tv/api/replay/home'] = _ok({});
        await tester.tap(retry);
        await settle(tester);
        expect(prefs.single['seen'], isTrue);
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
      answers['/tv/api/replay/pref'] = http.Response('Unauthorized', 401);
      await press(tester, '+ Suivre');
      expect(find.textContaining('refuse la clé'), findsOneWidget);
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

    Future<void> keep(WidgetTester tester, Object problem, String said) {
      GetIt.instance.registerLazySingletonAsync<SeerrRepository>(() async => _Seerr(problem));
      return run(tester, page, () async {
        await press(tester, 'ouvrir');
        await press(tester, 'Garder dans ma bibliothèque');
        expect(find.textContaining(said), findsWidgets);
        expect(find.textContaining('ne la connaît pas'), findsNothing);
        expect(find.textContaining('ouvert /search'), findsOneWidget);
      });
    }

    testWidgets('Seerr en panne : pas « ne la connaît pas »', (tester) =>
        keep(tester, TimeoutException('coupure'), 'Seerr ne répond pas (pas de réponse à temps)'));

    testWidgets('Seerr refuse : pas une coupure', (tester) {
      final request = RequestOptions(path: '/');
      return keep(
        tester,
        DioException(requestOptions: request, response: Response(requestOptions: request, statusCode: 401)),
        'Seerr refuse la recherche',
      );
    });
  });
}
