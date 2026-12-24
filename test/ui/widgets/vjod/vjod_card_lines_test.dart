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

/// Un bouton sous les cartes, toujours construit, qui prend le focus.
class _More extends StatelessWidget {
  const _More();

  @override
  Widget build(BuildContext context) => const Align(
    alignment: Alignment.centerLeft,
    child: Focus(
      child: SizedBox(width: 160, height: 48, child: Text('Voir plus')),
    ),
  );
}

void main() {
  late ScrollController scroll;

  setUp(() => scroll = ScrollController());
  tearDown(() => scroll.dispose());

  // L'écran de test fait 800 × 600 : quatre cartes par ligne.
  // [next] : les cartes du mois d'après, numérotées à la suite.
  Widget page(int count, {int next = 0}) => MaterialApp(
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
            if (next > 0) ...[
              const Text('Février'),
              VjodCardLines(
                width: box.maxWidth - 40,
                cardWidth: 165,
                spacing: 15,
                runSpacing: 18,
                count: next,
                card: (i) => _Card(count + i),
              ),
            ],
            const _More(),
          ],
        ),
      ),
    ),
  );

  int? focused() => FocusManager.instance.primaryFocus?.context
      ?.findAncestorWidgetOfExactType<_Card>()
      ?.index;

  bool onMore() =>
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<_More>() !=
      null;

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
              const _More(),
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

  // Flutter prend ce qui existe plus bas, même loin de l'écran : le bouton
  // sous la grille est toujours là, la ligne d'après pas encore.
  testWidgets('la flèche gardée appuyée ne saute jamais au bouton du bas', (
    tester,
  ) async {
    await tester.pumpWidget(page(200));
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    for (var image = 1; image <= 20; image++) {
      for (var i = 0; i < 5; i++) {
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
      }
      expect(focused(), image * 4, reason: 'une ligne par image');
      await tester.pump();
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowUp);
    for (var image = 19; image >= 1; image--) {
      for (var i = 0; i < 5; i++) {
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowUp);
      }
      expect(focused(), image * 4);
      await tester.pump();
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowUp);
  });

  testWidgets('ni aux cartes du mois suivant', (tester) async {
    await tester.pumpWidget(page(80, next: 80));
    await tester.pump();

    for (var i = 0; i < 8; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    }
    expect(focused(), 4);

    // Le mois suivant vient à son tour, à sa première ligne.
    for (var line = 2; line <= 21; line++) {
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      expect(focused(), line * 4);
    }
  });

  testWidgets('le bouton du bas reste atteignable, page longue ou courte', (
    tester,
  ) async {
    for (final count in [40, 3]) {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(page(count));
      await tester.pump();
      expect(focused(), 0);
      for (var line = 1; line < (count / 4).ceil(); line++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        expect(focused(), line * 4);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(onMore(), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(focused(), ((count / 4).ceil() - 1) * 4);
    }
  });

  testWidgets('gauche et droite ne sont pas retenues', (tester) async {
    await tester.pumpWidget(page(200));
    await tester.pump();

    for (var i = 1; i <= 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      expect(focused(), i);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    expect(focused(), 6);
  });
}
