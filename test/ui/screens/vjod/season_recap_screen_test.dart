import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/models/upcoming_episode_info.dart';
import 'package:moonfin/ui/screens/vjod/season_recap_screen.dart';
import 'package:moonfin/util/vjod_season_recap.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const channel = MethodChannel('vjod/arena');
  final said = <String>[];
  final now = DateTime(2026, 12, 23);

  AggregatedItem ep(int s, int e, {bool seen = true}) => AggregatedItem(id: 's${s}e$e', serverId: 'srv', rawData: {
        'Id': 's${s}e$e',
        'ParentIndexNumber': s,
        'IndexNumber': e,
        'Overview': 'Histoire $s-$e.',
        'UserData': {'Played': seen},
      });

  setUp(() async {
    await initializeDateFormatting('fr');
    SharedPreferences.setMockInitialValues({});
    said.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      said.add(call.method == 'speak' ? (call.arguments as Map)['text'] as String : call.method);
      return null;
    });
  });
  tearDown(() =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

  Future<List<bool?>> open(WidgetTester tester, SeasonRecap recap, {Size size = const Size(1280, 720)}) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final results = <bool?>[];
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => results.add(await Navigator.of(context).push<bool>(MaterialPageRoute(
            builder: (_) => SeasonRecapScreen(title: 'Dark', recap: recap, imageOf: (_) => null),
          ))),
          child: const Text('ouvrir'),
        ),
      ),
    ));
    await tester.tap(find.text('ouvrir'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    return results;
  }

  Future<void> key(WidgetTester tester, LogicalKeyboardKey k) async {
    await tester.sendKeyEvent(k);
    await tester.pump();
    await tester.pump();
  }

  final ready = SeasonRecap.of([ep(1, 1), ep(1, 2), ep(2, 1, seen: false)], now: now)!;

  testWidgets('à la télécommande, jusqu’à « Regarder l’épisode 1 »', (tester) async {
    final results = await open(tester, ready);
    expect(find.text('Prêt pour la saison 2 ?'), findsOneWidget);
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(find.text('Histoire 1-1.'), findsOneWidget);
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(find.text('Saison 1 · Épisode 2'), findsOneWidget);
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(find.text('La saison 2 t’attend.'), findsOneWidget);
    // Gauche revient en arrière, même quand le bouton a la main.
    await key(tester, LogicalKeyboardKey.arrowLeft);
    expect(find.text('Histoire 1-2.'), findsOneWidget);
    await key(tester, LogicalKeyboardKey.arrowRight);
    await key(tester, LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(results, [true]);
  });

  testWidgets('les pages défilent seules, et la pause les arrête', (tester) async {
    await open(tester, ready);
    await tester.pump(seasonRecapCover + const Duration(milliseconds: 100));
    await tester.pump();
    expect(find.text('Histoire 1-1.'), findsOneWidget);
    await key(tester, LogicalKeyboardKey.arrowDown);
    expect(find.text('En pause'), findsOneWidget);
    await tester.pump(const Duration(minutes: 1));
    expect(find.text('Histoire 1-1.'), findsOneWidget);
    // Droite reprend la page, sans la sauter.
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(find.text('En pause'), findsNothing);
    expect(find.text('Histoire 1-1.'), findsOneWidget);
  });

  testWidgets('pas encore sortie : la date, et rien à lancer', (tester) async {
    final recap = SeasonRecap.of(
      [ep(1, 1), ep(1, 2)],
      upcoming: UpcomingEpisodeInfo(seasonNumber: 2, episodeNumber: 1, airDate: DateTime(2027, 1, 14)),
      now: now,
    )!;
    final results = await open(tester, recap);
    for (var i = 0; i < 3; i++) {
      await key(tester, LogicalKeyboardKey.arrowRight);
    }
    expect(find.text('La saison 2 arrive le 14 janvier.'), findsOneWidget);
    await tester.tap(find.text('Fermer'));
    await tester.pumpAndSettle();
    expect(results, [false]);
  });

  testWidgets('Pop lit chaque page, se coupe avec « haut » et se tait à la fermeture', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await open(tester, ready);
      expect(said.last, startsWith('Dark. Avant la saison 2'));
      await key(tester, LogicalKeyboardKey.arrowRight);
      expect(said.last, 'Histoire 1-1.');
      expect(said[said.length - 2], 'hush');
      await key(tester, LogicalKeyboardKey.arrowUp);
      await key(tester, LogicalKeyboardKey.arrowRight);
      expect(said.last, 'hush');
      expect((await SharedPreferences.getInstance()).getBool('vjod_season_recap_voice'), isFalse);
      final before = said.length;
      await tester.tap(find.byTooltip('Fermer'));
      await tester.pumpAndSettle();
      expect(said.length, greaterThan(before));
      expect(said.last, 'hush');
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('sur un téléphone, un long texte ne déborde pas', (tester) async {
    final long = AggregatedItem(id: 'x', serverId: 'srv', rawData: {
      'ParentIndexNumber': 1,
      'IndexNumber': 1,
      'Overview': List.filled(44, 'anticonstitutionnellement').join(' '),
      'UserData': const {'Played': true},
    });
    final recap = SeasonRecap.of([long, ep(1, 2), ep(2, 1, seen: false)], now: now)!;
    await open(tester, recap, size: const Size(640, 300));
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(find.text('Saison 1 · Épisode 1'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
