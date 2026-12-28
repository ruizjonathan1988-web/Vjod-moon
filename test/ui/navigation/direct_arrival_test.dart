import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:moonfin/ui/navigation/destinations.dart';
import 'package:moonfin/ui/navigation/direct_arrival.dart';
import 'package:moonfin/ui/theme/app_theme.dart' as theme_pkg;
import 'package:moonfin/util/platform_detection.dart';
import 'package:moonfin/util/vjod_light.dart';

/// Après l'ouverture, l'Accueil d'une petite box se montre d'un coup : ni
/// fondu ni zoom de la page entière pendant qu'elle se construit. Partout
/// ailleurs, le passage d'une page à l'autre ne change pas.
void main() {
  tearDown(() {
    VjodLight.debugOverride = null;
    PlatformDetection.setTvMode(false);
    DirectArrival.prepare('');
  });

  Future<GoRouter> open(WidgetTester tester) async {
    GoRoute page(String path) => GoRoute(
          path: path,
          builder: (_, _) => Scaffold(body: Text('page $path')),
        );
    final router = GoRouter(
      initialLocation: Destinations.startup,
      routes: [
        page(Destinations.startup),
        page(Destinations.home),
        page('/autre'),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(
      theme: theme_pkg.AppTheme.darkTheme,
      routerConfig: router,
    ));
    await tester.pumpAndSettle();
    return router;
  }

  /// Ce que la page montre au milieu de son arrivée : opacité et taille.
  Future<(double, double)> midway(WidgetTester tester, String path) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final text = find.text('page $path');
    expect(text, findsOneWidget);
    var opacity = 1.0;
    var scale = 1.0;
    for (final fade in tester.widgetList<FadeTransition>(
      find.ancestor(of: text, matching: find.byType(FadeTransition)),
    )) {
      opacity *= fade.opacity.value;
    }
    for (final zoom in tester.widgetList<ScaleTransition>(
      find.ancestor(of: text, matching: find.byType(ScaleTransition)),
    )) {
      scale *= zoom.scale.value;
    }
    return (opacity, scale);
  }

  testWidgets('petit appareil : l’Accueil arrive d’un coup', (tester) async {
    VjodLight.debugOverride = true;
    final router = await open(tester);

    DirectArrival.prepare(Destinations.home);
    router.go(Destinations.home);

    expect(await midway(tester, Destinations.home), (1.0, 1.0));
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('seule l’arrivée après l’ouverture est directe', (tester) async {
    VjodLight.debugOverride = true;
    final router = await open(tester);

    DirectArrival.prepare(Destinations.home);
    router.go(Destinations.home);
    await tester.pumpAndSettle();
    router.go('/autre');
    expect((await midway(tester, '/autre')).$1, lessThan(1));
    await tester.pumpAndSettle();
    router.go(Destinations.home);
    expect((await midway(tester, Destinations.home)).$1, lessThan(1));
    await tester.pumpAndSettle();
  });

  testWidgets('une box qui n’est pas en marche allégée aussi, et l’Accueil '
      'garde son état quand sa page est redessinée', (tester) async {
    VjodLight.debugOverride = false;
    PlatformDetection.setTvMode(true);
    final router = await open(tester);

    DirectArrival.goHome(tester.element(find.text('page ${Destinations.startup}')));

    expect(await midway(tester, Destinations.home), (1.0, 1.0));
    final before = tester.element(find.text('page ${Destinations.home}'));
    router.push('/autre');
    await tester.pumpAndSettle();
    router.pop();
    await tester.pumpAndSettle();
    expect(tester.element(find.text('page ${Destinations.home}')), same(before));
    expect(
      find.ancestor(
        of: find.text('page ${Destinations.home}'),
        matching: find.byType(ScaleTransition),
      ),
      findsNothing,
    );
  });

  test('tous les écrans d’avant l’Accueil y vont directement', () {
    final screens = [
      ...Directory('lib/ui/screens/auth').listSync(),
      ...Directory('lib/ui/screens/setup').listSync(),
    ].whereType<File>();
    expect(screens, isNotEmpty);
    for (final screen in screens) {
      expect(
        screen.readAsStringSync(),
        isNot(contains('.go(Destinations.home)')),
        reason: '${screen.path} : passer par DirectArrival.goHome',
      );
    }
    expect(
      File('lib/ui/screens/auth/startup_screen.dart').readAsStringSync(),
      contains('DirectArrival.prepare(location);'),
    );
  });

  testWidgets('un appareil rapide garde son fondu', (tester) async {
    VjodLight.debugOverride = false;
    final router = await open(tester);

    DirectArrival.prepare(Destinations.home);
    router.go(Destinations.home);

    final (opacity, scale) = await midway(tester, Destinations.home);
    expect(opacity, lessThan(1));
    expect(scale, lessThan(1));
    await tester.pumpAndSettle();
  });

  testWidgets('une autre page que l’Accueil garde son fondu', (tester) async {
    VjodLight.debugOverride = true;
    final router = await open(tester);

    DirectArrival.prepare('/autre');
    router.go('/autre');

    expect((await midway(tester, '/autre')).$1, lessThan(1));
    await tester.pumpAndSettle();
  });
}
