import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moonfin/data/services/vjod/ma_tv.dart';
import 'package:moonfin/data/services/vjod/tv_sources.dart';
import 'package:moonfin/ui/screens/vjod_tv/ma_tv_open.dart';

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
