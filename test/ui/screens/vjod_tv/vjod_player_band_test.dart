// VJOD 5.44 : le nouvel écran de lecture (maquette validée par Jon le 15/12).
// Chaque bouton du bandeau se presse au doigt, le bandeau tient sur une TV,
// un téléphone couché et le panneau sur un téléphone tenu droit.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/vjod/ma_tv.dart';
import 'package:moonfin/ui/screens/vjod_tv/vjod_player_band.dart';

void main() {
  final now = DateTime(2026, 12, 15, 21, 10);
  final prog = MaTvProgram(
    title: 'Ligue des champions : PSG – Inter',
    start: DateTime(2026, 12, 15, 20, 45),
    end: DateTime(2026, 12, 15, 22, 50),
  );
  final ch = MaTvChannel(
    id: 'rmc1',
    number: 41,
    name: 'RMC Sport 1',
    now: prog,
    next: MaTvProgram(title: 'Le debrief', start: prog.end, end: DateTime(2026, 12, 15, 23, 30)),
  );
  final others = [
    MaTvChannel(id: 'c2', number: 42, name: 'RMC Sport 2'),
    MaTvChannel(id: 'c3', number: 43, name: 'Canal+ Sport'),
  ];

  test('« fin dans » en heures et en minutes', () {
    expect(vjodEndsIn(prog, now), 'fin dans 1 h 40');
    expect(vjodEndsIn(prog, DateTime(2026, 12, 15, 22, 38)), 'fin dans 12 min');
    expect(vjodEndsIn(prog, DateTime(2026, 12, 15, 23)), '');
  });

  List<VjodPlayerAction> actions(List<String> pressed) => [
    for (final l in ['Chaînes', 'Guide', 'Depuis le début', '−30 s', '+30 s', 'Enregistrer', 'Favori', 'Plus'])
      VjodPlayerAction(Icons.circle, l, () => pressed.add(l)),
  ];

  Future<void> band(WidgetTester tester, Size size, List<String> pressed, {int focused = -1}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final acts = actions(pressed);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(children: [
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: VjodPlayerBand(
              channel: ch,
              now: now,
              favorite: true,
              actions: acts,
              actionKeys: [for (final _ in acts) GlobalKey()],
              focused: focused,
              showRemoteHint: focused >= 0,
            ),
          ),
        ]),
      ),
    ));
  }

  testWidgets('TV : le bandeau tient, montre le programme et le cadre', (tester) async {
    final pressed = <String>[];
    await band(tester, const Size(1920, 1080), pressed, focused: 0);
    expect(tester.takeException(), isNull);
    expect(find.text('LIGUE DES CHAMPIONS : PSG – INTER'), findsOneWidget);
    expect(find.text('fin dans 1 h 40'), findsOneWidget);
    expect(find.textContaining('Retour chaîne précédente'), findsOneWidget);
  });

  testWidgets('téléphone couché : chaque bouton se presse au doigt', (tester) async {
    final pressed = <String>[];
    await band(tester, const Size(844, 390), pressed);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Chaînes'));
    await tester.tap(find.text('Guide'));
    expect(pressed, ['Chaînes', 'Guide']);
  });

  testWidgets('téléphone tenu droit : gros boutons et chaînes suivantes', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final pressed = <String>[];
    MaTvChannel? picked;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: VjodPlayerPortraitPanel(
          channel: ch,
          now: now,
          actions: actions(pressed),
          nextChannels: others,
          onChannel: (c) => picked = c,
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Enregistrer'));
    expect(pressed, ['Enregistrer']);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -400));
    await tester.pumpAndSettle();
    await tester.tap(find.text('43  Canal+ Sport'));
    expect(picked?.id, 'c3');
  });
}
