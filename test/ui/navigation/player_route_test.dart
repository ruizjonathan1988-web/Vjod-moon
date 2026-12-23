import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/ui/navigation/destinations.dart';
import 'package:moonfin/ui/navigation/player_route.dart';

AggregatedItem _item(String type) => AggregatedItem(
  id: type,
  serverId: 'server',
  rawData: {'Id': type, 'Type': type},
);

void main() {
  late GoRouter router;

  setUp(() {
    router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const Text('accueil')),
        GoRoute(
          path: Destinations.videoPlayer,
          builder: (_, _) => const Text('film'),
        ),
        GoRoute(
          path: Destinations.audioPlayer,
          builder: (_, _) => const Text('musique'),
        ),
      ],
    );
  });

  tearDown(() => router.dispose());

  Future<void> show(WidgetTester tester, String type) async {
    showPlayerFor(router, _item(type));
    await tester.pumpAndSettle();
  }

  List<String> onScreen() => [
    for (final m in router.routerDelegate.currentConfiguration.matches)
      m.matchedLocation,
  ];

  testWidgets('deux films envoyés à la suite n’ouvrent qu’un lecteur', (
    tester,
  ) async {
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await show(tester, 'Movie');
    await show(tester, 'Episode');

    expect(onScreen(), ['/', Destinations.videoPlayer]);
  });

  testWidgets('un film envoyé pendant la musique prend l’écran', (
    tester,
  ) async {
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await show(tester, 'Audio');
    expect(find.text('musique'), findsOneWidget);
    await show(tester, 'Movie');

    expect(onScreen(), ['/', Destinations.videoPlayer]);
    expect(find.text('film'), findsOneWidget);
  });

  testWidgets('la musique envoyée pendant un film s’ouvre par-dessus', (
    tester,
  ) async {
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await show(tester, 'Movie');
    await show(tester, 'Audio');

    expect(onScreen(), [
      '/',
      Destinations.videoPlayer,
      Destinations.audioPlayer,
    ]);

    await show(tester, 'Movie');
    expect(onScreen(), [
      '/',
      Destinations.videoPlayer,
    ], reason: 'le premier lecteur reprend, sans en empiler un second');
  });
}
