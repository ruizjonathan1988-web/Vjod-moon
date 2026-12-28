import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/data/models/media_bar_slide_item.dart';
import 'package:moonfin/data/models/media_bar_state.dart';
import 'package:moonfin/data/services/background_service.dart';
import 'package:moonfin/data/viewmodels/media_bar_view_model.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/preference_constants.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/screensaver/screensaver_controller.dart';
import 'package:moonfin/ui/widgets/media_bar.dart';
import 'package:moonfin/ui/widgets/mediabar/media_bar_shelf.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_section.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_wide_card.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:playback_core/playback_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Bar extends ChangeNotifier with Fake implements MediaBarViewModel {
  @override
  MediaBarState state = const MediaBarLoading();

  @override
  List<MediaBarSlideItem> get items => switch (state) {
    MediaBarReady(:final items) => items,
    _ => const [],
  };

  void become(MediaBarState next) {
    state = next;
    notifyListeners();
  }

  @override
  Map<String, double> ratingsFor(String itemId) => const {};

  @override
  Future<void> ensureRatings(String itemId) async {}
}

class _Background extends Mock implements BackgroundService {}

class _Playback extends Mock implements PlaybackManager {}

class _State extends Mock implements PlayerState {}

class _Arbiter extends Mock implements PlaybackArbiter {}

class _Screensaver extends Mock implements ScreensaverController {}

const _picks = [
  MediaBarSlideItem(
    itemId: 'chemin',
    serverId: 'maison',
    title: 'Le Grand Chemin',
    genres: ['Drame'],
    runtime: Duration(minutes: 107),
    communityRating: 7.8,
    kicker: 'Ce soir · Seul',
    role: MediaBarSlideItem.rolePick,
  ),
  MediaBarSlideItem(
    itemId: 'mamie',
    serverId: 'maison',
    title: 'Mamie braque tout',
    kicker: 'Ce soir · Seul',
    role: MediaBarSlideItem.rolePick,
  ),
];

/// La bannière à la télécommande : « Ce soir », ses boutons, et la rangée
/// qu'elle porte dessous.
void main() {
  late _Bar bar;
  late UserPreferences prefs;
  late FocusNode focus;
  late List<String> did;

  setUp(() async {
    PlatformDetection.setTvMode(true);
    ThemeRegistry.setActiveById(ThemeRegistry.vjodId);
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    prefs = UserPreferences(store);
    await prefs.set(UserPreferences.clockBehavior, ClockBehavior.never);
    bar = _Bar();
    focus = FocusNode();
    did = [];
    final playback = _Playback();
    final state = _State();
    when(() => playback.state).thenReturn(state);
    when(() => state.isPlaying).thenReturn(false);
    when(() => state.playingStream).thenAnswer((_) => const Stream.empty());
    final screensaver = _Screensaver();
    when(() => screensaver.visible).thenReturn(ValueNotifier(false));
    GetIt.instance
      ..registerSingleton<BackgroundService>(_Background())
      ..registerSingleton<PlaybackManager>(playback)
      ..registerSingleton<PlaybackArbiter>(_Arbiter())
      ..registerSingleton<ScreensaverController>(screensaver);
  });

  tearDown(() async {
    PlatformDetection.setTvMode(false);
    ThemeRegistry.setActiveById(ThemeRegistry.moonfinId);
    await GetIt.instance.reset();
  });

  MediaBarShelf shelf(int count) => MediaBarShelf(
    title: 'Reprendre',
    count: count,
    label: (i) => 'Titre $i',
    card: (i, width, scale, focused) => VjodWideFace(
      width: width,
      scale: scale,
      title: 'Titre $i',
      progress: 0.5,
      focused: focused,
    ),
    onOpen: (i) => did.add('ouvre $i'),
    onLongPress: (i) => did.add('menu $i'),
    onReached: (i) => did.add('sur $i'),
  );

  Future<void> show(WidgetTester tester, {MediaBarShelf? row}) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('fr'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: MediaBar(
              viewModel: bar,
              prefs: prefs,
              height: 525,
              focusNode: focus,
              shelf: row,
              onNavigateDown: () async => did.add('descend'),
              onNavigateUp: () => did.add('monte'),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    focus.requestFocus();
    await tester.pump();
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Finder chosen() => find.byWidgetPredicate((w) => w is VjodWideFace && w.focused);

  testWidgets('« Reprendre » suit les boutons de « Ce soir » et s’ouvre d’un appui', (tester) async {
    bar.state = const MediaBarReady(_picks);
    await show(tester, row: shelf(6));

    expect(find.text('LE GRAND CHEMIN'), findsOneWidget);
    expect(find.text('Reprendre'), findsOneWidget, reason: 'écrit une seule fois');
    expect(chosen(), findsNothing);
    // Tout tient dans la bannière, cartes comprises.
    expect(tester.getBottomLeft(find.byType(VjodWideFace).first).dy, lessThan(525));

    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(find.descendant(of: chosen(), matching: find.text('Titre 0')), findsOneWidget);
    for (var i = 0; i < 5; i++) {
      await press(tester, LogicalKeyboardKey.arrowRight);
    }
    // La rangée a glissé : la dernière carte est entière à l'écran.
    expect(find.descendant(of: chosen(), matching: find.text('Titre 5')), findsOneWidget);
    expect(tester.getRect(chosen()).right, lessThanOrEqualTo(960));
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(did.last, 'sur 5', reason: 'la dernière carte arrête la course');

    await press(tester, LogicalKeyboardKey.select);
    expect(did.last, 'ouvre 5');
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(chosen(), findsNothing);
  });

  testWidgets('un appui long sur une carte ouvre son menu', (tester) async {
    bar.state = const MediaBarReady(_picks);
    await show(tester, row: shelf(2));
    await press(tester, LogicalKeyboardKey.arrowDown);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 600)));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    expect(did, ['menu 0']);
  });

  testWidgets('remonter vers la bannière revient sur la carte quittée', (tester) async {
    bar.state = const MediaBarReady(_picks);
    await show(tester, row: shelf(3));
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(did.last, 'descend');
    focus.unfocus();
    await tester.pump();
    focus.requestFocus();
    await tester.pump();
    expect(find.descendant(of: chosen(), matching: find.text('Titre 1')), findsOneWidget);
  });

  testWidgets('revenir d’une fiche ou du menu rend la carte, pas « Regarder »', (tester) async {
    bar.state = const MediaBarReady(_picks);
    await show(tester, row: shelf(4));
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.select);
    expect(did.last, 'ouvre 2');

    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.push(MaterialPageRoute<void>(
      builder: (_) => const Scaffold(body: Focus(autofocus: true, child: SizedBox())),
    ));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(focus.hasFocus, isFalse);
    navigator.pop();
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(focus.hasFocus, isTrue);
    expect(find.descendant(of: chosen(), matching: find.text('Titre 2')), findsOneWidget);
  });

  testWidgets('sortie par le haut, la bannière reprend sur ses boutons', (tester) async {
    bar.state = const MediaBarReady(_picks);
    await show(tester, row: shelf(3));
    await press(tester, LogicalKeyboardKey.arrowUp);
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(did.last, 'monte');
    focus.unfocus();
    await tester.pump();
    focus.requestFocus();
    await tester.pump();
    // Un seul bas mène donc à la rangée.
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(find.descendant(of: chosen(), matching: find.text('Titre 0')), findsOneWidget);
  });

  testWidgets('les idées qui arrivent ne prennent pas la carte choisie', (tester) async {
    await show(tester, row: shelf(4));
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.arrowRight);
    bar.become(const MediaBarReady(_picks));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('LE GRAND CHEMIN'), findsOneWidget);
    expect(find.descendant(of: chosen(), matching: find.text('Titre 2')), findsOneWidget);
    await press(tester, LogicalKeyboardKey.select);
    expect(did.last, 'ouvre 2');
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('« Reprendre » n’attend pas les idées de la soirée', (tester) async {
    await show(tester, row: shelf(3));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.descendant(of: chosen(), matching: find.text('Titre 0')), findsOneWidget);
    await press(tester, LogicalKeyboardKey.select);
    expect(did.last, 'ouvre 0');

    bar.become(const MediaBarReady(_picks));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('LE GRAND CHEMIN'), findsOneWidget);
    expect(focus.hasFocus, isTrue);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('le haut de la bannière prend la couleur de l’onglet', (tester) async {
    ThemeRegistry.setActiveById(ThemeRegistry.vjodId);
    bar.state = const MediaBarReady(_picks);
    await show(tester, row: shelf(6));
    final veils = [
      for (final box in tester.widgetList<DecoratedBox>(
        find.descendant(of: find.byType(MediaBar), matching: find.byType(DecoratedBox)),
      ))
        if (box.decoration case BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, :final colors)))
          colors.first.withValues(alpha: 1),
    ];
    expect(veils, contains(VjodSection.accueil.tint));
  });

  testWidgets('sans rangée à porter, bas quitte la bannière', (tester) async {
    bar.state = const MediaBarReady(_picks);
    await show(tester);
    expect(find.byType(VjodWideFace), findsNothing);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(did, ['descend']);
  });

  testWidgets('une rangée encore vide tient sa place sans prendre la main', (tester) async {
    bar.state = const MediaBarReady(_picks);
    await show(tester, row: shelf(0));
    expect(find.text('Reprendre'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(did, ['descend']);
  });
}
