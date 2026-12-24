import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/vjod/ma_tv.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/ui/navigation/tab_scroll_memory.dart';
import 'package:moonfin/ui/screens/vjod_tv/direct_screen.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_wide_card.dart';
import 'package:moonfin/util/platform_detection.dart';

import '../../widgets/bottom_nav/bottom_nav_fakes.dart';

/// Un Ma TV de 40 chaînes, qui compte ce qu'on lui demande.
class _MaTv extends MaTvClient {
  int asked = 0;
  bool silent = false;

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
  Future<List<MaTvCategory>?> categories({bool fresh = false}) async => const [_theme];
  @override
  Future<List<MaTvCategory>?> categoriesSaved() async => const [_theme];
  @override
  Future<List<MaTvChannel>?> channelsSaved(String category) async => null;
  @override
  Future<List<MaTvChannel>?> channels(String category, {bool fresh = false}) async {
    asked++;
    return silent ? null : _all;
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

  Future<void> show(WidgetTester tester, {bool television = false}) async {
    if (television) {
      PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
      PlatformDetection.setTvMode(true);
    }
    tester.view.physicalSize = const Size(960, 540);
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
    expect(cards('Émission'), findsWidgets);
    expect(cards('Ensuite'), findsWidgets);
    tv.silent = false;
    await tester.pump(const Duration(seconds: 61));
    expect(tv.asked, before + 2);
    expect(cards('Émission'), findsWidgets);
    await close(tester);
  });

  testWidgets('une rangée ne construit que les cartes qu’on approche', (tester) async {
    await show(tester);
    expect(cards('Émission').evaluate(), isNotEmpty);
    expect(cards('Émission').evaluate().length, lessThan(12));
    await close(tester);
  });

  testWidgets('la rangée garde la hauteur de ses cartes', (tester) async {
    await show(tester);
    final row = find.ancestor(of: find.text('Émission 1'), matching: find.byType(ListView)).first;
    final card = find.ancestor(of: find.text('Émission 1'), matching: find.byType(VjodWideCard)).first;
    // 6 de marge au-dessus et en dessous, à l'échelle du téléphone.
    expect(tester.getSize(row).width, 960);
    expect(tester.getSize(row).height, closeTo(tester.getSize(card).height + 12 * 0.8, 0.01));
    expect(tester.getRect(card).top - tester.getRect(row).top, closeTo(6 * 0.8, 0.01));
    await close(tester);
  });

  testWidgets('à la télécommande, on va jusqu’à la dernière carte et on descend', (tester) async {
    await show(tester, television: true);
    Rect card(int i) => tester.getRect(find.ancestor(
      of: find.text('Émission $i'),
      matching: find.byType(VjodWideCard),
    ).first);
    Focus.of(tester.element(find.text('Émission 1'))).requestFocus();
    await tester.pump(const Duration(milliseconds: 300));
    // Touche maintenue : plus vite que le défilement. La rangée en a 20.
    for (var i = 2; i <= 20; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 60));
      expect(Focus.of(tester.element(find.text('Émission $i').first)).hasFocus, isTrue, reason: 'carte $i');
      // La carte choisie reste entière à l'écran.
      expect(card(i).left, greaterThanOrEqualTo(0));
      expect(card(i).right, lessThanOrEqualTo(960.01));
    }

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 400));
    final next = cards('Ensuite');
    expect(next.evaluate().any((e) => Focus.of(e).hasFocus), isTrue);
    await close(tester);
  });
}
