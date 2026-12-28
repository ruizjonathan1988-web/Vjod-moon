// Les pages vides : un dessin qui existe, une phrase, un bouton qui marche, et
// rien qui déborde, même sur une petite télé en grandes lettres.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_empty.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_retry.dart';

void main() {
  test('chaque dessin est dans l’appli', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    for (final art in VjodEmptyArt.values) {
      expect((await rootBundle.load(art.asset)).lengthInBytes, greaterThan(500), reason: art.name);
    }
  });

  Future<void> show(WidgetTester tester, Widget page, {Size size = const Size(960, 540), double text = 1}) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('fr'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: page),
      ),
    );
    await tester.pump();
  }

  testWidgets('une panne garde son message et son bouton, choisi d’office', (tester) async {
    var asked = 0;
    await show(
      tester,
      VjodRetry(
        art: VjodEmptyArt.server,
        title: 'Le serveur ne répond pas',
        message: 'Impossible de joindre le serveur.',
        autofocus: true,
        onRetry: () => asked++,
      ),
    );
    expect(find.text('LE SERVEUR NE RÉPOND PAS'), findsOneWidget);
    expect(find.text('Impossible de joindre le serveur.'), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(asked, 1);
  });

  testWidgets('sans titre, « Réessayer » reste une simple ligne', (tester) async {
    await show(tester, VjodRetry(message: 'Pas de réponse.', onRetry: () {}));
    expect(find.byType(VjodEmpty), findsNothing);
    expect(find.text('Réessayer'), findsOneWidget);
  });

  for (final (size, text) in const [(Size(960, 540), 1.6), (Size(344, 882), 1.6), (Size(640, 300), 1.0)]) {
    testWidgets('rien ne déborde à $size, lettres × $text', (tester) async {
      await show(
        tester,
        VjodEmpty(
          art: VjodEmptyArt.route,
          title: 'Rien en route',
          message: 'Ce que tu demandes se suit ici, de la demande à l’arrivée.',
          action: 'Trouver un film',
          onAction: () {},
        ),
        size: size,
        text: text,
      );
      expect(tester.takeException(), isNull);
    });
  }
}
