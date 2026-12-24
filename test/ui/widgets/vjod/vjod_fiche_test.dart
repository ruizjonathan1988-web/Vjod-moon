// La fiche d'un film ou d'une série : un gros bouton, « Ma liste »,
// « Sources & langues » et « Plus ». Rien ne doit se perdre en route, et le
// volet se parcourt à la télécommande sans jamais perdre la sélection.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/screens/detail/detail_buttons.dart';
import 'package:moonfin/ui/screens/detail/item_detail_screen.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_sources_panel.dart';

void main() {
  group('rangement des boutons', () {
    test('chaque bouton de la fiche a une place, et une seule', () {
      final all = {for (final b in DetailButton.values) b: b.id};
      final cancels = {
        DetailButton.seerrRequest: 'annuler',
        DetailButton.seerrRequest4k: 'annuler4k',
      };
      final split = vjodFicheSplit<String>(
        byButton: all,
        cancelByButton: cancels,
        ordered: DetailButton.values,
      );
      final placed = [
        ?split.list,
        ...split.asks,
        for (final l in split.more.values) ...l,
      ];
      expect(placed.toSet(), {...all.values, ...cancels.values});
      expect(placed.length, placed.toSet().length);
      expect(split.list, 'favorite');
      expect(split.asks, ['seerrRequest', 'seerrRequest4k']);
    });

    test('un titre absent du serveur met la liste de Seerr en vue', () {
      final split = vjodFicheSplit<String>(
        byButton: {
          DetailButton.seerrWatchlist: 'liste',
          DetailButton.trailer: 'bande-annonce',
        },
        cancelByButton: const {},
        ordered: DetailButton.values,
      );
      expect(split.list, 'liste');
      expect(split.more, {
        DetailButton.trailer: ['bande-annonce'],
      });
    });
  });

  test('où l’on s’est arrêté, en clair', () {
    expect(vjodPosition(const Duration(seconds: 20)), '1 min');
    expect(vjodPosition(const Duration(minutes: 28, seconds: 40)), '28 min');
    expect(vjodPosition(const Duration(hours: 1, minutes: 5)), '1 h 05');
    expect(vjodPosition(const Duration(hours: 2)), '2 h');
  });

  group('volet « Sources & langues »', () {
    late List<String> log;

    Future<FocusNode> pump(
      WidgetTester tester, {
      double width = 280,
      bool framed = true,
    }) async {
      log = [];
      final first = FocusNode();
      addTearDown(first.dispose);
      VjodSource s(String label, {bool selected = false}) => VjodSource(
        label: label,
        color: Colors.green,
        selected: selected,
        onTap: () => log.add(label),
        onLongPress: () => log.add('long $label'),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: width,
              child: SingleChildScrollView(
                child: VjodSourcesPanel(
                  ready: [
                    s('Serveur · 4K · FR / EN', selected: true),
                    s('IPTV · FR AR EN +2 · 4K ↑'),
                  ],
                  asks: [s('Demander en version originale non censurée')],
                  askTitle: 'Demander une version manquante',
                  framed: framed,
                  firstFocus: first,
                  onClose: framed ? () => log.add('fermer') : null,
                  onLeft: () => log.add('gauche'),
                  onUp: () => log.add('haut'),
                  onDown: () => log.add('bas'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      return first;
    }

    Future<void> key(WidgetTester tester, LogicalKeyboardKey k) async {
      await tester.sendKeyEvent(k);
      await tester.pump();
    }

    testWidgets('du haut en bas à la télécommande, puis la sortie', (tester) async {
      final first = await pump(tester);
      first.requestFocus();
      await tester.pump();
      await key(tester, LogicalKeyboardKey.enter);
      await key(tester, LogicalKeyboardKey.arrowDown);
      await key(tester, LogicalKeyboardKey.enter);
      await key(tester, LogicalKeyboardKey.arrowDown);
      await key(tester, LogicalKeyboardKey.enter);
      await key(tester, LogicalKeyboardKey.arrowDown);
      expect(log, [
        'Serveur · 4K · FR / EN',
        'IPTV · FR AR EN +2 · 4K ↑',
        'Demander en version originale non censurée',
        'bas',
      ]);
    });

    testWidgets('la croix est au-dessus du premier choix, la gauche ramène aux boutons', (tester) async {
      final first = await pump(tester);
      first.requestFocus();
      await tester.pump();
      await key(tester, LogicalKeyboardKey.arrowRight);
      expect(first.hasFocus, isTrue, reason: 'rien à droite du volet');
      await key(tester, LogicalKeyboardKey.arrowLeft);
      await key(tester, LogicalKeyboardKey.arrowUp);
      await key(tester, LogicalKeyboardKey.enter);
      await key(tester, LogicalKeyboardKey.arrowUp);
      expect(log, ['gauche', 'fermer', 'haut']);
    });

    testWidgets('maintenir OK ouvre les options, sans lancer le choix', (tester) async {
      final first = await pump(tester);
      first.requestFocus();
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
      await tester.pump();
      expect(log, ['long Serveur · 4K · FR / EN']);
    });

    for (final w in [230.0, 320.0]) {
      testWidgets('rien ne déborde à ${w.toInt()} px, au doigt aussi', (tester) async {
        await pump(tester, width: w, framed: w < 300);
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('IPTV · FR AR EN +2 · 4K ↑'));
        await tester.longPress(find.text('Serveur · 4K · FR / EN'));
        expect(log, ['IPTV · FR AR EN +2 · 4K ↑', 'long Serveur · 4K · FR / EN']);
      });
    }
  });
}
