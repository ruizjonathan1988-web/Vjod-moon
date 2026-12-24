// La loupe des jeux : on cherche dès les premières consoles lues, et une
// console muette se redemande sans relire les autres.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/data/services/games/local_games.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/ui/screens/games/game_search_screen.dart';
import 'package:moonfin/ui/theme/app_theme.dart';
import 'package:moonfin/util/games/game_lists.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockMediaServerClient extends Mock implements MediaServerClient {}

class _MockGamesApi extends Mock implements GamesApi {}

/// Aucun jeu sur l'appareil, sans disque.
class _NoDeviceGames extends LocalGamesStore {
  @override
  Future<void> load() async {}
}

GameSummary _game(String id, String title, String system) => GameSummary(
  id: id,
  title: title,
  system: system,
  core: system,
  fileName: '$id.zip',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _MockGamesApi api;

  setUp(() async {
    await GetIt.instance.reset();
    SharedPreferences.setMockInitialValues(const {});
    GameLists.clear();
    LocalGamesStore.instance = _NoDeviceGames();
    ThemeRegistry.setActiveById(ThemeRegistry.moonfinId);
    final client = _MockMediaServerClient();
    api = _MockGamesApi();
    when(() => client.gamesApi).thenReturn(api);
    GetIt.instance.registerSingleton<MediaServerClient>(client);
    when(
      () => api.thumbUrl(
        libraryId: any(named: 'libraryId'),
        gameId: any(named: 'gameId'),
        kind: any(named: 'kind'),
      ),
    ).thenReturn('');
    when(() => api.getSystems('retro')).thenAnswer(
      (_) async => const [
        GameSystem(id: 'snes', name: 'Super Nintendo', core: 'snes', gameCount: 2),
        GameSystem(id: 'nes', name: 'Nintendo NES', core: 'nes', gameCount: 1),
      ],
    );
    when(
      () => api.getGames('retro', system: 'snes'),
    ).thenAnswer((_) async => [_game('1', 'Zelda III', 'snes')]);
  });

  tearDown(() async {
    LocalGamesStore.instance = LocalGamesStore();
    await GetIt.instance.reset();
  });

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.buildTheme(ThemeRegistry.active),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const GameSearchScreen(libraryId: 'retro'),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  Future<void> search(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.pump(const Duration(milliseconds: 250));
  }

  testWidgets('on cherche sans attendre la console la plus lente', (
    tester,
  ) async {
    final slow = Completer<List<GameSummary>>();
    when(
      () => api.getGames('retro', system: 'nes'),
    ).thenAnswer((_) => slow.future);
    await open(tester);
    expect(find.text('Encore une console à lire…'), findsOneWidget);

    await search(tester, 'zelda');
    expect(find.text('Zelda III'), findsWidgets);
    expect(find.text('Zelda II'), findsNothing);

    slow.complete([_game('2', 'Zelda II', 'nes')]);
    await tester.pump();
    await tester.pump();
    expect(find.text('Zelda II'), findsWidgets);
    expect(find.text('Encore une console à lire…'), findsNothing);
  });

  testWidgets('une console muette est dite, puis seule redemandée', (
    tester,
  ) async {
    var down = true;
    when(() => api.getGames('retro', system: 'nes')).thenAnswer((_) async {
      if (down) throw StateError('coupé');
      return [_game('2', 'Zelda II', 'nes')];
    });
    await open(tester);
    await search(tester, 'zelda');
    expect(find.text('Certaines consoles n\'ont pas répondu.'), findsOneWidget);

    down = false;
    await tester.tap(find.text('Réessayer'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Zelda II'), findsWidgets);
    expect(find.text('Certaines consoles n\'ont pas répondu.'), findsNothing);
    verify(() => api.getGames('retro', system: 'snes')).called(1);
    verify(() => api.getGames('retro', system: 'nes')).called(2);
  });

  testWidgets('à la télécommande, « Réessayer » garde la sélection jusqu\'à la '
      'réponse, puis la donne aux jeux', (tester) async {
    Completer<List<GameSummary>>? essai;
    when(() => api.getGames('retro', system: 'nes')).thenAnswer((_) async {
      final attente = essai;
      if (attente == null) throw StateError('coupé');
      return attente.future;
    });
    bool dansLeChamp() =>
        tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus;
    FocusNode bouton() => Focus.of(tester.element(find.text('Réessayer')));

    await open(tester);
    await search(tester, 'zelda');
    bouton().requestFocus();
    await tester.pump();
    expect(dansLeChamp(), isFalse);

    // Un nouvel échec : rien ne bouge.
    final deuxieme = essai = Completer<List<GameSummary>>();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(bouton().hasFocus, isTrue);
    expect(find.text('Zelda III'), findsWidgets);
    deuxieme.completeError(StateError('encore coupé'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Certaines consoles n\'ont pas répondu.'), findsOneWidget);
    expect(bouton().hasFocus, isTrue);

    // La réponse arrive : le bouton part, le clavier ne s'ouvre pas.
    final troisieme = essai = Completer<List<GameSummary>>();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    troisieme.complete([_game('2', 'Zelda II', 'nes')]);
    for (var i = 0; i < 3; i++) {
      await tester.pump();
    }
    expect(find.text('Réessayer'), findsNothing);
    expect(find.text('Zelda II'), findsWidgets);
    expect(dansLeChamp(), isFalse);
  });
}
