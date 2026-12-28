import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moonfin/data/services/vjod/iptv_subtitles.dart';
import 'package:moonfin/data/services/vjod/server_subtitle_lines.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/ui/widgets/playback/subtitle_delay_bar.dart';
import 'package:moonfin/ui/widgets/playback/subtitle_line_picker.dart';

SubtitleCues _cues() => SubtitleCues([
  for (var i = 0; i < 300; i++)
    SubtitleCue(Duration(seconds: i * 10), Duration(seconds: i * 10 + 3), '<i>Réplique $i</i>'),
]);

void main() {
  Future<List<double>> open(
    WidgetTester tester, {
    double initial = 0,
    double? max,
    SubtitleLineSource? lines,
    Size size = const Size(1280, 720),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final changes = <double>[];
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('fr'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showSubtitleDelayBar(
            context,
            initialDelay: initial,
            minDelay: max == null ? null : -max,
            maxDelay: max,
            lines: lines,
            onDelayChanged: changes.add,
          ),
          child: const Text('ouvrir'),
        ),
      ),
    ));
    await tester.tap(find.text('ouvrir'));
    await tester.pumpAndSettle();
    return changes;
  }

  testWidgets('soixante secondes en six appuis, la barre reste ouverte', (tester) async {
    final changes = await open(tester);
    for (var i = 0; i < 6; i++) {
      await tester.tap(find.text('+10 s'));
      await tester.pump();
    }
    expect(changes.last, 60);
    await tester.tap(find.text('−0,1 s'));
    await tester.pump();
    expect(changes.last, 59.9);
    expect(find.text('+59,9 s'), findsOneWidget);
    expect(find.text('Caler sur une réplique'), findsNothing);
  });

  testWidgets('la limite du lecteur est tenue', (tester) async {
    final changes = await open(tester, initial: 595, max: 600);
    await tester.tap(find.text('+10 s'));
    await tester.tap(find.text('+10 s'));
    await tester.pump();
    expect(changes, [600]);
    expect(find.textContaining('pas de plus de 600 s'), findsOneWidget);
  });

  testWidgets('une réplique choisie à la télécommande cale tout', (tester) async {
    var position = const Duration(minutes: 20);
    final changes = await open(
      tester,
      lines: SubtitleLineSource(load: () async => _cues(), position: () => position),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    // La liste s'ouvre là où en est le film, sans les balises.
    expect(find.text('Réplique 120'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    // Le film continue : c'est l'instant de l'appui qui compte.
    position = const Duration(minutes: 21, seconds: 12, milliseconds: 340);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(changes, [62.3]);
    expect(find.text('+62,3 s'), findsOneWidget);
    expect(find.text('Réplique 121'), findsNothing);
  });

  testWidgets('passé à l\'épisode suivant, la barre se referme sans rien décaler', (tester) async {
    var playing = true;
    final changes = await open(
      tester,
      lines: SubtitleLineSource(
        load: () async => _cues(),
        position: () => const Duration(minutes: 5),
        stillPlaying: () => playing,
      ),
    );
    await tester.tap(find.text('Caler sur une réplique'));
    await tester.pumpAndSettle();
    playing = false;
    await tester.tap(find.text('Réplique 30'));
    await tester.pumpAndSettle();
    expect(changes, isEmpty);
    expect(find.byType(SubtitleDelayBar), findsNothing);
  });

  testWidgets('sans répliques, la barre le dit et les boutons restent', (tester) async {
    final changes = await open(
      tester,
      lines: SubtitleLineSource(load: () async => null, position: () => Duration.zero),
    );
    await tester.tap(find.text('Caler sur une réplique'));
    await tester.pumpAndSettle();
    expect(find.textContaining('sers-toi des boutons'), findsOneWidget);
    await tester.tap(find.text('−1 s'));
    expect(changes, [-1]);
  });

  for (final size in const [Size(320, 640), Size(640, 320)]) {
    testWidgets('tient sur un téléphone ${size.width.round()} × ${size.height.round()}', (tester) async {
      await open(
        tester,
        size: size,
        lines: SubtitleLineSource(load: () async => _cues(), position: () => Duration.zero),
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Caler sur une réplique'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Réplique 0'), findsOneWidget);
    });
  }

  test('les répliques du serveur : adresse, texte, et panne', () async {
    final url = serverSubtitleLinesUrl(
      baseUrl: 'https://h.example/jellyfin/',
      itemId: 'a',
      mediaSourceId: 'b',
      index: 3,
      token: 'T',
    );
    expect('$url', 'https://h.example/jellyfin/Videos/a/b/Subtitles/3/0/Stream.srt?ApiKey=T');
    final ok = MockClient((_) async => http.Response('1\n00:00:01,000 --> 00:00:02,000\nOui\n', 200));
    expect((await fetchServerSubtitleLines(url, client: ok))!.all.single.text, 'Oui');
    expect(await fetchServerSubtitleLines(url, client: MockClient((_) async => http.Response('', 500))), isNull);
    expect(serverSubtitleHasLines({'Index': 3, 'Codec': 'SubRip'}), isTrue);
    expect(serverSubtitleHasLines({'Index': 3, 'Codec': 'PGSSUB'}), isFalse);
  });
}
