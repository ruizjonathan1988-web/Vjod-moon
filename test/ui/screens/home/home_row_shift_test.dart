import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/models/home_row.dart';
import 'package:moonfin/ui/screens/home/home_arrange.dart';
import 'package:moonfin/ui/screens/home/home_row_shift.dart';

void main() {
  HomeRowShift classify({
    bool overlayActive = true,
    bool fullScreenV2 = true,
    bool classicMode = false,
    bool isFocusedRow = false,
    int rowDistance = 2,
    double rowViewportTop = 300,
    double rowExtent = 200,
    double viewportHeight = 1080,
    double overlayBottom = 100,
    double classicClipTop = 0,
  }) => homeRowShiftFor(
    overlayActive: overlayActive,
    fullScreenV2: fullScreenV2,
    classicMode: classicMode,
    isFocusedRow: isFocusedRow,
    rowDistance: rowDistance,
    rowViewportTop: rowViewportTop,
    rowExtent: rowExtent,
    viewportHeight: viewportHeight,
    overlayBottom: overlayBottom,
    classicClipTop: classicClipTop,
  );

  test('nothing active draws the row as is', () {
    expect(
      classify(overlayActive: false, fullScreenV2: false),
      HomeRowShift.none,
    );
  });

  test('classic mode only clips, and only when there is something to clip', () {
    expect(classify(classicMode: true, classicClipTop: 0), HomeRowShift.none);
    final clipped = classify(classicMode: true, classicClipTop: 40);
    expect(clipped.clipTop, 40);
    expect(clipped.hidden, isFalse);
    expect(clipped.opacity, 1.0);
    expect(clipped.needsClip, isTrue);
  });

  test('the focused row is never hidden or faded', () {
    expect(classify(isFocusedRow: true, rowDistance: 0), HomeRowShift.none);
  });

  test('neighbours stay mounted, invisible and untouchable', () {
    final shift = classify(rowDistance: 1);
    expect(shift.hidden, isFalse);
    expect(shift.opacity, 0.0);
    expect(shift.ignorePointer, isTrue);
  });

  test('far rows off screen are hidden but keep their elements', () {
    final below = classify(rowDistance: 2, rowViewportTop: 2000);
    expect(below.hidden, isTrue);
    expect(below.opacity, 0.0);
    final above = classify(rowDistance: 3, rowViewportTop: -500);
    expect(above.hidden, isTrue);
  });

  test('far rows on screen under the overlay fade out', () {
    final shift = classify(
      rowDistance: 2,
      rowViewportTop: -150,
      rowExtent: 200,
      overlayBottom: 100,
    );
    expect(shift.hidden, isFalse);
    expect(shift.opacity, 0.0);
    expect(shift.ignorePointer, isTrue);
  });

  test('a row entering the overlay band shifts up and fades', () {
    final shift = classify(
      rowDistance: 2,
      rowViewportTop: 110,
      rowExtent: 200,
      overlayBottom: 100,
    );
    expect(shift.shift, greaterThan(0));
    expect(shift.opacity, lessThan(1.0));
    expect(shift.needsClip, isTrue);
    expect(shift.hidden, isFalse);
  });

  test('a row well below the overlay is left alone', () {
    expect(
      classify(rowDistance: 2, rowViewportTop: 600, overlayBottom: 100),
      HomeRowShift.none,
    );
  });

  test('the shift curve matches the old helper', () {
    expect(
      homeRowOverlayShift(
        rowViewportTop: 200,
        rowExtent: 100,
        overlayBottom: 100,
      ),
      0,
    );
    expect(
      homeRowOverlayShift(
        rowViewportTop: 80,
        rowExtent: 100,
        overlayBottom: 100,
      ),
      greaterThan(0),
    );
  });

  group('la rangée où est la télécommande', () {
    List<String> home({required bool all}) => [
      for (final row in arrangeHomeRows(
        [
          for (var i = 0; i < 12; i++)
            HomeRow(id: 'r$i', title: 'r$i', rowType: HomeRowType.pluginDynamic),
        ],
        now: DateTime(2026, 12, 15, 12),
        showAll: all,
      ))
        row.id,
    ];

    test('« Plus d\'idées » ouvert : la neuvième rangée, là où était le bouton', () {
      final before = home(all: false);
      final after = home(all: true);
      expect(before[homeIdeasShown], homeMoreRowId);

      final index = homeRowInUse(
        before: before,
        after: after,
        inUse: homeIdeasShown,
        opened: true,
      );
      expect(index, homeIdeasShown);
      expect(after[index!], 'r8');
    });

    test('elle est suivie quand une autre arrive ou part au-dessus', () {
      int? after(List<String> rows, {int? inUse = 1}) =>
          homeRowInUse(before: ['a', 'b', 'c'], after: rows, inUse: inUse);

      expect(after(['a', 'neuve', 'b', 'c']), 2);
      expect(after(['b', 'c']), 0);
      expect(after(['a', 'c']), isNull);
      expect(after(['a', 'b', 'c'], inUse: null), isNull);
      expect(after(['a', 'b', 'c'], inUse: 3), isNull);
    });
  });

  group('une rangée arrive ou part au-dessus de celle qui a le focus', () {
    double? follow({
      double offset = 900,
      double moved = 300,
      double rowBottom = 1500,
      bool remote = true,
    }) => homeOffsetKeepingRow(
      offset: offset,
      moved: moved,
      rowBottom: rowBottom,
      viewportHeight: 1080,
      remote: remote,
    );

    test('la vue suit, la rangée ne bouge pas à l\'écran', () {
      expect(follow(), 1200);
      expect(follow(moved: -300), 600);
      expect(follow(remote: false), 1200);
    });

    test('rien ne bouge quand la rangée est restée à sa place', () {
      expect(follow(moved: 0), isNull);
    });

    test('tout en haut, la nouvelle rangée se montre', () {
      expect(follow(offset: 0, rowBottom: 900), isNull);
      expect(follow(offset: 0, remote: false), isNull);
    });

    test('tout en haut, la vue suit si le focus sortirait de l\'écran', () {
      expect(follow(offset: 0, moved: 1080, rowBottom: 2160), 1080);
    });

    test('la vue ne remonte jamais au-dessus du début', () {
      expect(follow(offset: 200, moved: -300), 0);
    });
  });

  group('la place du panneau d’infos sous « Ce soir »', () {
    test('aucun vide sous le bandeau, sauf à la télécommande', () {
      expect(homeKeepsInfoRoom(underVjodBar: true, remote: false), isFalse);
      expect(homeKeepsInfoRoom(underVjodBar: true, remote: true), isTrue);
      expect(homeKeepsInfoRoom(underVjodBar: false, remote: false), isTrue);
    });

    test('le panneau reste quand la première rangée s’arrête dessous', () {
      const bar = 480.0;
      const band = 196.0;
      // Là où le clavier amène la première rangée : son haut contre le bas du
      // panneau.
      const resting = bar - band;
      double collapse({required bool keepsRoom}) => homeInfoCollapseOffset(
        barHeight: bar,
        bandBottom: band,
        keepsRoom: keepsRoom,
        transition: 96,
      );
      expect(collapse(keepsRoom: false), lessThan(resting));
      expect(collapse(keepsRoom: true), bar - 48);
      // Un bandeau plus court que le panneau.
      expect(
        homeInfoCollapseOffset(
          barHeight: 200,
          bandBottom: 196,
          keepsRoom: false,
          transition: 96,
        ),
        0,
      );
    });
  });
}
