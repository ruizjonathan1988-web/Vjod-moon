import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/vjod/iptv_subtitles.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_subtitle_layer.dart';

void main() {
  final cues = SubtitleCues(const [
    SubtitleCue(Duration(seconds: 1), Duration(seconds: 3), 'Bonjour'),
    SubtitleCue(Duration(seconds: 5), Duration(seconds: 6), 'Au revoir'),
  ]);

  testWidgets('le texte suit la lecture et le décalage', (tester) async {
    var at = Duration.zero;
    Widget layer({double delay = 0}) => MaterialApp(
      home: VjodSubtitleLayer(cues: cues, position: () => at, delay: delay),
    );
    await tester.pumpWidget(layer());
    expect(find.byType(Text), findsNothing);
    at = const Duration(seconds: 2);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Bonjour'), findsOneWidget);
    at = const Duration(seconds: 4);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(Text), findsNothing);
    // 1,5 s plus tard : la première réplique est encore là à 4 s
    await tester.pumpWidget(layer(delay: 1.5));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Bonjour'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('sur un téléphone tenu droit, le texte reste sur l\'image', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: VjodSubtitleLayer(cues: cues, position: () => const Duration(seconds: 2)),
    ));
    // l'image fait 225 de haut, au milieu : de 287 à 512
    expect(tester.getRect(find.text('Bonjour')).bottom, inInclusiveRange(450, 512));
    await tester.pumpWidget(const SizedBox());
  });
}
