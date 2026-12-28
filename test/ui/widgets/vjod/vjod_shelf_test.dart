// Films et Séries sur leurs étagères : les affiches se répartissent sur la
// largeur, la télécommande passe d'une étagère à l'autre, et rien ne saute
// quand la sélection arrive.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/screens/vjod/catalogue_screen.dart' show cataloguePills;
import 'package:moonfin/ui/widgets/offline_aware_image.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_card_lines.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_plank.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_section.dart';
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
                    cell: 110,
                    posterHeight: 135,
                    scale: 0.8,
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
                      imageUrl: null,
                      title: 'Un titre plutôt long numéro ${line * 4 + i}',
                      detail: '★ 8,1 · 2024',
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
      await pump(tester, kind, textScale: 1.6);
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
                    cell: 110,
                    posterHeight: 135,
                    scale: 0.8,
                    card: (i) => VjodShelfPoster(
                      key: GlobalObjectKey(nodes[row[i]]!),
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

    int light(int row) => find
        .descendant(of: find.byType(VjodShelfLine).at(row), matching: find.byType(VjodPlankLight))
        .evaluate()
        .length;

    await show(['a', 'bcd']);
    nodes['c']!.requestFocus();
    await tester.pumpAndSettle();
    // Dans sa rangée, puis d'une rangée à l'autre.
    for (final (rows, at) in const [(['a', 'cbd'], 1), (['ac', 'bd'], 0)]) {
      await show(rows);
      expect(nodes['c']!.hasFocus, isTrue);
      expect([light(0), light(1)], at == 0 ? [1, 0] : [0, 1], reason: 'un seul choisi');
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
                cell: 152,
                posterHeight: 225,
                scale: 1,
                count: nodes.length,
                card: (i) => VjodShelfPoster(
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
    for (final films in [true, false]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 120,
                child: films
                    ? VjodFilmFrame(
                        imageUrl: null,
                        title: 'Un titre',
                        frameWidth: 90,
                        scale: 0.8,
                        action: const Text('Regarder'),
                        onTap: () {},
                      )
                    : VjodShelfPoster(
                        imageUrl: null,
                        title: 'Un titre',
                        width: 90,
                        scale: 0.8,
                        action: const Text('Regarder'),
                        onTap: () {},
                      ),
              ),
            ),
          ),
        ),
      );
      expect(find.text('Un titre'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Un titre')).dy,
        lessThan(tester.getTopLeft(find.text('Regarder')).dy),
      );
    }
  });

  testWidgets('une série : titre et note écrits au repos, lumière sous la seule choisie', (tester) async {
    await pump(tester, VjodShelfKind.series);
    expect(find.text('★ 8,1 · 2024'), findsNWidgets(8));
    expect(find.text('À demander'), findsNWidgets(2));
    expect(find.byType(VjodPlank), findsNWidgets(3));
    expect(find.byType(VjodPlankLight), findsOneWidget);
    expect(tester.widget<VjodPlankLight>(find.byType(VjodPlankLight)).color, VjodSection.series.color);
  });

  test('films et séries : cinq de front, trois sur un téléphone, à tous les formats', () {
    for (final (width, narrow) in const [(864.0, false), (1792.0, false), (942.0, false), (312.0, true)]) {
      final films = vjodFilmGrid(width, 0.8, narrow: narrow);
      final series = vjodSeriesGrid(width, 0.8, narrow: narrow);
      expect(vjodShelfFit(width, films.cell, 0).columns, narrow ? 3 : 5);
      expect(films.frame, series.poster, reason: 'même taille d’affiche');
      expect(films.frame, lessThan(films.cell));
      expect(series.poster, lessThan(series.cell));
    }
  });

  testWidgets('séries : la même marge à gauche et à droite de l’étagère', (tester) async {
    for (final (width, narrow) in const [
      (864.0, false),
      (1792.0, false),
      (942.0, false),
      (702.0, false),
      (435.0, true),
      (312.0, true),
    ]) {
      tester.view.physicalSize = Size(width + 40, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final grid = vjodSeriesGrid(width, 0.8, narrow: narrow);
      final scroll = ScrollController();
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: VjodCardPage(
            controller: scroll,
            margin: 20,
            cacheExtent: 100,
            parts: [
              VjodShelves(
                kind: VjodShelfKind.series,
                width: width,
                cell: grid.cell,
                lastCell: grid.poster,
                posterHeight: grid.poster * 1.5,
                scale: 0.8,
                count: 7,
                card: (i) => VjodShelfPoster(
                  key: ValueKey(i),
                  imageUrl: null,
                  title: 'Une série au titre plutôt long $i',
                  width: grid.poster,
                  scale: 0.8,
                  onTap: () {},
                ),
              ),
            ],
          ),
        ),
      ));
      await tester.pump();
      final columns = narrow ? 3 : 5;
      Rect art(int i) => tester.getRect(find.descendant(
        of: find.byKey(ValueKey(i)),
        matching: find.byKey(const ValueKey('affiche')),
      ));
      final plank = tester.getRect(find.byType(VjodPlank).first);
      expect(
        plank.right - art(columns - 1).right,
        closeTo(art(0).left - plank.left, 0.5),
        reason: 'largeur $width',
      );
      // Toutes au même écart, et la rangée suivante dessous.
      expect(art(columns - 1).top, art(0).top);
      expect(art(2).left - art(1).left, closeTo(art(1).left - art(0).left, 0.01));
      expect(art(columns).left, art(0).left);
      expect(art(columns).top, greaterThan(art(0).bottom));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      scroll.dispose();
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

  testWidgets('choisir une série ne recharge pas son affiche', (tester) async {
    final node = FocusNode();
    addTearDown(node.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 120,
            child: VjodShelfPoster(
              imageUrl: '/aucune/affiche.webp',
              title: 'Un titre',
              width: 90,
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
