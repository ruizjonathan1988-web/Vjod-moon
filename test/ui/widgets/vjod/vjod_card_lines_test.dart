import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_card_lines.dart';

class _Card extends StatelessWidget {
  const _Card(this.index);

  final int index;

  @override
  Widget build(BuildContext context) => Focus(
    autofocus: index == 0,
    child: SizedBox(width: 165, height: 290, child: Text('carte $index')),
  );
}

void main() {
  late ScrollController scroll;

  setUp(() => scroll = ScrollController());
  tearDown(() => scroll.dispose());

  // L'écran de test fait 800 × 600 : quatre cartes par ligne.
  Widget page(int count) => MaterialApp(
    home: Scaffold(
      body: LayoutBuilder(
        builder: (context, box) => VjodCardPage(
          controller: scroll,
          margin: 20,
          parts: [
            const Text('Sur le serveur'),
            VjodCardLines(
              width: box.maxWidth - 40,
              cardWidth: 165,
              spacing: 15,
              runSpacing: 18,
              count: count,
              card: _Card.new,
            ),
            const Text('Voir plus'),
          ],
        ),
      ),
    ),
  );

  int? focused() => FocusManager.instance.primaryFocus?.context
      ?.findAncestorWidgetOfExactType<_Card>()
      ?.index;

  testWidgets('les cartes sont là où un Wrap les mettrait', (tester) async {
    Offset at(int i) => tester.getTopLeft(find.text('carte $i'));

    await tester.pumpWidget(page(10));
    final lines = [for (var i = 0; i < 8; i++) at(i)];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 40),
            children: [
              const Text('Sur le serveur'),
              Wrap(
                spacing: 15,
                runSpacing: 18,
                children: [for (var i = 0; i < 10; i++) _Card(i)],
              ),
              const Text('Voir plus'),
            ],
          ),
        ),
      ),
    );
    expect(lines, [for (var i = 0; i < 8; i++) at(i)]);
  });

  testWidgets('seules les lignes proches sont construites', (tester) async {
    await tester.pumpWidget(page(200));
    expect(
      find.byType(_Card, skipOffstage: false).evaluate().length,
      lessThan(30),
    );

    // Tout finit quand même par arriver.
    await tester.scrollUntilVisible(
      find.text('Voir plus'),
      500,
      scrollable: find.byType(Scrollable).first,
      maxScrolls: 100,
    );
    expect(find.text('carte 199'), findsOneWidget);
    expect(find.text('carte 0', skipOffstage: false), findsNothing);
  });

  testWidgets('chaque flèche avance d’une ligne, à l’aller comme au retour', (
    tester,
  ) async {
    await tester.pumpWidget(page(200));
    await tester.pump();
    expect(focused(), 0);

    for (var line = 1; line <= 20; line++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(focused(), line * 4);
    }
    for (var line = 19; line >= 0; line--) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(focused(), line * 4);
    }
  });

  testWidgets('une flèche plus rapide que l’écran ne perd pas la place', (
    tester,
  ) async {
    await tester.pumpWidget(page(200));
    await tester.pump();

    // Aucune image entre les appuis : les lignes suivantes n'existent pas
    // encore.
    for (var i = 0; i < 8; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      expect(focused(), isNotNull);
    }
    await tester.pump();
    final before = focused()!;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(focused(), before + 4);
  });
}
