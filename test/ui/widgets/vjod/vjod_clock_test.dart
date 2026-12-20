// L'heure dans la barre du haut de VJOD (demande de Jon, 20/12) : visible
// sur la TV, le Fold et le téléphone, à jour à chaque minute, sans jamais
// faire déborder la barre d'un écran étroit.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_widgets.dart';

Future<void> _pump(WidgetTester tester, double width, Widget child) async {
  tester.view.physicalSize = Size(width, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: child)));
  await tester.pump();
}

VjodNavBar _bar({
  required List<VjodNavItem> tabs,
  required double scale,
  required DateTime Function() now,
}) => VjodNavBar(
  tabs: tabs,
  scale: scale,
  onSearch: () {},
  onAvatar: () {},
  avatarInitial: 'J',
  leading: const SizedBox(width: 32, height: 32),
  beforeAvatar: const SizedBox(width: 32, height: 32),
  clock: VjodClock(scale: scale, now: now),
  searchHint: 'Film, série, acteur, chaîne…',
);

void main() {
  testWidgets('heure 1 : affichée en 24 h, avec le zéro des minutes', (tester) async {
    await _pump(tester, 412, VjodClock(now: () => DateTime(2026, 12, 20, 9, 5)));
    expect(find.text('09:05'), findsOneWidget);
  });

  testWidgets('heure 2 : passe à la minute suivante toute seule', (tester) async {
    var now = DateTime(2026, 12, 20, 21, 59, 50);
    await _pump(tester, 412, VjodClock(now: () => now));
    expect(find.text('21:59'), findsOneWidget);
    now = DateTime(2026, 12, 20, 22, 0, 0);
    await tester.pump(const Duration(seconds: 10));
    expect(find.text('22:00'), findsOneWidget);
    now = DateTime(2026, 12, 20, 22, 1, 0);
    await tester.pump(const Duration(seconds: 60));
    expect(find.text('22:01'), findsOneWidget);
  });

  testWidgets('heure 3 : format 12 h si le profil l’a choisi', (tester) async {
    await _pump(
      tester,
      412,
      VjodClock(use24Hour: false, now: () => DateTime(2026, 12, 20, 22, 23)),
    );
    expect(find.text('10:23 PM'), findsOneWidget);
  });

  for (final w in [320.0, 344.0, 412.0]) {
    testWidgets('heure 4 : barre du téléphone à ${w.toInt()} px, heure visible sans débordement', (tester) async {
      await _pump(
        tester,
        w,
        _bar(tabs: const [], scale: 0.72, now: () => DateTime(2026, 12, 20, 22, 23)),
      );
      expect(tester.takeException(), isNull);
      final box = tester.getRect(find.text('22:23'));
      expect(box.right <= w, isTrue);
      expect(box.width > 0, isTrue);
    });
  }

  testWidgets('heure 5 : barre de la TV, l’heure suit les onglets', (tester) async {
    await _pump(
      tester,
      1280,
      _bar(
        tabs: [
          // Police des tests : chaque lettre est un carré, d'où des noms courts.
          for (final l in ['Un', 'Deux', 'Jeux'])
            VjodNavItem(label: l, onTap: () {}),
        ],
        scale: 1,
        now: () => DateTime(2026, 12, 20, 22, 23),
      ),
    );
    expect(tester.takeException(), isNull);
    final clock = tester.getRect(find.text('22:23'));
    final lastTab = tester.getRect(find.text('Jeux'));
    expect(clock.left >= lastTab.right, isTrue);
    expect(clock.right <= 1280, isTrue);
  });

  testWidgets('heure 6 : sans horloge fournie (réglage « jamais »), la barre n’en dessine pas', (tester) async {
    await _pump(
      tester,
      412,
      VjodNavBar(
        tabs: const [],
        onSearch: () {},
        onAvatar: () {},
        avatarInitial: 'J',
      ),
    );
    expect(find.byType(VjodClock), findsNothing);
  });

  testWidgets('heure 7 : sur la bande-annonce, grande et ombrée', (tester) async {
    await _pump(
      tester,
      1280,
      Stack(children: [
        Positioned(
          right: 64,
          top: 112,
          child: VjodClock(scale: 2, onPicture: true, now: () => DateTime(2026, 12, 20, 21, 45)),
        ),
      ]),
    );
    final text = tester.widget<Text>(find.text('21:45'));
    expect(text.style!.fontSize, 48);
    expect(text.style!.shadows, isNotEmpty);
    expect(tester.getRect(find.text('21:45')).right <= 1280 - 64, isTrue);
  });
}
