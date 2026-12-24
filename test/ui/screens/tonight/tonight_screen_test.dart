import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/auth/repositories/session_repository.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/services/seerr/taste_profile.dart';
import 'package:moonfin/data/services/tonight/evening_planner.dart';
import 'package:moonfin/data/services/tonight/tonight_engine.dart';
import 'package:moonfin/data/services/tonight/tonight_models.dart';
import 'package:moonfin/data/services/tonight/tonight_service.dart';
import 'package:moonfin/data/services/vjod/tv_playlists.dart';
import 'package:moonfin/data/services/vjod/xtream_catalog.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/seerr_preferences.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/navigation/destinations.dart';
import 'package:moonfin/ui/screens/tonight/tonight_screen.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:playback_core/playback_core.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Session extends Fake implements SessionRepository {
  @override
  String? get activeUserId => null;
}

class _Items extends Fake implements ItemsApi {
  bool broken = false;
  bool watched = false;

  @override
  Future<Map<String, dynamic>> getItem(
    String itemId, {
    String? mediaSourceId,
    String? fields,
  }) async {
    if (broken) throw Exception('introuvable');
    return {
      'Id': itemId,
      'Name': itemId,
      // L'épisode a déjà dix minutes de vues.
      if (itemId == 'Les Voisins')
        'UserData': {
          'PlaybackPositionTicks': 10 * 60 * 10000000,
          'Played': watched,
        },
    };
  }
}

class _Client extends Fake implements MediaServerClient {
  @override
  final _Items itemsApi = _Items();

  @override
  String get baseUrl => 'http://serveur';
}

class _Player extends Fake implements PlaybackManager {
  List<String>? played;
  Duration? from;

  @override
  PlaybackBringupState get bringupState => PlaybackBringupState(
    phase: played == null
        ? PlaybackBringupPhase.preparing
        : PlaybackBringupPhase.stoppingPrevious,
  );

  @override
  bool get playbackDeferredToExternalPlayer => false;

  @override
  Future<void> playItems(
    List<dynamic> items, {
    int startIndex = 0,
    Duration startPosition = Duration.zero,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
    String? mediaSourceId,
    bool audioSelectionExplicit = false,
    bool subtitleSelectionExplicit = false,
    bool enableDirectPlay = true,
    bool enableDirectStream = true,
    bool enableTranscoding = true,
    bool autoPlay = true,
    bool carryTrackSelections = false,
  }) async {
    played = [for (final item in items) (item as AggregatedItem).id];
    from = startPosition;
  }

  @override
  bool autoAdvanceEnabled = true;

  @override
  void setBitrateOverride(int? mbps) {}

  @override
  void beginPlaybackPreparation() {}

  @override
  void skipExternalRoutingOnce() {}

  @override
  void cancelPlaybackPreparation() {}
}

TonightPick _pick(
  String title,
  int runtime, {
  bool film = true,
  TonightAvailability availability = TonightAvailability.inLibrary,
  XtreamTitle? iptv,
}) => TonightPick(
  candidate: TonightCandidate(
    key: title,
    mediaType: film ? 'movie' : 'tv',
    title: title,
    genres: const {TasteGenre.drama},
    runtimeMinutes: runtime,
    inProgress: !film,
    nextEpisodeLabel: film ? null : 'S2 · E4',
    availability: availability,
    playItemId: iptv == null ? title : null,
    iptv: iptv,
  ),
  score: 1,
  features: const {},
  reason: const TonightReason(TonightReasonKind.mood),
);

final _film = _pick('Le Grand Chemin', 110);
final _autre = _pick('La Longue Nuit', 105);
final _iptv = _pick(
  'Nuit Blanche',
  110,
  availability: TonightAvailability.iptv,
  iptv: const XtreamTitle(
    kind: XtreamKind.movie,
    id: '42',
    name: 'Nuit Blanche',
    tag: 'FR',
    poster: '',
    extension: 'mkv',
    searchKey: 'nuit blanche',
    tmdbId: '7',
  ),
);
final _episode = _pick('Les Voisins', 45, film: false);

TonightView _view(
  TonightAnswers answers, {
  TonightPick? first,
  TonightPick? film,
}) => TonightView(
  answers: answers,
  result: TonightResult(picks: [first ?? _film, _autre], poolSize: 2),
  plans: [TonightPlan(_episode, film ?? _film), TonightPlan(_episode, _autre)],
);

const _telephone = Size(390, 844);
const _foldFerme = Size(384, 614);
const _foldOuvert = Size(820, 900);
const _tele = Size(1280, 720);

void main() {
  late SeerrPreferences prefs;

  setUpAll(() async {
    // The test font is square: with it nothing would fit where it really does.
    final bytes = File('assets/fonts/Roboto-Regular.ttf').readAsBytesSync();
    final loader = FontLoader('Roboto')
      ..addFont(Future.value(ByteData.view(bytes.buffer)));
    await loader.load();
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = PreferenceStore();
    await store.init();
    final user = UserPreferences(store);
    await user.set(UserPreferences.use24HourClock, true);
    prefs = SeerrPreferences(store, _Session());
    // Sans réponse récente, l'écran propose plus court une fois 22 h passées :
    // les tests dépendaient de l'heure où ils tournaient.
    await prefs.setTonightAnswersJson(
      TonightAnswers(
        company: TonightCompany.alone,
        time: TonightTime.evening,
        mood: TonightMood.surprise,
        at: DateTime.now(),
      ).encode(),
    );
    GetIt.instance.registerSingleton<UserPreferences>(user);
    GetIt.instance.registerSingleton<SeerrPreferences>(prefs);
  });

  tearDown(() async {
    PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
    await GetIt.instance.reset();
  });

  Future<void> open(
    WidgetTester tester, {
    Size size = _telephone,
    TonightPick? first,
    Future<TonightView> Function(TonightAnswers answers)? search,
  }) async {
    PlatformDetection.setInterfaceLayout(
      size == _tele ? InterfaceLayout.desktop : InterfaceLayout.phone,
    );
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Roboto'),
        locale: const Locale('fr'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: TonightScreen(
          search: search ?? (a) async => _view(a, first: first),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> press(WidgetTester tester, String label) async {
    await tester.ensureVisible(find.text(label));
    await tester.pump();
    await tester.tap(find.text(label));
    await tester.pump();
  }

  Future<void> go(WidgetTester tester) async {
    await press(tester, 'C\'est parti');
    await tester.pump(const Duration(milliseconds: 300));
  }

  TonightAnswers saved() => TonightAnswers.decode(prefs.tonightAnswersJson)!;

  testWidgets('une durée précise se règle et s\'enregistre', (tester) async {
    await open(tester);
    await press(tester, 'Durée précise');
    // Part du choix précédent, « Toute la soirée ».
    expect(find.textContaining('3 h 30'), findsOneWidget);
    await press(tester, '\u221230');
    await press(tester, '\u221230');
    await press(tester, '+5');
    await press(tester, '+5');
    expect(find.textContaining('2 h 40'), findsOneWidget);
    expect(find.textContaining('Fin vers'), findsOneWidget);
    await go(tester);
    expect(saved().exactMinutes, 160);
    expect(find.textContaining('2 h 40'), findsWidgets);
  });

  testWidgets('rien trouvé : la faute au serveur seulement quand il se tait', (
    tester,
  ) async {
    const silent = 'Ton serveur ne répond pas. Réessaie dans un instant.';
    TonightView nothing(TonightAnswers a, {required bool serverSilent}) =>
        TonightView(
          answers: a,
          result: TonightResult.empty,
          serverSilent: serverSilent,
        );
    var asked = 0;
    await open(
      tester,
      search: (a) async => switch (asked++) {
        0 => nothing(a, serverSilent: true),
        1 => throw StateError('coupure'),
        _ => nothing(a, serverSilent: false),
      },
    );
    await go(tester);
    expect(find.text(silent), findsOneWidget);
    expect(find.textContaining('Rien ne colle'), findsNothing);

    await press(tester, 'Réessayer');
    await tester.pump(const Duration(milliseconds: 300));
    expect(asked, 2);
    expect(find.text(silent), findsOneWidget);

    await press(tester, 'Réessayer');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(silent), findsNothing);
    expect(find.textContaining('Rien ne colle'), findsOneWidget);
  });

  testWidgets('l\'heure de coucher remplace la durée', (tester) async {
    await open(tester);
    await press(tester, 'Durée précise');
    await press(tester, 'Je me couche à…');
    expect(find.textContaining('Il te reste'), findsOneWidget);
    await go(tester);
    expect(saved().exactMinutes, isNull);
    expect(saved().bedtime, isNotNull);
    expect(find.textContaining('Coucher à'), findsOneWidget);
  });

  testWidgets('les trois réponses d\'avant effacent la limite précise', (
    tester,
  ) async {
    await open(tester);
    await press(tester, 'Durée précise');
    await press(tester, 'Peu importe');
    expect(find.text('+30'), findsNothing);
    await go(tester);
    expect(saved().isExact, isFalse);
    // Sans limite, pas de soirée à remplir.
    expect(find.text('Une soirée complète'), findsNothing);
  });

  testWidgets('l\'heure de fin ne s\'affiche que pour ce qui est prêt', (
    tester,
  ) async {
    await open(tester);
    await go(tester);
    expect(find.textContaining('Lancé maintenant, fin vers'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());

    await open(
      tester,
      first: _pick(
        'À demander',
        100,
        availability: TonightAvailability.requestable,
      ),
    );
    await go(tester);
    expect(find.text('À demander'), findsWidgets);
    expect(find.textContaining('Lancé maintenant'), findsNothing);
  });

  testWidgets('un film de l\'IPTV dit d\'où il vient et quand il finit', (
    tester,
  ) async {
    await open(tester, first: _iptv);
    await go(tester);
    expect(find.text('Merci l\'IPTV'), findsOneWidget);
    expect(find.text('Lancer'), findsOneWidget);
    expect(find.textContaining('Lancé maintenant, fin vers'), findsOneWidget);
  });

  for (final (name, size) in const [
    ('téléphone', _telephone),
    ('Fold fermé', _foldFerme),
    ('Fold ouvert', _foldOuvert),
    ('télé', _tele),
  ]) {
    testWidgets('la soirée complète tient sur $name et change', (tester) async {
      await open(tester, size: size);
      await press(tester, 'Durée précise');
      await go(tester);
      expect(find.text('Une soirée complète'), findsOneWidget);
      expect(find.text('Les Voisins'), findsOneWidget);
      expect(find.textContaining('S2 · E4'), findsOneWidget);
      expect(find.textContaining('2 h 35 sur 3 h 30'), findsOneWidget);
      await press(tester, 'Autre soirée');
      expect(find.textContaining('2 h 30 sur 3 h 30'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  group('Lancer la soirée', () {
    late _Client client;
    late _Player player;

    setUp(() {
      client = _Client();
      player = _Player();
      GetIt.instance.registerSingleton<MediaServerClient>(client);
      GetIt.instance.registerSingleton<PlaybackManager>(player);
    });

    Future<void> openFromHome(
      WidgetTester tester, {
      TonightPick? first,
      TonightPick? film,
      String button = 'Lancer la soirée',
    }) async {
      PlatformDetection.setInterfaceLayout(InterfaceLayout.phone);
      tester.view.physicalSize = _telephone;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (context, _) => TextButton(
              onPressed: () async {
                final router = GoRouter.of(context);
                // Comme showTonight, qui ouvre ce qui a été choisi.
                final route = await Navigator.of(
                  context,
                  rootNavigator: true,
                ).push<String>(
                MaterialPageRoute<String>(
                  fullscreenDialog: true,
                  builder: (_) => TonightScreen(
                    search: (a) async => _view(a, first: first, film: film),
                  ),
                ),
              );
                if (route != null) unawaited(router.push(route));
              },
              child: const Text('Accueil'),
            ),
          ),
          GoRoute(
            path: Destinations.providerPlayerPath,
            builder: (context, state) => TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text('IPTV ${state.uri.queryParameters['w_id']}'),
            ),
          ),
          GoRoute(
            path: Destinations.videoPlayer,
            builder: (context, _) => TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Lecteur'),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        MaterialApp.router(
          theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Roboto'),
          locale: const Locale('fr'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          routerConfig: router,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Accueil'));
      await tester.pumpAndSettle();
      await press(tester, 'Durée précise');
      await go(tester);
      await press(tester, button);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    testWidgets('met les deux titres à la suite, puis rend l\'Accueil', (
      tester,
    ) async {
      await openFromHome(tester);
      expect(player.played, ['Les Voisins', 'Le Grand Chemin']);
      expect(player.from, const Duration(minutes: 10));
      expect(find.text('Lecteur').hitTestable(), findsOneWidget);

      await tester.tap(find.text('Lecteur'));
      await tester.pumpAndSettle();
      expect(find.text('Accueil').hitTestable(), findsOneWidget);
      expect(find.byType(TonightScreen), findsNothing);
    });

    group('avec un film de l\'IPTV', () {
      setUp(() async {
        await prefs.setVjodTvPlaylistsJson(
          TvPlaylists.encode(const [
            TvPlaylist(
              id: 'essai',
              name: 'Essai',
              kind: TvPlaylistKind.xtream,
              url: 'http://fournisseur.invalid',
              username: 'essai',
              password: 'essai',
            ),
          ]),
        );
      });

      testWidgets('un appui le lance, sans demande', (tester) async {
        await openFromHome(tester, first: _iptv, button: 'Lancer');
        expect(find.text('IPTV 42').hitTestable(), findsOneWidget);
        expect(player.played, isNull);
      });

      testWidgets('il démarre quand l\'épisode est fini', (tester) async {
        client.itemsApi.watched = true;
        await openFromHome(tester, film: _iptv);
        expect(player.played, ['Les Voisins']);
        // L'épisode ne doit pas enchaîner sur la saison suivante.
        expect(player.autoAdvanceEnabled, isFalse);

        await tester.tap(find.text('Lecteur'));
        await tester.pumpAndSettle();
        expect(find.text('IPTV 42').hitTestable(), findsOneWidget);

        await tester.tap(find.text('IPTV 42'));
        await tester.pumpAndSettle();
        expect(find.text('Accueil').hitTestable(), findsOneWidget);
      });

      testWidgets('il ne démarre pas si on quitte l\'épisode en route', (
        tester,
      ) async {
        await openFromHome(tester, film: _iptv);
        await tester.tap(find.text('Lecteur'));
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        expect(find.text('IPTV 42'), findsNothing);
        expect(find.text('Accueil').hitTestable(), findsOneWidget);
      });
    });

    testWidgets('dit quand un titre n\'est plus là', (tester) async {
      client.itemsApi.broken = true;
      await openFromHome(tester);
      expect(player.played, isNull);
      expect(find.textContaining('n\'a pas pu démarrer'), findsOneWidget);
    });
  });

  test('l\'heure de coucher proposée est utile à toute heure', () {
    expect(
      tonightDefaultBedtime(DateTime(2026, 12, 23, 20)),
      DateTime(2026, 12, 23, 23, 30),
    );
    expect(
      tonightDefaultBedtime(DateTime(2026, 12, 23, 23, 7)),
      DateTime(2026, 12, 24, 1, 5),
    );
    expect(
      tonightDefaultBedtime(DateTime(2026, 12, 23, 10)),
      DateTime(2026, 12, 23, 12),
    );
  });

  test('une heure de coucher passée ne se propose plus', () async {
    final now = DateTime(2026, 12, 23, 22);
    final answers = TonightAnswers(
      company: TonightCompany.alone,
      time: TonightTime.evening,
      mood: TonightMood.laugh,
      at: now,
    ).withBedtime(DateTime(2026, 12, 23, 23, 30), now: now);
    await prefs.setTonightAnswersJson(answers.encode());
    final service = TonightService.instance;
    expect(
      service.suggestAnswers(now: DateTime(2026, 12, 23, 22, 30)).isExact,
      isTrue,
    );
    expect(
      service.suggestAnswers(now: DateTime(2026, 12, 23, 23, 45)).isExact,
      isFalse,
    );
  });
}
