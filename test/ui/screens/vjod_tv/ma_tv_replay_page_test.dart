import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/seerr_preferences.dart';
import 'package:moonfin/ui/screens/vjod_tv/ma_tv_replay_screen.dart';

import '../../widgets/bottom_nav/bottom_nav_fakes.dart';

http.Response _json(Object body) => http.Response(
  jsonEncode(body),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  setUp(() async {
    await setUpBottomNav();
    await GetIt.instance<SeerrPreferences>().setVjodTvSourcesJson(
      jsonEncode({'url': 'http://ma-tv.test', 'key': 'cle'}),
    );
  });

  tearDown(tearDownBottomNav);

  testWidgets('Ma TV se tait pendant une actualisation : « En direct » et les '
      'logos restent', (tester) {
    var lineup = _json({
      'chans': [
        {
          'id': 'france2',
          'num': 2,
          'name': 'France 2',
          'logo': 'http://ma-tv.test/f2.png',
        },
      ],
    });
    final logo = find.byWidgetPredicate(
      (w) => w is Image && w.semanticLabel == 'France 2',
    );

    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> refresh() async {
      unawaited(
        tester
            .state<RefreshIndicatorState>(find.byType(RefreshIndicator))
            .show(),
      );
      await settle();
    }

    return http.runWithClient(() async {
      usePhoneView(tester);
      await tester.pumpWidget(
        const MaterialApp(
          locale: Locale('fr'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MaTvReplayPageScreen(),
        ),
      );
      await settle();
      expect(find.text('En direct'), findsOneWidget);
      expect(logo, findsOneWidget);

      lineup = http.Response('', 500);
      await refresh();
      expect(find.text('En direct'), findsOneWidget);
      expect(logo, findsOneWidget);

      // Ma TV répond, et n'a plus la chaîne : la rangée s'en va.
      lineup = _json({'chans': <Object>[]});
      await refresh();
      expect(find.text('En direct'), findsNothing);
      expect(logo, findsNothing);
      expect(find.text('France 2'), findsOneWidget);
    }, () => MockClient((request) async => switch (request.url.path) {
      '/tv/api/replay/page' => _json({
        'chans': [
          {'chan': 'france-2', 'name': 'France 2', 'count': 3},
        ],
      }),
      '/tv/api/chans' => lineup,
      _ => _json(<String, Object>{}),
    }));
  });
}
