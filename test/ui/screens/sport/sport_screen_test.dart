import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/vjod/ma_tv.dart';
import 'package:moonfin/data/services/vjod/ma_tv_sports.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/ui/navigation/tab_scroll_memory.dart';
import 'package:moonfin/ui/screens/sport/sport_screen.dart';
import 'package:moonfin/util/platform_detection.dart';

import '../../widgets/bottom_nav/bottom_nav_fakes.dart';

/// Un Ma TV qui compte ce qu'on lui demande.
class _MaTv extends MaTvClient {
  int asked = 0;
  int opened = 0;
  bool down = false;
  Completer<void>? slowChannels;
  List<SportEvent> events = const [];

  @override
  Future<MaTvSports?> sports({
    List<String> kinds = const [],
    List<String> teams = const [],
    String? channel,
    int limit = 80,
  }) async {
    asked++;
    return down ? null : MaTvSports(events: events);
  }

  /// La première chose faite pour ouvrir la chaîne d'un match.
  @override
  Future<List<MaTvChannel>?> channelsByIds(List<String> ids) async {
    opened++;
    await slowChannels?.future;
    return null;
  }
}

SportEvent _match(int n) => SportEvent(
  id: 'm$n',
  sport: 'FOOTBALL',
  sportName: 'Football',
  competition: 'Ligue 1',
  country: 'France',
  home: 'Équipe $n',
  away: 'Visiteurs $n',
  start: DateTime.now().subtract(const Duration(minutes: 20)),
  state: 'live',
  channels: const [SportChannel(id: 'c1', number: 1, name: 'Chaîne 1')],
);

void main() {
  late _MaTv tv;

  setUp(() async {
    TabScrollMemory.clear();
    await setUpBottomNav();
    SportScreen.clientForTest = tv = _MaTv()..events = [for (var i = 0; i < 120; i++) _match(i)];
  });
  tearDown(() async {
    SportScreen.clientForTest = null;
    PlatformDetection.setTvMode(false);
    await tearDownBottomNav();
  });

  /// L'alerte que le routeur donne à la page.
  final alert = ValueNotifier<String?>(null);

  Future<void> show(WidgetTester tester, {String? watch}) async {
    alert.value = watch;
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('fr'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: ValueListenableBuilder(
        valueListenable: alert,
        builder: (_, id, _) => SportScreen(watchEventId: id),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> cover(WidgetTester tester) async {
    tester.state<NavigatorState>(find.byType(Navigator).first).push(
      MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('un film'))),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  }

  Finder cards() => find.textContaining(RegExp(r'^Équipe \d+ – Visiteurs \d+$'));

  testWidgets('sous un film, Sport ne demande plus rien à Ma TV ; au retour, une fois', (tester) async {
    await show(tester);
    expect(tv.asked, 1);
    await tester.pump(const Duration(seconds: 61));
    expect(tv.asked, 2);

    await cover(tester);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(minutes: 1));
    }
    expect(tv.asked, 2);

    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(tv.asked, 3);
    await close(tester);
  });

  testWidgets('une alerte touchée ouvre la chaîne, même si Ma TV répond un peu après', (tester) async {
    tv.down = true;
    await show(tester, watch: 'm3');
    expect(tv.opened, 0);
    tv.down = false;
    await tester.pump(const Duration(seconds: 6));
    await tester.pump();
    expect(tv.opened, 1);
    await tester.pump(const Duration(minutes: 3));
    expect(tv.opened, 1);
    await close(tester);
  });

  testWidgets('Ma TV muette : on le dit, et rien ne s’ouvre des minutes plus tard', (tester) async {
    tv.down = true;
    await show(tester, watch: 'm3');
    await tester.pump(const Duration(seconds: 21));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Ma TV ne répond pas pour le moment.'), findsOneWidget);
    tv.down = false;
    await tester.pump(const Duration(minutes: 1));
    await tester.pump(const Duration(minutes: 1));
    expect(tv.asked, greaterThan(2));
    expect(tv.opened, 0);
    await close(tester);
  });

  testWidgets('partie voir un film, l’alerte n’ouvre rien par-dessus', (tester) async {
    tv.down = true;
    await show(tester, watch: 'm3');
    await cover(tester);
    tv.down = false;
    await tester.pump(const Duration(minutes: 3));
    expect(tv.opened, 0);
    await close(tester);
  });

  testWidgets('une alerte touchée pendant qu’on regarde autre chose s’ouvre quand même', (tester) async {
    await show(tester);
    await cover(tester);
    alert.value = 'm5';
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(tv.opened, 1);
    expect(find.text('Ma TV ne répond pas pour le moment.'), findsOneWidget);
    await close(tester);
  });

  testWidgets('un film lancé pendant que Ma TV cherche la chaîne n’est pas recouvert', (tester) async {
    tv.slowChannels = Completer();
    await show(tester, watch: 'm3');
    expect(tv.opened, 1);
    await cover(tester);
    tv.slowChannels!.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Ma TV ne répond pas pour le moment.'), findsNothing);
    await close(tester);
  });

  for (final (cas, coupe) in [
    ('Ma TV muette', (_MaTv t) => t.down = true),
    ('Ma TV répond pendant l’absence', (_MaTv t) => t.down = false),
  ]) {
    testWidgets('VJOD quitté pendant l’attente ($cas) : rien ne s’ouvre, on le dit au retour', (tester) async {
      tv.down = true;
      await show(tester, watch: 'm3');
      final binding = tester.binding;
      for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
        binding.handleAppLifecycleStateChanged(s);
      }
      coupe(tv);
      await tester.pump(const Duration(seconds: 25));
      await tester.pump(const Duration(minutes: 5));
      expect(tv.opened, 0);
      tv.down = false;
      for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        binding.handleAppLifecycleStateChanged(s);
      }
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(tv.opened, 0);
      expect(find.text('Tu as quitté VJOD avant l’ouverture du match.'), findsOneWidget);
      await tester.tap(find.text('Réessayer'));
      await tester.pump(const Duration(seconds: 1));
      expect(tv.opened, 1);
      await close(tester);
    });
  }

  testWidgets('« Réessayer » relance l’alerte', (tester) async {
    tv.down = true;
    await show(tester, watch: 'm3');
    await tester.pump(const Duration(seconds: 21));
    await tester.pump(const Duration(seconds: 1));
    tv.down = false;
    await tester.tap(find.text('Réessayer'));
    await tester.pump(const Duration(seconds: 1));
    expect(tv.opened, 1);
    // Les chaînes ne répondent pas non plus : on peut encore réessayer, et le
    // message s'en va tout seul.
    expect(find.text('Réessayer'), findsOneWidget);
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.text('Réessayer'), findsNothing);
    await close(tester);
  });

  testWidgets('une alerte sans chaîne le dit', (tester) async {
    await show(tester, watch: 'parti');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Ma TV n’a plus de chaîne pour ce match.'), findsOneWidget);
    await close(tester);
  });

  testWidgets('la grille ne construit que les matchs qu’on approche', (tester) async {
    await show(tester);
    await tester.tap(find.text('En direct').first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(cards(), findsWidgets);
    expect(cards().evaluate().length, lessThan(30));
    final last = find.text('Équipe 119 – Visiteurs 119');
    expect(last, findsNothing);
    final page = tester.state<ScrollableState>(
      find.ancestor(of: cards().first, matching: find.byType(Scrollable)).first,
    ).position;
    for (var i = 0; i < 100 && last.evaluate().isEmpty; i++) {
      page.jumpTo(page.pixels + 600);
      await tester.pump();
    }
    expect(last, findsOneWidget);
    await close(tester);
  });

  testWidgets('à la télécommande, on descend jusqu’au dernier match', (tester) async {
    PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
    PlatformDetection.setTvMode(true);
    tv.events = [for (var i = 0; i < 40; i++) _match(i)];
    await show(tester);
    await tester.tap(find.text('En direct').first);
    await tester.pump(const Duration(milliseconds: 300));
    Focus.of(tester.element(find.text('Équipe 0 – Visiteurs 0'))).requestFocus();
    await tester.pump(const Duration(milliseconds: 300));
    for (var i = 0; i < 14; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump(const Duration(milliseconds: 400));
    }
    final last = find.text('Équipe 39 – Visiteurs 39');
    expect(last, findsOneWidget);
    expect(tester.getRect(last).top, lessThan(720));
    await close(tester);
  });
}
