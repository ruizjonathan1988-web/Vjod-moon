import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/focus/arrow_focus.dart';

/// L'appli dans un navigateur : sans aide, les flèches n'y font que défiler.
Widget browser(Widget page) => MaterialApp(
  shortcuts: const {
    SingleActivator(LogicalKeyboardKey.arrowUp): ScrollIntent(
      direction: AxisDirection.up,
    ),
    SingleActivator(LogicalKeyboardKey.arrowDown): ScrollIntent(
      direction: AxisDirection.down,
    ),
    SingleActivator(LogicalKeyboardKey.arrowLeft): ScrollIntent(
      direction: AxisDirection.left,
    ),
    SingleActivator(LogicalKeyboardKey.arrowRight): ScrollIntent(
      direction: AxisDirection.right,
    ),
  },
  builder: (context, child) => Focus(
    canRequestFocus: false,
    onKeyEvent: (_, event) => moveFocusWithArrow(event),
    child: child!,
  ),
  home: Scaffold(body: page),
);

void main() {
  FocusNode node(String name) {
    final node = FocusNode(debugLabel: name);
    addTearDown(node.dispose);
    return node;
  }

  Widget cell(FocusNode node) => Focus(
    focusNode: node,
    child: const SizedBox(width: 100, height: 60),
  );

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  testWidgets('les flèches vont d’un filtre à l’autre et descendent vers les affiches', (
    tester,
  ) async {
    final all = node('Tout');
    final iptv = node('IPTV');
    final poster = node('affiche');
    await tester.pumpWidget(
      browser(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [cell(all), cell(iptv)]),
            Expanded(
              child: ListView(
                children: [
                  Row(children: [cell(poster)]),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    all.requestFocus();
    await tester.pump();

    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(iptv.hasPrimaryFocus, isTrue);

    // Alt et une flèche : la page précédente du navigateur.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    expect(iptv.hasPrimaryFocus, isTrue);

    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(poster.hasPrimaryFocus, isTrue);

    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(poster.hasPrimaryFocus, isFalse);
  });

  testWidgets('quand il n’y a plus rien plus bas, la page défile encore', (
    tester,
  ) async {
    final last = node('dernier bouton');
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      browser(
        ListView(
          controller: scroll,
          children: [cell(last), const SizedBox(height: 3000)],
        ),
      ),
    );
    last.requestFocus();
    await tester.pump();

    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(scroll.offset, greaterThan(0));
    expect(last.hasPrimaryFocus, isTrue);
  });

  testWidgets('un champ de texte garde ses flèches', (tester) async {
    final field = node('champ');
    await tester.pumpWidget(
      browser(
        Column(
          children: [
            TextField(focusNode: field),
            cell(node('bouton')),
          ],
        ),
      ),
    );
    field.requestFocus();
    await tester.pump();

    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(field.hasPrimaryFocus, isTrue);
  });
}
