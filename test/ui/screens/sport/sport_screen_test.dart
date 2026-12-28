import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin/data/models/aggregated_library.dart';
import 'package:moonfin/data/repositories/user_views_repository.dart';
import 'package:moonfin/data/services/vjod/ma_tv.dart';
import 'package:moonfin/data/services/vjod/ma_tv_sports.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/preference_constants.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/navigation/tab_scroll_memory.dart';
import 'package:moonfin/ui/screens/sport/sport_screen.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_section.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_widgets.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:server_core/server_core.dart';

import '../../widgets/bottom_nav/bottom_nav_fakes.dart';

/// Un Ma TV qui compte ce qu'on lui demande.
class _MaTv extends MaTvClient {
  int asked = 0;
  int opened = 0;
  Completer<void>? slowSports;
  bool down = false;

  @override
  bool get isConfigured => true;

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
    final failed = down;
    await slowSports?.future;
    return failed ? null : MaTvSports(events: events);
  }

  /// La première chose faite pour ouvrir la chaîne d'un match.
  @override
  Future<List<MaTvChannel>?> channelsByIds(List<String> ids) async {
    opened++;
    await slowChannels?.future;
    return null;
  }
}

class _Client extends Fake implements MediaServerClient {}

/// Une médiathèque qui ne répond pas, puis répond sans rayon Sport.
class _Views extends ChangeNotifier implements UserViewsRepository {
  bool down = true;

  @override
  Future<List<AggregatedLibrary>> getUserViews() async => down ? throw Exception('muette') : [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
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

  testWidgets('le bleu de Sport part du haut de la page et passe sous le menu', (tester) async {
    ThemeRegistry.setActiveById(ThemeRegistry.vjodId);
    await GetIt.instance<UserPreferences>().set(UserPreferences.navbarPosition, NavbarPosition.top);
    await show(tester);
    final glow = find.byType(VjodSectionGlow);
    expect(tester.widget<VjodSectionGlow>(glow).section, VjodSection.sport);
    final fond = tester.getRect(find.descendant(of: glow, matching: find.byType(Image)));
    expect(fond.topLeft, Offset.zero);
    expect(fond.width, 1280);
    // Sport absent du menu (onglet masqué) : la barre garde le bleu.
    final bar = tester.widget<DecoratedBox>(
      find.descendant(of: find.byType(VjodNavBar), matching: find.byType(DecoratedBox)).first,
    );
    final color = (bar.decoration as BoxDecoration).color!;
    expect(color.b, greaterThan(color.r * 2));
    await close(tester);
  });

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

  testWidgets('Ma TV en panne ne passe pas pour une journée sans match', (tester) async {
    tv.down = true;
    await show(tester);
    // Sous « Tout », puis sous « En direct ».
    expect(find.text('Ma TV n’a pas donné les matchs du jour.'), findsOneWidget);
    expect(find.textContaining('Aucun match aujourd’hui'), findsNothing);
    await tester.tap(find.text('En direct'));
    await tester.pump();
    expect(find.text('MA TV NE RÉPOND PAS'), findsOneWidget);
    expect(find.text('PAS DE MATCH AUJOURD’HUI'), findsNothing);

    // « Réessayer » : elle répond, sans match cette fois.
    tv
      ..down = false
      ..events = const [];
    await tester.tap(find.text('Réessayer'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('MA TV NE RÉPOND PAS'), findsNothing);
    expect(find.text('PAS DE MATCH AUJOURD’HUI'), findsOneWidget);
    await close(tester);
  });

  testWidgets('à la télécommande, la carte choisie le reste quand Ma TV tombe puis revient', (tester) async {
    PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
    PlatformDetection.setTvMode(true);
    await show(tester);
    await tester.tap(find.text('En direct'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump(const Duration(milliseconds: 300));
    final chosen = FocusManager.instance.primaryFocus;
    expect(find.descendant(of: find.byElementPredicate((e) => e == chosen!.context), matching: cards()), findsWidgets);
    tv.down = true;
    await tester.pump(const Duration(seconds: 61));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('Ma TV ne répond plus'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus, chosen);
    tv.down = false;
    await tester.pump(const Duration(seconds: 61));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('Ma TV ne répond plus'), findsNothing);
    expect(FocusManager.instance.primaryFocus, chosen);
    await close(tester);
  });

  testWidgets('« Réessayer » : une seule demande, et la télécommande reprend au filtre', (tester) async {
    PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
    PlatformDetection.setTvMode(true);
    tv.down = true;
    await show(tester);
    await tester.tap(find.text('En direct'));
    await tester.pump(const Duration(milliseconds: 300));
    final asked = tv.asked;
    tv
      ..down = false
      ..events = const []
      ..slowSports = Completer();
    final retry = find.ancestor(of: find.text('Réessayer'), matching: find.byType(Focus)).first;
    Focus.of(tester.element(find.text('Réessayer'))).requestFocus();
    await tester.pump();
    expect(retry, findsOneWidget);
    for (var i = 0; i < 2; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
    }
    expect(tv.asked, asked + 1);
    expect(find.text('Nouvel essai…'), findsOneWidget);
    expect(find.text('PAS DE MATCH AUJOURD’HUI'), findsNothing);
    tv.slowSports!.complete();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(find.text('PAS DE MATCH AUJOURD’HUI'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus!.debugLabel, 'sport live');
    await close(tester);
  });

  testWidgets('les matchs à revoir en panne le disent, et « Réessayer » suffit', (tester) async {
    final getIt = GetIt.instance;
    final views = _Views();
    await getIt.unregister<UserViewsRepository>();
    getIt
      ..registerSingleton<UserViewsRepository>(views)
      ..registerSingleton<MediaServerClient>(_Client());
    await show(tester);
    await tester.tap(find.text('À revoir').first);
    await tester.pump();
    expect(find.text('Les matchs à revoir n’ont pas pu être chargés.'), findsOneWidget);
    views.down = false;
    await tester.tap(find.text('Réessayer'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Les matchs à revoir n’ont pas pu être chargés.'), findsNothing);
    await close(tester);
  });

  testWidgets('à la télécommande, « Matchs à revoir » garde la sélection à l’écran', (tester) async {
    PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
    PlatformDetection.setTvMode(true);
    tv.events = const [];
    await show(tester);
    await tester.tap(find.text('En direct'));
    await tester.pump();
    await tester.tap(find.text('Matchs à revoir'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(FocusManager.instance.primaryFocus!.debugLabel, 'sport replay');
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
    // Le bouton du message en bas : la page a le sien, pour ses matchs.
    final retry = find.descendant(of: find.byType(SnackBar), matching: find.text('Réessayer'));
    tv.down = true;
    await show(tester, watch: 'm3');
    await tester.pump(const Duration(seconds: 21));
    await tester.pump(const Duration(seconds: 1));
    tv.down = false;
    await tester.tap(retry);
    await tester.pump(const Duration(seconds: 1));
    expect(tv.opened, 1);
    // Les chaînes ne répondent pas non plus : on peut encore réessayer, et le
    // message s'en va tout seul.
    expect(retry, findsOneWidget);
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(retry, findsNothing);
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
