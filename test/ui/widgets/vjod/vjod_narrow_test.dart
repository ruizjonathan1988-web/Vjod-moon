// VJOD 5.38 : avant chaque publication, les pièces qui ont déjà débordé sur
// un Fold fermé sont dessinées en écran étroit. Un débordement fait échouer
// la vérification au lieu d'arriver sur le téléphone.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_action_sheet.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_widgets.dart';

const _widths = [320.0, 344.0, 412.0];

Future<void> _at(WidgetTester tester, double width, Widget child) async {
  tester.view.physicalSize = Size(width, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: child)));
  await tester.pumpAndSettle();
}

void main() {
  for (final w in _widths) {
    testWidgets('filtres de Films et Séries à ${w.toInt()} px : tout est visible', (tester) async {
      const options = ['Tout', 'Sur le serveur', 'À regarder (IPTV)', 'Télé et replay', 'Bientôt', 'À demander'];
      await _at(
        tester,
        w,
        Padding(
          padding: const EdgeInsets.all(16),
          child: VjodSegmented(options: options, selected: 0, onSelect: (_) {}),
        ),
      );
      expect(tester.takeException(), isNull);
      for (final o in options) {
        final box = tester.getRect(find.text(o));
        expect(box.right <= w, isTrue, reason: '« $o » sort de l’écran');
      }
    });

    testWidgets('barre du bas à ${w.toInt()} px', (tester) async {
      await _at(
        tester,
        w,
        Align(
          alignment: Alignment.bottomCenter,
          child: VjodBottomBar(tabs: [
            for (final l in ['Accueil', 'Films', 'Séries', 'Direct', 'Plus'])
              VjodNavItem(label: l, icon: Icons.circle, onTap: () {}, badge: l == 'Plus' ? 9 : null),
          ]),
        ),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('fiche d’un match à ${w.toInt()} px', (tester) async {
      await _at(
        tester,
        w,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showVjodActionSheet(
              context,
              title: 'Stade Toulousain – Union Bordeaux-Bègles',
              subtitle: 'Demain 21:05 · Top 14 · Canal+ Sport 360',
              actions: const [
                VjodSheetAction('watch', Icons.play_arrow_rounded, 'Regarder la chaîne maintenant'),
                VjodSheetAction('rec', Icons.fiber_manual_record_rounded, 'Enregistrer le match', accent: true),
                VjodSheetAction('remind', Icons.notifications_none_rounded, 'Me prévenir au coup d’envoi'),
                VjodSheetAction('team', Icons.star_border_rounded, 'Suivre Union Bordeaux-Bègles'),
              ],
            ),
            child: const Text('ouvrir'),
          ),
        ),
      );
      await tester.tap(find.text('ouvrir'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Enregistrer le match'), findsOneWidget);
    });
  }
}
