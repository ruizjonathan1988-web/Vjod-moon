// Films et Séries sur leurs étagères : les affiches se répartissent sur la
// largeur, la télécommande passe d'une étagère à l'autre, et rien ne saute
// quand la sélection arrive.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/screens/vjod/catalogue_screen.dart' show cataloguePills;
import 'package:moonfin/ui/widgets/offline_aware_image.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_card_lines.dart';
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
    final nodes = [for (var i = 0; i < 12; i++) FocusNode()];
    addTearDown(() {
      for (final n in nodes) {
        n.dispose();
      }
    });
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
                    nodes: nodes.sublist(line * 4, line == 2 ? 10 : line * 4 + 4),
                    card: (i) => kind == VjodShelfKind.films
                        ? VjodFilmFrame(
                      imageUrl: null,
                      title: 'Un titre plutôt long numéro ${line * 4 + i}',
                      detail: '★ 8,1 · 2024',
                      label: line == 2 ? 'Demandé' : null,
                      frameWidth: 60,
                      scale: 0.8,
                      autofocus: line == 0 && i == 0,
                      onTap: () => tapped.add(line * 4 + i),
                      focusNode: nodes[line * 4 + i],
                    )
                        : VjodShelfPoster(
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
                      focusNode: nodes[line * 4 + i],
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

  testWidgets('une affiche qui change de rangée garde la sélection, l’anneau et la lumière', (tester) async {
    final nodes = {for (final n in 'abcd'.split('')) n: FocusNode()};
    addTearDown(() {
      for (final n in nodes.values) {
        n.dispose();
      }
    });
    final tapped = <String>[];
    Future<void> show(List<String> rows) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                for (final row in rows)
                  VjodShelfLine(
                    key: ValueKey(row[0]),
                    kind: VjodShelfKind.series,
                    count: row.length,
                    cardWidth: 90,
                    gap: 20,
                    scale: 0.8,
                    nodes: [for (final n in row.split('')) nodes[n]!],
                    card: (i) => VjodShelfPoster(
                      key: GlobalObjectKey(nodes[row[i]]!),
                      kind: VjodShelfKind.series,
                      imageUrl: null,
                      title: row[i],
                      detail: 'note ${row[i]}',
                      width: 90,
                      scale: 0.8,
                      focusNode: nodes[row[i]],
                      onTap: () => tapped.add(row[i]),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    double light(int row) => tester
        .widget<AnimatedOpacity>(find.descendant(of: find.byType(VjodShelfLine).at(row), matching: find.byType(AnimatedOpacity)))
        .opacity;

    await show(['a', 'bcd']);
    nodes['c']!.requestFocus();
    await tester.pumpAndSettle();
    // Dans sa rangée, puis d'une rangée à l'autre.
    for (final (rows, at) in const [(['a', 'cbd'], 1), (['ac', 'bd'], 0)]) {
      await show(rows);
      expect(nodes['c']!.hasFocus, isTrue);
      expect(find.text('note c'), findsOneWidget);
      expect(find.textContaining('note '), findsOneWidget, reason: 'un seul choisi');
      expect([light(0) > 0, light(1) > 0], [at == 0, at == 1]);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    }
    expect(tapped, ['c', 'c']);
  });

  // Un bouton sous cent affiches : construit d'avance, il attirerait la
  // sélection si l'étagère suivante n'existait pas encore.
  testWidgets('seules les étagères proches existent, et la flèche gardée appuyée n’en saute aucune', (tester) async {
    final nodes = [for (var i = 0; i < 100; i++) FocusNode()];
    final scroll = ScrollController();
    addTearDown(() {
      scroll.dispose();
      for (final n in nodes) {
        n.dispose();
      }
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VjodCardPage(
            controller: scroll,
            margin: 20,
            cacheExtent: 500,
            parts: [
              VjodShelves(
                kind: VjodShelfKind.series,
                width: 760,
                cardWidth: 150,
                minGap: 26,
                scale: 1,
                lit: true,
                nodes: nodes,
                card: (i) => VjodShelfPoster(
                  kind: VjodShelfKind.series,
                  imageUrl: null,
                  title: 'Titre $i',
                  width: 150,
                  scale: 1,
                  focusNode: nodes[i],
                  autofocus: i == 0,
                  onTap: () {},
                ),
              ),
              TextButton(onPressed: () {}, child: const Text('Voir plus')),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(VjodShelfPoster, skipOffstage: false).evaluate().length, lessThan(30));
    final columns = tester.widget<VjodShelfLine>(find.byType(VjodShelfLine).first).count;
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    for (var line = 1; line < (100 / columns).ceil(); line++) {
      for (var i = 0; i < 4; i++) {
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
      }
      expect(nodes.indexWhere((n) => n.hasFocus), line * columns, reason: 'une étagère par image');
      await tester.pump();
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
  });

  testWidgets('mode simple : le titre reste écrit au-dessus du bouton', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: VjodShelfPoster(
              kind: VjodShelfKind.films,
              imageUrl: null,
              title: 'Un titre',
              width: 90,
              scale: 0.8,
              alwaysNamed: true,
              action: const Text('Regarder'),
              onTap: () {},
            ),
          ),
        ),
      ),
    );
    // Dessiné à la place de l'affiche absente, et sous elle.
    expect(find.text('Un titre'), findsNWidgets(2));
    expect(
      tester.getTopLeft(find.text('Un titre').last).dy,
      lessThan(tester.getTopLeft(find.text('Regarder')).dy),
    );
  });

  testWidgets('sans sélection, seul ce qui n’est pas prêt porte un mot', (tester) async {
    await pump(tester, VjodShelfKind.series);
    expect(find.text('À demander'), findsNWidgets(2));
    // Une seule affiche est choisie : son détail, et le sien seulement.
    expect(find.text('★ 8,1 · 2024'), findsOneWidget);
  });

  test('les films : cinq de front, trois sur un téléphone, à tous les formats', () {
    for (final (width, narrow) in const [(864.0, false), (1792.0, false), (942.0, false), (312.0, true)]) {
      final grid = vjodFilmGrid(width, 0.8, narrow: narrow);
      expect(vjodShelfFit(width, grid.cell, 0).columns, narrow ? 3 : 5);
      expect(grid.frame, lessThan(grid.cell));
    }
  });

  testWidgets('un film : titre et note écrits au repos, lumière sur le seul choisi', (tester) async {
    await pump(tester, VjodShelfKind.films);
    expect(find.text('★ 8,1 · 2024'), findsNWidgets(8));
    expect(find.text('Demandé'), findsNWidgets(2));
    Finder halo() => find.byWidgetPredicate(
      (w) => w is Image && w.image == const AssetImage('assets/halos/halo-cadre.webp'),
    );
    expect(halo(), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(halo(), findsOneWidget);
  });

  testWidgets('choisir un film ne recharge pas son affiche', (tester) async {
    final node = FocusNode();
    addTearDown(node.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 120,
            child: VjodFilmFrame(
              imageUrl: '/aucune/affiche.webp',
              title: 'Un titre',
              frameWidth: 90,
              scale: 0.8,
              focusNode: node,
              onTap: () {},
            ),
          ),
        ),
      ),
    );
    final poster = tester.element(find.byType(OfflineAwareImage));
    node.requestFocus();
    await tester.pumpAndSettle();
    expect(tester.element(find.byType(OfflineAwareImage)), same(poster));
    node.unfocus();
    await tester.pumpAndSettle();
    expect(tester.element(find.byType(OfflineAwareImage)), same(poster));
  });
}
