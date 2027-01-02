// Les épisodes d'une saison : la ligne s'ouvre sur celui où on en est, à
// l'écran et sous la télécommande.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_episode_row.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_widgets.dart';

void main() {
  Widget page(int start, {int count = 20}) => MaterialApp(
    home: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        VjodFocusable(
          autofocus: true,
          onTap: () {},
          builder: (_, _) => const SizedBox(width: 120, height: 40, child: Text('Saison')),
        ),
        VjodEpisodeRow(
          start: start,
          children: [
            for (var i = 1; i <= count; i++)
              VjodFocusable(
                onTap: () {},
                builder: (_, focused) => SizedBox(
                  width: 200,
                  height: 100,
                  child: Text(focused ? '[$i]' : '$i'),
                ),
              ),
          ],
        ),
      ],
    ),
  );

  Future<void> key(WidgetTester tester, LogicalKeyboardKey k) async {
    await tester.sendKeyEvent(k);
    await tester.pump();
    await tester.pump();
  }

  double leftOf(WidgetTester tester, String text) => tester.getTopLeft(find.text(text)).dx;

  testWidgets('descendre mène à l’épisode où on en est', (tester) async {
    await tester.pumpWidget(page(11));
    await tester.pump();
    expect(leftOf(tester, '12'), inInclusiveRange(0, 600), reason: 'il est déjà en vue');
    await key(tester, LogicalKeyboardKey.arrowDown);
    expect(find.text('[12]'), findsOneWidget);
    expect(leftOf(tester, '[12]'), inInclusiveRange(0, 600));
  });

  testWidgets('la ligne retient l’épisode quitté', (tester) async {
    await tester.pumpWidget(page(11));
    await tester.pump();
    await key(tester, LogicalKeyboardKey.arrowDown);
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(find.text('[13]'), findsOneWidget);
    await key(tester, LogicalKeyboardKey.arrowUp);
    expect(find.text('[13]'), findsNothing);
    await key(tester, LogicalKeyboardKey.arrowDown);
    expect(find.text('[13]'), findsOneWidget);
  });

  testWidgets('au retour du lecteur, la suite remplace l’épisode retenu', (tester) async {
    await tester.pumpWidget(page(11));
    await tester.pump();
    await key(tester, LogicalKeyboardKey.arrowDown);
    await key(tester, LogicalKeyboardKey.arrowRight);
    await tester.pumpWidget(page(15));
    await tester.pump();
    expect(find.text('[13]'), findsOneWidget, reason: 'la sélection ne saute pas toute seule');
    await key(tester, LogicalKeyboardKey.arrowUp);
    await key(tester, LogicalKeyboardKey.arrowDown);
    expect(find.text('[16]'), findsOneWidget);
  });

  testWidgets('« À suivre » arrivé après coup place la ligne', (tester) async {
    await tester.pumpWidget(page(0));
    await tester.pump();
    await tester.pumpWidget(page(11));
    await tester.pump();
    expect(leftOf(tester, '12'), inInclusiveRange(0, 600));
  });

  testWidgets('une ligne déplacée au doigt ne bouge plus toute seule', (tester) async {
    await tester.pumpWidget(page(0));
    await tester.pump();
    await tester.drag(find.text('3'), const Offset(-300, 0));
    await tester.pumpAndSettle();
    final before = leftOf(tester, '4');
    await tester.pumpWidget(page(11));
    await tester.pump();
    expect(leftOf(tester, '4'), before);
  });

  testWidgets('une saison plus courte qu’avant ne casse rien', (tester) async {
    await tester.pumpWidget(page(11));
    await tester.pump();
    await tester.pumpWidget(page(0, count: 2));
    await tester.pump();
    await key(tester, LogicalKeyboardKey.arrowDown);
    expect(find.text('[1]'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
