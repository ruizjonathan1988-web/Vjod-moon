import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/screens/admin/libraries/admin_server_games_screen.dart';
import 'package:moonfin/util/games/server_games_setup.dart';

import '../../../util/games/server_games_fakes.dart';

void main() {
  late FakeLibraries libraries;
  late FakePlugins plugins;

  Future<void> pump(WidgetTester tester, {bool moonbase = true}) async {
    libraries = FakeLibraries([
      fakeFolder('Films', 'f1', ['/films']),
      fakeFolder('Jeux', 'j1', ['/media/Jeux']),
    ]);
    plugins = FakePlugins({
      'GamesEnabled': false,
      'GameLibraryIds': <String>[],
      'PublicServerUrl': 'https://exemple',
    }, installed: moonbase);
    final setup = ServerGamesSetup(
      libraries: libraries,
      plugins: plugins,
      environment: FakeEnvironment(const {'/media/Jeux'}),
      items: FakeItems(),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AdminServerGamesScreen(setup: setup)),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('liste les médiathèques et prévient que les jeux sont coupés', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('Jeux du serveur'), findsOneWidget);
    expect(find.text('Films'), findsOneWidget);
    expect(find.text('Jeux'), findsWidgets);
    expect(find.text('Les jeux sont désactivés dans Moonbase'), findsOneWidget);
    expect(find.text('Choisir le dossier'), findsOneWidget);
  });

  testWidgets('cocher une médiathèque l\'enregistre dans Moonbase', (
    tester,
  ) async {
    await pump(tester);
    final row = find.ancestor(
      of: find.text('/media/Jeux'),
      matching: find.byType(SwitchListTile),
    );
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(plugins.saved, hasLength(1));
    expect(plugins.saved.single['GameLibraryIds'], ['j1']);
    expect(plugins.saved.single['GamesEnabled'], isTrue);
    expect(plugins.saved.single['PublicServerUrl'], 'https://exemple');
    expect(
      find.text('« Jeux » est maintenant une bibliothèque de jeux.'),
      findsOneWidget,
    );
  });

  testWidgets('sans Moonbase : on le dit et rien ne s\'enregistre', (
    tester,
  ) async {
    await pump(tester, moonbase: false);
    expect(
      find.text('Moonbase n\'est pas installé sur le serveur'),
      findsOneWidget,
    );
    final row = find.ancestor(
      of: find.text('/media/Jeux'),
      matching: find.byType(SwitchListTile),
    );
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(plugins.saved, isEmpty);
  });
}
