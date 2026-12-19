// « Ton année VJOD » : les pages défilent au doigt, à la télécommande et
// toutes seules, puis la carte de fin propose l'année des autres.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/vjod/vjod_year.dart';
import 'package:moonfin/ui/screens/vjod/vjod_year_screen.dart';

List<Object?> row(String who, String type, String name, int seconds, String at) => [who, type, name, '$seconds', at];

final plays = VjodYear.playsOf([
  row('Jon', 'Movie', 'Interstellar', 10140, '2026-01-02 21:10:00'),
  row('Jon', 'Episode', 'Malcolm - s01e01 - Pilote', 1320, '2026-03-14 23:00:00'),
  row('Jon', 'Episode', 'Malcolm - s01e02 - Suite', 1320, '2026-03-14 23:30:00'),
  row('Jon', 'Episode', 'Malcolm - s01e03 - Encore', 1320, '2026-03-14 23:55:00'),
  row('Jon', 'Episode', 'Koh-Lanta - S25E10', 2400, '2026-04-01 20:00:00'),
  row('Pauline', 'Movie', 'Dune', 9000, '2026-07-04 15:00:00'),
  row('Pauline', 'Movie', 'Barbie', 9000, '2026-07-06 14:00:00'),
]);

void main() {
  testWidgets('les pages de Jon, puis l’année de Pauline', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: VjodYearScreen(plays: plays, me: 'Jon')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Ton année'), findsOneWidget);
    expect(find.text('2026'), findsOneWidget);
    expect(find.text('Jon'), findsOneWidget);

    // Au doigt : à droite on avance.
    await tester.tapAt(const Offset(1100, 360));
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('2026 a commencé avec'), findsOneWidget);
    expect(find.text('Interstellar'), findsOneWidget);

    // À la télécommande : droite avance, gauche recule.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Cette année, tu as regardé'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('2026 a commencé avec'), findsOneWidget);

    // Toute seule au bout de 7 secondes.
    await tester.pump(const Duration(seconds: 6));
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Cette année, tu as regardé'), findsOneWidget);

    final seen = <String>{};
    for (var i = 0; i < 20 && find.text('Revoir').evaluate().isEmpty; i++) {
      for (final t in ['Ta série de l’année', 'Ton marathon', 'Tes films', 'Ton mois', 'Tu es…', 'À la maison, tu es']) {
        if (find.text(t).evaluate().isNotEmpty) seen.add(t);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(seconds: 2));
    }
    expect(seen, containsAll(['Ta série de l’année', 'Ton marathon', 'Tes films', 'Ton mois', 'Tu es…', 'À la maison, tu es']));
    expect(find.text('Revoir'), findsOneWidget);
    expect(find.text('Toute la maison'), findsOneWidget);

    await tester.ensureVisible(find.text('L’année de Pauline'));
    await tester.tap(find.text('L’année de Pauline'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Pauline'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('une année vide le dit', (tester) async {
    await tester.pumpWidget(MaterialApp(home: VjodYearScreen(plays: plays, me: 'Inconnu')));
    await tester.pump();
    // « Inconnu » n'a rien : on raconte toute la maison.
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('L’année de la maison'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
