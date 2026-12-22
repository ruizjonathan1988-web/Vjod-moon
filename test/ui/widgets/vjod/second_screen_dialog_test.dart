import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/playback/second_screen/second_screen.dart';
import 'package:moonfin/ui/widgets/vjod/second_screen_dialog.dart';

void main() {
  test('le nombre de téléphones se dit en français', () {
    expect(secondScreenPhonesText(0), contains('Rien à installer'));
    expect(secondScreenPhonesText(1), '1 téléphone suit la lecture');
    expect(secondScreenPhonesText(3), '3 téléphones suivent la lecture');
  });

  for (final size in const [Size(960, 540), Size(360, 740)]) {
    testWidgets('tient à l’écran en ${size.width.toInt()} de large, OK ferme', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final screen = SecondScreen(address: () async => null);
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(context: context, builder: (_) => SecondScreenDialog(screen: screen)),
            child: const Text('ouvrir'),
          ),
        ),
      ));
      await tester.tap(find.text('ouvrir'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Le téléphone en 2e écran'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Le téléphone en 2e écran'), findsNothing);
    });
  }
}
