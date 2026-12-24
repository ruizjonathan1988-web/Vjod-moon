// Films et Séries sur leurs étagères : les affiches se répartissent sur la
// largeur, la télécommande passe d'une étagère à l'autre, et rien ne saute
// quand la sélection arrive.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/screens/vjod/catalogue_screen.dart' show cataloguePills;
import 'package:moonfin/ui/widgets/vjod/vjod_shelf.dart';

void main() {
  test('le filtre choisi dans « Plus » reste en vue', () {
    expect(cataloguePills(0), [0, 1, 2]);
    expect(cataloguePills(2), [0, 1, 2]);
    expect(cataloguePills(5), [0, 1, 2, 5]);
  });

  test('les affiches remplissent la largeur, sans en sortir', () {
    for (final (width, card, gap) in const [
      (1036.0, 137.0, 23.0),
      (846.0, 115.0, 20.0),
      (328.0, 122.0, 11.0),
      (100.0, 122.0, 11.0),
    ]) {
      final fit = vjodShelfFit(width, card, gap);
      expect(fit.columns, greaterThanOrEqualTo(1));
      if (fit.columns > 1) {
        expect(fit.columns * card + (fit.columns - 1) * fit.gap, closeTo(width, 0.01));
        expect(fit.gap, greaterThanOrEqualTo(gap - 0.01));
      }
    }
  });

  Future<List<int>> pump(
    WidgetTester tester,
    VjodShelfKind kind, {
    double textScale = 1,
    bool named = false,
  }) async {
    final tapped = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: Scaffold(
            body: ListView(
              children: [
                for (var line = 0; line < 3; line++)
                  VjodShelfLine(
                    kind: kind,
                    count: line == 2 ? 2 : 4,
                    cardWidth: 90,
                    gap: 20,
                    scale: 0.8,
                    lit: line == 0,
                    card: (i, onFocus) => VjodShelfPoster(
                      kind: kind,
                      imageUrl: null,
                      title: 'Un titre plutôt long numéro ${line * 4 + i}',
                      detail: '★ 8,1 · 2024',
                      alwaysNamed: named,
                      label: line == 2 ? 'À demander' : null,
                      width: 90,
                      scale: 0.8,
                      autofocus: line == 0 && i == 0,
                      onTap: () => tapped.add(line * 4 + i),
                      onFocus: onFocus,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return tapped;
  }

  for (final kind in VjodShelfKind.values) {
    testWidgets('${kind.name} : la télécommande descend d’étagère en étagère', (tester) async {
      final tapped = await pump(tester, kind);
      final before = tester.getTopLeft(find.byType(VjodShelfLine).at(1));
      for (final k in [
        LogicalKeyboardKey.enter,
        LogicalKeyboardKey.arrowRight,
        LogicalKeyboardKey.enter,
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.enter,
      ]) {
        await tester.sendKeyEvent(k);
        await tester.pumpAndSettle();
      }
      expect(tapped, [0, 1, 5]);
      expect(tester.getTopLeft(find.byType(VjodShelfLine).at(1)), before);
      expect(tester.takeException(), isNull);
    });

    testWidgets('${kind.name} : rien ne déborde en gros texte', (tester) async {
      await pump(tester, kind, textScale: 1.6, named: true);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('sans sélection, seul ce qui n’est pas prêt porte un mot', (tester) async {
    await pump(tester, VjodShelfKind.films);
    expect(find.text('À demander'), findsNWidgets(2));
    // Une seule affiche est choisie : son détail, et le sien seulement.
    expect(find.text('★ 8,1 · 2024'), findsOneWidget);
  });
}
