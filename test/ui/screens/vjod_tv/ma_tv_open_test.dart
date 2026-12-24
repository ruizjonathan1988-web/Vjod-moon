import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moonfin/data/services/vjod/ma_tv.dart';
import 'package:moonfin/data/services/vjod/ma_tv_replay.dart';
import 'package:moonfin/data/services/vjod/tv_sources.dart';
import 'package:moonfin/ui/screens/vjod_tv/ma_tv_open.dart';
import 'package:moonfin/ui/screens/vjod_tv/ma_tv_player_screen.dart';
import 'package:moonfin/ui/screens/vjod_tv/ma_tv_replay_screen.dart';

class _Routes extends NavigatorObserver {
  final pushed = <Route<dynamic>>[];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      pushed.add(route);
}

void main() {
  const server = TvSourcesServer(url: 'https://h.example/checker', key: 'KEY');

  Future<BuildContext> page(WidgetTester tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );
    return context;
  }

  /// Laisse partir le message, pour ne garder aucun minuteur.
  Future<void> letGo(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
  }

  testWidgets('deux appuis sur une chaîne : une seule demande, et un message si Ma TV se tait', (tester) async {
    var asked = 0;
    var answer = Completer<http.Response>();
    final client = MaTvClient(
      server: server,
      httpClient: MockClient((_) {
        asked++;
        return answer.future;
      }),
    );
    final context = await page(tester);

    unawaited(openMaTvChannels(context, ['tf1', 'm6'], client: client));
    unawaited(openMaTvChannels(context, ['tf1', 'm6'], client: client));
    await tester.pump();
    expect(asked, 1);
    expect(find.textContaining('Ma TV ne répond pas'), findsNothing);

    answer.complete(http.Response('', 503));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Ma TV ne répond pas'), findsOneWidget);

    // L'appui d'après compte de nouveau.
    answer = Completer<http.Response>();
    unawaited(openMaTvChannels(context, ['tf1', 'm6'], client: client));
    await tester.pump();
    expect(asked, 2);
    answer.complete(http.Response('', 503));
    await tester.pump();
    await letGo(tester);
  });

  testWidgets('une chaîne retirée de Ma TV : c’est dit, et aucune autre ne s’ouvre', (tester) async {
    final client = MaTvClient(
      server: server,
      httpClient: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'chans': [
              {'id': 'm6', 'num': 6, 'name': 'M6'},
            ],
          }),
          200,
        ),
      ),
    );
    final context = await page(tester);

    unawaited(openMaTvChannels(context, ['tf1', 'm6'], client: client));
    await tester.pump();
    await tester.pump();
    expect(find.text('Cette chaîne n’est plus dans Ma TV.'), findsOneWidget);
    expect(find.textContaining('ne répond pas'), findsNothing);
    await letGo(tester);
  });

  group('un match sur trois chaînes, la première partie', () {
    MaTvClient without(List<Map<String, Object>> chans) => MaTvClient(
      server: server,
      httpClient: MockClient(
        (_) async => http.Response(jsonEncode({'chans': chans}), 200),
      ),
    );

    testWidgets('une autre des trois s’ouvre', (tester) async {
      final routes = _Routes();
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: [routes],
          home: Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      );
      routes.pushed.clear();
      unawaited(
        openMaTvChannels(
          context,
          ['c1', 'c2', 'c3'],
          anyOf: true,
          client: without([
            {'id': 'c2', 'num': 2, 'name': 'Sport 2'},
            {'id': 'c3', 'num': 3, 'name': 'Sport 3'},
          ]),
        ),
      );
      // Pas de `pump` : dessiné, le lecteur aurait besoin de toute l'appli.
      await tester.idle();
      await tester.idle();
      expect(routes.pushed, hasLength(1));
      final player =
          (routes.pushed.single as PageRoute<void>).buildPage(
                context,
                kAlwaysCompleteAnimation,
                kAlwaysDismissedAnimation,
              )
              as MaTvPlayerScreen;
      expect(player.channels.map((c) => c.id), ['c2', 'c3']);
      expect(player.startIndex, 0);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('plus aucune : c’est dit', (tester) async {
      final context = await page(tester);
      unawaited(
        openMaTvChannels(
          context,
          ['c1', 'c2'],
          anyOf: true,
          client: without(const []),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('Cette chaîne n’est plus dans Ma TV.'), findsOneWidget);
      await letGo(tester);
    });
  });

  group('reprendre un replay', () {
    Future<BuildContext> home(WidgetTester tester) async {
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (c) {
                context = c;
                return const SizedBox();
              },
            ),
          ),
        ),
      );
      return context;
    }

    testWidgets('Ma TV se tait : « Ouverture… » aussitôt, une seule demande, et la vraie raison', (tester) async {
      var asked = 0;
      final answer = Completer<http.Response>();
      final replay = MaTvReplay(
        server: server,
        httpClient: MockClient((_) {
          asked++;
          return answer.future;
        }),
      );
      final context = await home(tester);

      unawaited(resumeReplay(context, 'ep1', client: replay));
      unawaited(resumeReplay(context, 'ep1', client: replay));
      await tester.pump();
      expect(find.text('Ouverture…'), findsOneWidget);
      expect(asked, 1);

      answer.complete(http.Response('', 500));
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('Ma TV ne répond pas'), findsOneWidget);
      expect(find.textContaining('n’est plus au replay'), findsNothing);
      await letGo(tester);
    });

    testWidgets('l’épisode n’y est plus : c’est dit', (tester) async {
      final replay = MaTvReplay(
        server: server,
        httpClient: MockClient((_) async => http.Response('épisode inconnu', 404)),
      );
      final context = await home(tester);

      unawaited(resumeReplay(context, 'ep1', client: replay));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.textContaining('n’est plus au replay'), findsOneWidget);
      expect(find.textContaining('ne répond pas'), findsNothing);
      await letGo(tester);
    });
  });

  testWidgets('Ma TV qui ne finit pas de répondre : le message vient quand même', (tester) async {
    final client = MaTvClient(
      server: server,
      httpClient: MockClient((_) => Completer<http.Response>().future),
    );
    final context = await page(tester);

    unawaited(openMaTvChannels(context, ['tf1'], client: client));
    await tester.pump(const Duration(seconds: 9));
    await tester.pump();
    expect(find.textContaining('Ma TV ne répond pas'), findsOneWidget);
    // La demande, elle, s'arrête à son propre délai.
    await tester.pump(const Duration(seconds: 30));
    await letGo(tester);
  });
}
