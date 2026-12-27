// Un enregistrement garde sa place, et revient dans « Reprendre ».
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moonfin/data/services/vjod/iptv_progress.dart';
import 'package:moonfin/data/services/vjod/ma_tv_health.dart';
import 'package:moonfin/data/services/vjod/ma_tv_recordings.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/seerr_preferences.dart';
import 'package:moonfin/ui/screens/home/home_view_model.dart';
import 'package:moonfin/ui/screens/vjod_tv/ma_tv_recordings_screen.dart';

import '../../widgets/bottom_nav/bottom_nav_fakes.dart';

const _id = '0a1b2c3d4e5f';

IptvProgress _place(String id, {int dur = 7200}) => IptvProgress.fromJson(
  {'kind': 'replay', 'id': id, 'name': 'Capital', 'pos': 2820, 'dur': dur, 'at': 1},
)!;

MaTvRecording _rec(String id) => MaTvRecording(
  id: id, channelId: 'm6', channelName: 'M6', title: 'Capital',
  start: DateTime(2026, 12, 20, 21), end: DateTime(2026, 12, 20, 23), status: 'done', size: 1 << 30,
);

void main() {
  late Map<String, String> opened;
  late List<Map<String, dynamic>> places;

  /// Les enregistrements que Ma TV a ; null : elle ne répond pas.
  late List<String>? ids;

  setUp(() async {
    opened = {};
    places = [];
    ids = [_id];
    await setUpBottomNav();
    await GetIt.instance<SeerrPreferences>().setVjodTvSourcesJson(
      jsonEncode({'url': 'http://ma-tv.test', 'key': 'cle'}),
    );
    IptvProgressStore.contextForTest = (
      endpoint: (path, [params = const {}]) => Uri.http('ma-tv.test', path, params),
      user: 'jon',
    );
    IptvProgressStore.clientForTest = MockClient((r) async {
      places.add(jsonDecode(r.body) as Map<String, dynamic>);
      return http.Response('{}', 200);
    });
  });

  tearDown(() async {
    IptvProgressStore.contextForTest = null;
    IptvProgressStore.clientForTest = null;
    MaTvRecorder.last = null;
    await tearDownBottomNav();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> run(WidgetTester tester, Widget home, Future<void> Function() body) => http.runWithClient(() async {
    // La police des tests est large : un écran de téléphone déborderait.
    usePhoneView(tester, size: const Size(1280, 800));
    tester.platformDispatcher.localeTestValue = const Locale('fr');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    await tester.pumpWidget(MaterialApp.router(
      locale: const Locale('fr'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      routerConfig: GoRouter(
        routes: [GoRoute(path: '/', builder: (_, _) => home)],
        errorBuilder: (_, state) {
          opened = state.uri.queryParameters;
          return const Scaffold(body: Text('lecteur'));
        },
      ),
    ));
    await settle(tester);
    await body();
    MaTvHealth.instance.answered();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 15));
  }, () => MockClient((r) async {
    if (r.url.path.endsWith('/rec/delete')) return http.Response('{"ok":true}', 200);
    if (ids == null) return http.Response('', 500);
    return http.Response(jsonEncode({
      'items': [
        for (final id in ids!)
          {
            'id': id, 'chan': 'm6', 'chan_name': 'M6', 'title': 'Capital', 'sub': 'Noël',
            'start': 1700000000, 'end': 1700007200, 'status': 'done', 'size': 1 << 30,
          },
      ],
    }), 200, headers: {'content-type': 'application/json; charset=utf-8'});
  }));

  Future<void> choose(WidgetTester tester, String label) async {
    await tester.tap(find.textContaining('Capital').first);
    await settle(tester);
    if (find.text(label).evaluate().isNotEmpty) {
      await tester.tap(find.text(label).last);
      await settle(tester);
    }
  }

  testWidgets('« Enregistrements » : le lecteur sait quelle place garder', (tester) =>
      run(tester, const MaTvRecordingsScreen(), () async {
        await choose(tester, 'Regarder');
        expect(find.text('lecteur'), findsOneWidget);
        expect(opened['url'], contains('/tv/rec/$_id.ts'));
        expect(IptvWatch.fromQuery(opened)?.id, 'rec-$_id');
      }));

  testWidgets('« Effacer » emporte aussi la place', (tester) =>
      run(tester, const MaTvRecordingsScreen(), () async {
        await choose(tester, 'Effacer');
        expect(places.single, containsPair('id', 'rec-$_id'));
        expect(places.single, containsPair('remove', true));
      }));

  group('« Reprendre »', () {
    final home = Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () {
            unawaited(resumeRecording(context, _id));
            unawaited(resumeRecording(context, _id));
          },
          child: const Text('reprendre'),
        ),
      ),
    );

    testWidgets('il rouvre l’enregistrement, une seule fois', (tester) => run(tester, home, () async {
      await tester.tap(find.text('reprendre'));
      await settle(tester);
      expect(IptvWatch.fromQuery(opened)?.id, 'rec-$_id');
      expect(opened['title'], 'Capital · Noël');
      GoRouter.of(tester.element(find.text('lecteur'))).pop();
      await settle(tester);
      expect(find.text('reprendre'), findsOneWidget);
    }));

    testWidgets('effacé depuis : c’est dit, et sa place part avec', (tester) {
      ids = [];
      return run(tester, home, () async {
        await tester.tap(find.text('reprendre'));
        await settle(tester);
        expect(find.textContaining('a été effacé'), findsOneWidget);
        expect(places.single, containsPair('id', 'rec-$_id'));
        expect(places.single, containsPair('remove', true));
      });
    });

    testWidgets('Ma TV se tait : c’est dit, et la place reste', (tester) {
      ids = null;
      return run(tester, home, () async {
        await tester.tap(find.text('reprendre'));
        await settle(tester);
        expect(find.textContaining('Ma TV ne répond pas'), findsOneWidget);
        expect(places, isEmpty);
      });
    });
  });

  test('l’Accueil écarte les enregistrements effacés, et eux seuls', () async {
    final list = [_place('rec-$_id'), _place('rec-ffffffffffff'), _place('ftv-0123456789')];
    final forgotten = <String>[];
    Future<List<String>> kept(MaTvRecordings? recs) async => [
      for (final p in await HomeViewModel.withoutDeletedRecordings(
        list,
        () async => recs,
        forget: (p) => forgotten.add(p.id),
      ))
        p.id,
    ];
    // Sans réponse, on ne sait pas : tout reste.
    expect(await kept(null), hasLength(3));
    // Une liste vide : cachés, mais pas oubliés.
    expect(await kept(const MaTvRecordings()), ['ftv-0123456789']);
    expect(forgotten, isEmpty);
    expect(await kept(MaTvRecordings(items: [_rec(_id)])), ['rec-$_id', 'ftv-0123456789']);
    expect(forgotten, ['rec-ffffffffffff']);
    // Rien à vérifier : Ma TV n'est pas dérangée.
    await HomeViewModel.withoutDeletedRecordings([_place('ftv-0123456789')], () => fail('demandé pour rien'));
  });

  test('la ligne de la carte', () {
    expect(HomeViewModel.resumeReplayLine(_place('ftv-0123456789')), 'Replay · reste 73 min');
    expect(HomeViewModel.resumeReplayLine(_place('rec-$_id')), 'Enregistrement · reste 73 min');
    expect(HomeViewModel.resumeReplayLine(_place('rec-$_id', dur: 0)), 'Enregistrement');
  });
}
