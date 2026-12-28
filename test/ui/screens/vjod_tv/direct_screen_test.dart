import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin/data/services/vjod/ma_tv.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/ui/navigation/tab_scroll_memory.dart';
import 'package:moonfin/ui/screens/vjod_tv/direct_screen.dart';
import 'package:moonfin/ui/screens/vjod_tv/direct_widgets.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_retry.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_wide_card.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:server_core/server_core.dart';

import '../../widgets/bottom_nav/bottom_nav_fakes.dart';

/// Un serveur muet, qui compte ce qu'on lui demande.
class _Client extends Fake implements MediaServerClient {
  int asked = 0;

  @override
  ItemsApi get itemsApi {
    asked++;
    throw Exception('muet');
  }
}

/// Un Ma TV de 40 chaînes, qui compte ce qu'on lui demande.
class _MaTv extends MaTvClient {
  int asked = 0;
  bool silent = false;

  /// La liste des thèmes, gardée, répond encore.
  bool themesKept = false;
  List<MaTvChannel>? channelsNow;

  bool linked = true;

  @override
  bool get isConfigured => linked;

  static const _theme = MaTvCategory(id: 't', label: 'Générales', kind: 'theme', count: 40);

  static final _all = [
    for (var i = 1; i <= 40; i++)
      MaTvChannel(
        id: 'c$i',
        number: i,
        name: 'Chaîne $i',
        now: MaTvProgram(
          title: 'Émission $i',
          start: DateTime.now().subtract(const Duration(minutes: 10)),
          end: DateTime.now().add(const Duration(hours: 1)),
        ),
        next: MaTvProgram(
          title: 'Ensuite $i',
          start: DateTime.now().add(const Duration(hours: 1)),
          end: DateTime.now().add(const Duration(hours: 2)),
        ),
      ),
  ];

  @override
  Future<List<MaTvCategory>?> categories({bool fresh = false}) async =>
      silent && !themesKept ? null : const [_theme];
  @override
  Future<List<MaTvCategory>?> categoriesSaved() async => silent && !themesKept ? null : const [_theme];
  @override
  Future<List<MaTvChannel>?> channelsSaved(String category) async => null;
  @override
  Future<List<MaTvChannel>?> channels(String category, {bool fresh = false}) async {
    asked++;
    return silent ? null : channelsNow ?? _all;
  }
}

void main() {
  late _MaTv tv;

  setUp(() async {
    TabScrollMemory.clear();
    await setUpBottomNav();
    DirectScreen.clientForTest = tv = _MaTv();
  });
  tearDown(() async {
    DirectScreen.clientForTest = null;
    PlatformDetection.setTvMode(false);
    await tearDownBottomNav();
  });

  Future<void> show(
    WidgetTester tester, {
    bool television = false,
    Size size = const Size(960, 540),
  }) async {
    if (television) {
      PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
      PlatformDetection.setTvMode(true);
    }
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(
      locale: Locale('fr'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: DirectScreen(),
    ));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  }

  Finder cards(String title) => find.textContaining(RegExp('^$title \\d+\$'));

  /// Une chaîne de la liste, à côté de la grande image.
  Finder line(int i) => find.text('ÉMISSION $i');
  final lines = find.textContaining(RegExp(r'^ÉMISSION \d+$'));
  bool chosen(WidgetTester tester, Finder f) => Focus.of(tester.element(f)).hasFocus;
  Future<void> key(WidgetTester tester, LogicalKeyboardKey k) async {
    await tester.sendKeyEvent(k);
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('sous un film, Direct ne demande plus rien à Ma TV ; au retour, une fois', (tester) async {
    await show(tester);
    var before = tv.asked;
    await tester.pump(const Duration(seconds: 61));
    expect(tv.asked, before + 1);
    before = tv.asked;

    final nav = tester.state<NavigatorState>(find.byType(Navigator).first)
      ..push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('un film'))));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(minutes: 1));
    }
    expect(tv.asked, before);

    nav.pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(tv.asked, before + 1);
    await close(tester);
  });

  testWidgets('au retour sans réseau, les rangées restent ; elles se relisent ensuite', (tester) async {
    await show(tester, television: true);
    expect(cards('Ensuite'), findsWidgets);
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first)
      ..push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('un film'))));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(minutes: 1));
    await tester.pump(const Duration(minutes: 1));
    final before = tv.asked;
    tv.silent = true;
    nav.pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(tv.asked, before + 1);
    expect(lines, findsWidgets);
    expect(cards('Ensuite'), findsWidgets);
    tv.silent = false;
    await tester.pump(const Duration(seconds: 61));
    expect(tv.asked, before + 2);
    expect(lines, findsWidgets);
    await close(tester);
  });

  testWidgets('une rangée ne construit que les cartes qu’on approche', (tester) async {
    await show(tester, size: const Size(960, 900));
    expect(cards('Ensuite').evaluate(), isNotEmpty);
    expect(cards('Ensuite').evaluate().length, lessThan(12));
    await close(tester);
  });

  testWidgets('la rangée garde la hauteur de ses cartes', (tester) async {
    await show(tester, size: const Size(960, 900));
    final row = find.ancestor(of: find.text('Ensuite 1'), matching: find.byType(ListView)).first;
    final card = find.ancestor(of: find.text('Ensuite 1'), matching: find.byType(DirectCard)).first;
    final width = tester.getSize(find.descendant(of: card, matching: find.byType(VjodWideFace))).width;
    // La place de l'anneau de sélection, au-dessus et au-dessous.
    expect(tester.getSize(row).height, closeTo(VjodWideFace.heightFor(width) + 16 * 0.8, 0.01));
    await close(tester);
  });

  testWidgets('à la télécommande, on va jusqu’à la dernière carte d’une rangée', (tester) async {
    await show(tester, television: true, size: const Size(1150, 647));
    Rect card(int i) => tester.getRect(find.ancestor(
      of: find.text('Ensuite $i'),
      matching: find.byType(DirectCard),
    ).first);
    await tester.ensureVisible(find.text('Ensuite 1'));
    Focus.of(tester.element(find.text('Ensuite 1'))).requestFocus();
    await tester.pump(const Duration(milliseconds: 300));
    // Touche maintenue : plus vite que le défilement. La rangée en a 20.
    for (var i = 2; i <= 20; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 60));
      expect(chosen(tester, find.text('Ensuite $i').first), isTrue, reason: 'carte $i');
      // La carte choisie reste entière à l'écran.
      expect(card(i).left, greaterThanOrEqualTo(0));
      expect(card(i).right, lessThanOrEqualTo(1150.01));
    }
    await close(tester);
  });

  testWidgets('la première chaîne est choisie, et la grande image suit la liste', (tester) async {
    await show(tester, television: true, size: const Size(1150, 647));
    expect(chosen(tester, line(1)), isTrue);
    expect(find.bySemanticsLabel('Regarder Chaîne 1'), findsOneWidget);
    expect(lines, findsNWidgets(5));

    await key(tester, LogicalKeyboardKey.arrowDown);
    await key(tester, LogicalKeyboardKey.arrowDown);
    expect(chosen(tester, line(3)), isTrue);
    expect(find.bySemanticsLabel('Regarder Chaîne 3'), findsOneWidget);

    // À gauche la grande image, à droite la chaîne qu'elle montre.
    await key(tester, LogicalKeyboardKey.arrowLeft);
    expect(chosen(tester, line(3)), isFalse);
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(chosen(tester, line(3)), isTrue);

    // De la dernière chaîne, Bas mène à la rangée d'après.
    for (var i = 0; i < 3; i++) {
      await key(tester, LogicalKeyboardKey.arrowDown);
    }
    expect(cards('Ensuite').evaluate().any((e) => Focus.of(e).hasFocus), isTrue);
    await close(tester);
  });

  testWidgets('la chaîne choisie le reste quand la liste change d’ordre', (tester) async {
    await show(tester, television: true, size: const Size(1150, 647));
    await key(tester, LogicalKeyboardKey.arrowDown);
    expect(chosen(tester, line(2)), isTrue);
    tv.channelsNow = [_MaTv._all[4], _MaTv._all[3], _MaTv._all[1], ..._MaTv._all.skip(6)];
    await tester.pump(const Duration(seconds: 61));
    await tester.pump(const Duration(milliseconds: 300));
    expect(chosen(tester, line(2)), isTrue);
    expect(find.bySemanticsLabel('Regarder Chaîne 2'), findsOneWidget);

    // Elle n'y est plus : la sélection garde une place dans la liste.
    tv.channelsNow = [_MaTv._all[9]];
    await tester.pump(const Duration(seconds: 61));
    await tester.pump(const Duration(milliseconds: 300));
    expect(chosen(tester, line(10)), isTrue);
    await close(tester);
  });

  testWidgets('« Plus » garde « En ce moment », avec toutes les chaînes', (tester) async {
    await show(tester, size: const Size(960, 900));
    expect(find.text('En ce moment'), findsNothing);
    await tester.tap(find.text('Plus'));
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    expect(find.text('Enregistrements'), findsOneWidget);
    expect(find.text('Tout le replay'), findsWidgets);
    // Aucun match en cours : l'Arena ne se propose pas.
    expect(find.textContaining('Arena'), findsNothing);
    await tester.tap(find.text('En ce moment'));
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    expect(find.text('En ce moment'), findsOneWidget);
    expect(lines, findsNWidgets(6));
    expect(find.text('Aussi en ce moment'), findsOneWidget);
    expect(find.text('Émission 7'), findsOneWidget);
    await close(tester);
  });

  testWidgets('pas encore reliée, « Réessayer » relit ses réglages', (tester) async {
    final server = _Client();
    GetIt.instance.registerSingleton<MediaServerClient>(server);
    tv
      ..silent = true
      ..linked = false;
    await show(tester, size: const Size(960, 900));
    final before = server.asked;
    await tester.tap(find.descendant(of: find.byType(VjodRetry), matching: find.text('Réessayer')).first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(server.asked, before + 1);
    await close(tester);
  });

  testWidgets('les thèmes gardés ne cachent pas une panne', (tester) async {
    tv
      ..silent = true
      ..themesKept = true;
    await show(tester, size: const Size(960, 900));
    expect(find.text('RIEN À MONTRER'), findsNothing);
    await tester.tap(find.text('Plus'));
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    await tester.tap(find.text('En ce moment'));
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    expect(find.text('MA TV NE RÉPOND PAS'), findsOneWidget);
    await close(tester);
  });

  testWidgets('Ma TV muette le dit, et « Réessayer » suffit', (tester) async {
    tv.silent = true;
    await show(tester, television: true, size: const Size(1150, 647));
    expect(find.text('MA TV NE RÉPOND PAS'), findsOneWidget);
    final retry = find.descendant(of: find.byType(VjodRetry), matching: find.text('Réessayer'));
    expect(chosen(tester, retry), isTrue);
    tv.silent = false;
    await key(tester, LogicalKeyboardKey.enter);
    await tester.pump(const Duration(seconds: 1));
    expect(lines, findsNWidgets(5));
    await close(tester);
  });

  for (final (name, size) in const [
    ('télé', Size(1150, 647)),
    ('Fold ouvert', Size(974, 734)),
    ('Fold debout', Size(734, 974)),
    ('Fold fermé', Size(467, 737)),
    ('petit téléphone', Size(320, 568)),
  ]) {
    testWidgets('rien ne déborde : $name', (tester) async {
      tv.channelsNow = [
        MaTvChannel(
          id: 'long',
          number: 1234,
          name: 'Une chaîne au nom vraiment très long pour une liste',
          now: MaTvProgram(
            title: 'Un programme dont le titre ne finit jamais, saison après saison, sans image',
            start: DateTime.now().subtract(const Duration(minutes: 5)),
            end: DateTime.now().add(const Duration(hours: 3)),
          ),
        ),
        ..._MaTv._all,
      ];
      await show(tester, television: name == 'télé', size: size);
      for (final f in ['Chaînes', 'Rattraper', 'Tout']) {
        await tester.tap(find.text(f).first);
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull, reason: f);
      }
      await close(tester);
    });
  }
}
