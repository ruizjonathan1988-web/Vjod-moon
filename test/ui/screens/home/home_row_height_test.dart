import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/screens/home/home_row_shift.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_widgets.dart';

// La place d'une rangée est calculée avant de la dessiner. Le titre de VJOD
// n'y comptait pas : au démarrage, une rangée débordait sur la suivante.
void main() {
  const above = 22.0, below = 6.0;

  Future<void> pumpRow(
    WidgetTester tester, {
    required double scale,
    required double child,
    required double Function(double header) extent,
    Widget? trailing,
    double textScale = 1,
  }) => tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
        child: Material(
          child: Align(
            alignment: Alignment.topLeft,
            child: Builder(
              builder: (context) => SizedBox(
                height: extent(
                  above +
                      below +
                      VjodRowHeader.heightFor(
                        context,
                        scale: scale,
                        withChoices: trailing != null,
                      ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: above, bottom: below),
                      child: VjodRowHeader(
                        title: 'De quoi as-tu envie ?',
                        scale: scale,
                        trailing: trailing,
                      ),
                    ),
                    SizedBox(height: child),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  // Box, téléphone et Fold, grand écran.
  for (final scale in [0.75, 0.72, 1.2]) {
    testWidgets('échelle $scale : la rangée des envies tient dans sa place', (
      tester,
    ) async {
      // L'ancienne place : les pastilles et 34 points pour le titre.
      await pumpRow(tester, scale: scale, child: 70, extent: (_) => 104);
      expect(tester.takeException(), isFlutterError, reason: 'le défaut');

      await tester.pumpWidget(const SizedBox());
      await pumpRow(
        tester,
        scale: scale,
        child: 70,
        extent: (header) =>
            homeRowExtentFor(estimated: 104, needed: header + 70),
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('le choix Films ou Séries à droite et un grand texte comptent', (
    tester,
  ) async {
    for (final textScale in [1.0, 1.6]) {
      await pumpRow(
        tester,
        scale: 0.75,
        child: 200,
        textScale: textScale,
        extent: (header) =>
            homeRowExtentFor(estimated: 100, needed: header + 200),
        trailing: VjodSegmented(
          scale: 0.75,
          options: const ['Films', 'Séries'],
          selected: 0,
          onSelect: (_) {},
        ),
      );
      expect(tester.takeException(), isNull);
    }
  });

  test('une rangée qui a déjà la place ne bouge pas', () {
    expect(homeRowExtentFor(estimated: 484, needed: 480), 484);
  });

  test('l’air au-dessus ne prend jamais la place du contenu', () {
    expect(homeRowTopAir(wanted: 20, extent: 500, needed: 490), 10);
    expect(homeRowTopAir(wanted: 20, extent: 500, needed: 400), 20);
    expect(homeRowTopAir(wanted: 20, extent: 500, needed: 510), 0);
    expect(homeRowTopAir(wanted: -5, extent: 500, needed: 0), 0);
  });
}
