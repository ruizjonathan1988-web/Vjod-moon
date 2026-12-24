import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/services/vjod/noel_films.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/navigation/destinations.dart';
import 'package:moonfin/ui/screens/vjod/noel_screen.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:playback_core/playback_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Lecteur extends Fake implements PlaybackManager {
  final bool enPanne;
  List<String>? lus;
  String? source;
  int? audio;
  Duration? depart;
  int essais = 0;
  _Lecteur({this.enPanne = false});

  @override
  PlaybackBringupState get bringupState => PlaybackBringupState(
    phase: lus == null
        ? PlaybackBringupPhase.preparing
        : PlaybackBringupPhase.stoppingPrevious,
  );
  @override
  bool get playbackDeferredToExternalPlayer => false;
  @override
  void beginPlaybackPreparation() {}
  @override
  void skipExternalRoutingOnce() {}
  @override
  void cancelPlaybackPreparation() {}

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
    essais++;
    if (enPanne) throw Exception('lecture impossible');
    lus = [for (final item in items) (item as AggregatedItem).id];
    source = mediaSourceId;
    audio = audioStreamIndex;
    depart = startPosition;
  }
}

AggregatedItem _film(String nom, {Map<String, dynamic> plus = const {}}) =>
    AggregatedItem(
      id: nom.toLowerCase().replaceAll(' ', '-'),
      serverId: 's',
      rawData: {'Name': nom, 'Type': 'Movie', ...plus},
    );

final _grinch = _film(
  'Le Grinch',
  plus: {
    'ProductionYear': 2018,
    'RunTimeTicks': 51000000000,
    'RemoteTrailers': [
      {'Url': 'https://exemple.fr/ba'},
    ],
    'MediaSources': [
      {
        'Id': 'fichier-4k',
        'Name': '4K',
        'MediaStreams': [
          {'Type': 'Video', 'Width': 3840, 'DisplayTitle': '4K HEVC'},
          {'Type': 'Audio', 'Index': 1, 'Language': 'fre', 'DisplayTitle': 'Français 5.1'},
          {'Type': 'Audio', 'Index': 2, 'Language': 'eng', 'DisplayTitle': 'Anglais 5.1'},
        ],
      },
    ],
  },
);
final _klaus = _film('Klaus');
final _films = FilmsDeNoel(
  principal: _grinch,
  enCours: _klaus,
  tous: [_grinch, _klaus],
);

const _telephone = Size(390, 844);
const _couche = Size(844, 390);
const _foldFerme = Size(384, 614);
const _foldOuvert = Size(820, 900);
const _tele = Size(1150, 647);

Future<void> _police(String nom, String fichier) async {
  final octets = File(fichier).readAsBytesSync();
  await (FontLoader(nom)
        ..addFont(Future.value(ByteData.view(octets.buffer))))
      .load();
}

void main() {
  late GoRouter routeur;

  setUpAll(() async {
    await _police('Roboto', 'assets/fonts/Roboto-Regular.ttf');
    await _police('Anton', 'assets/fonts/Anton-Regular.ttf');
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = PreferenceStore();
    await store.init();
    GetIt.instance.registerSingleton<UserPreferences>(UserPreferences(store));
  });

  tearDown(() async {
    PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
    PlatformDetection.setTvMode(false);
    await GetIt.instance.reset();
  });

  /// Ouvre un faux Accueil, puis l'écran de Noël par-dessus.
  Future<void> ouvrir(
    WidgetTester tester, {
    Future<FilmsDeNoel> Function()? chercher,
    Size taille = _tele,
    Widget accueil = const Text('ACCUEIL'),
  }) async {
    final tele = taille == _tele;
    PlatformDetection.setTvMode(tele);
    PlatformDetection.setInterfaceLayout(
      tele ? InterfaceLayout.tv : InterfaceLayout.phone,
    );
    tester.view.physicalSize = taille;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Widget page(String texte) => Scaffold(body: Text(texte));
    routeur = GoRouter(
      initialLocation: Destinations.home,
      routes: [
        GoRoute(
          path: Destinations.home,
          builder: (_, _) => Scaffold(body: accueil),
        ),
        GoRoute(
          path: '/item/:id',
          builder: (_, s) => page('FICHE ${s.uri}'),
        ),
        GoRoute(
          path: Destinations.videoPlayer,
          builder: (_, _) => page('LECTEUR'),
        ),
        GoRoute(
          path: Destinations.trailerPlayer,
          builder: (_, s) => page('BANDE ${s.uri.queryParameters['url']}'),
        ),
      ],
    );
    addTearDown(routeur.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Roboto'),
        locale: const Locale('fr'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: routeur,
      ),
    );
    final navigateur = tester.state<NavigatorState>(find.byType(Navigator).first);
    unawaited(
      navigateur
          .push<String>(
            MaterialPageRoute(
              builder: (_) => NoelScreen(
                annee: 2026,
                chercher: chercher ?? () async => _films,
              ),
            ),
          )
          .then((d) => d == null ? null : routeur.push(d)),
    );
    await tester.pumpAndSettle();
  }

  Future<void> toucher(WidgetTester tester, String cle) async {
    await tester.ensureVisible(find.byKey(Key(cle)));
    await tester.pump();
    await tester.tap(find.byKey(Key(cle)));
    await tester.pumpAndSettle();
  }

  bool choisi(WidgetTester tester, String cle) {
    final contexte = FocusManager.instance.primaryFocus?.context;
    if (contexte == null) return false;
    return find
        .ancestor(
          of: find.byElementPredicate((e) => e == contexte),
          matching: find.byKey(Key(cle)),
        )
        .evaluate()
        .isNotEmpty;
  }

  testWidgets('OK sur la télécommande lance le film du jour', (tester) async {
    await ouvrir(tester);
    expect(find.text('JOYEUX NOËL'), findsOneWidget);
    expect(find.text('NOËL 2026'), findsOneWidget);
    expect(find.textContaining('Le Grinch', findRichText: true), findsOneWidget);
    expect(find.textContaining('4K  ·  FR EN', findRichText: true), findsOneWidget);
    expect(choisi(tester, 'noel-principal'), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(
      find.text('FICHE /item/le-grinch?serverId=s&autoPlay=true'),
      findsOneWidget,
    );
    // Retour depuis la fiche ramène à l'Accueil, pas à cet écran.
    routeur.pop();
    await tester.pumpAndSettle();
    expect(find.text('ACCUEIL'), findsOneWidget);
    expect(find.byType(NoelScreen), findsNothing);
  });

  testWidgets('le logo est le vrai fichier, jamais un texte', (tester) async {
    await ouvrir(tester);
    final logo = tester.widget<Image>(find.byKey(const Key('noel-logo')));
    expect((logo.image as AssetImage).assetName, 'assets/images/vjod_logo.png');
    expect(find.text('VJOD'), findsNothing);
  });

  testWidgets('« En cours » reprend le film commencé', (tester) async {
    await ouvrir(tester);
    await toucher(tester, 'noel-en-cours');
    expect(find.textContaining('FICHE /item/klaus'), findsOneWidget);
    expect(find.textContaining('autoPlay=true'), findsOneWidget);
  });

  testWidgets('« Bande-annonce » ouvre celle du film', (tester) async {
    await ouvrir(tester);
    await toucher(tester, 'noel-bande-annonce');
    expect(find.text('BANDE https://exemple.fr/ba'), findsOneWidget);
  });

  testWidgets('« Ma liste de Noël » montre les films et ouvre leur fiche', (
    tester,
  ) async {
    await ouvrir(tester);
    await toucher(tester, 'noel-liste');
    expect(find.text('MA LISTE DE NOËL'), findsOneWidget);
    expect(find.text('Le Grinch'), findsWidgets);
    await tester.tap(find.text('Klaus').last);
    await tester.pumpAndSettle();
    expect(find.text('FICHE /item/klaus?serverId=s'), findsOneWidget);
  });

  testWidgets('« Sources & langues » lance la langue choisie', (tester) async {
    final lecteur = _Lecteur();
    GetIt.instance.registerSingleton<PlaybackManager>(lecteur);
    await ouvrir(tester, taille: _telephone);
    await toucher(tester, 'noel-sources');
    expect(find.text('Français 5.1'), findsOneWidget);
    await tester.tap(find.text('Anglais 5.1'));
    await tester.pumpAndSettle();
    expect(find.text('LECTEUR'), findsOneWidget);
    expect(lecteur.lus, ['le-grinch']);
    expect((lecteur.source, lecteur.audio), ('fichier-4k', 2));
    routeur.pop();
    await tester.pumpAndSettle();
    expect(find.byType(NoelScreen), findsOneWidget);
  });

  testWidgets('une lecture qui ne démarre pas se dit', (tester) async {
    final lecteur = _Lecteur(enPanne: true);
    GetIt.instance.registerSingleton<PlaybackManager>(lecteur);
    await ouvrir(tester, taille: _telephone);
    await toucher(tester, 'noel-sources');
    await tester.tap(find.text('Français 5.1'));
    await tester.pumpAndSettle();
    expect(lecteur.essais, 1);
    expect(find.textContaining('La lecture n’a pas pu démarrer'), findsOneWidget);
    expect(find.byType(NoelScreen), findsOneWidget);
  });

  testWidgets('sans film de Noël, il reste le message et l\'Accueil', (
    tester,
  ) async {
    await ouvrir(tester, chercher: () async => const FilmsDeNoel());
    expect(find.text('JOYEUX NOËL'), findsOneWidget);
    expect(find.text('Lancer la magie'), findsNothing);
    expect(find.byKey(const Key('noel-liste')), findsNothing);
    expect(find.byKey(const Key('noel-sources')), findsNothing);
    expect(find.byKey(const Key('noel-bande-annonce')), findsNothing);
    expect(choisi(tester, 'noel-principal'), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('ACCUEIL'), findsOneWidget);
  });

  testWidgets('serveur en panne : l\'écran le dit, « Réessayer » marche', (
    tester,
  ) async {
    var essais = 0;
    await ouvrir(
      tester,
      chercher: () async =>
          essais++ == 0 ? throw Exception('coupé') : _films,
    );
    expect(find.textContaining('Le serveur ne répond pas'), findsOneWidget);
    await tester.tap(find.text('Réessayer'));
    await tester.pumpAndSettle();
    expect(find.text('Lancer la magie'), findsOneWidget);
    expect(choisi(tester, 'noel-principal'), isTrue);
  });

  testWidgets('pressé pendant la recherche, le film part dès qu\'il arrive', (
    tester,
  ) async {
    final reponse = Completer<FilmsDeNoel>();
    await ouvrir(tester, chercher: () => reponse.future);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(find.text('Un instant…'), findsOneWidget);
    reponse.complete(_films);
    await tester.pumpAndSettle();
    expect(find.textContaining('FICHE /item/le-grinch'), findsOneWidget);
  });

  testWidgets('Retour pendant la recherche ferme, sans rien ouvrir ensuite', (
    tester,
  ) async {
    final reponse = Completer<FilmsDeNoel>();
    await ouvrir(tester, chercher: () => reponse.future);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    reponse.complete(_films);
    await tester.pumpAndSettle();
    expect(find.text('ACCUEIL'), findsOneWidget);
    expect(find.textContaining('FICHE'), findsNothing);
  });

  testWidgets('un film arrivé pendant que l\'écran se ferme ne lance rien', (
    tester,
  ) async {
    final reponse = Completer<FilmsDeNoel>();
    await ouvrir(tester, chercher: () => reponse.future);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 50));
    reponse.complete(_films);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('ACCUEIL'), findsOneWidget);
    expect(find.textContaining('FICHE'), findsNothing);
  });

  testWidgets('un message passé devant n\'est pas fermé par le film', (
    tester,
  ) async {
    final reponse = Completer<FilmsDeNoel>();
    await ouvrir(tester, chercher: () => reponse.future);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    unawaited(
      showDialog<void>(
        context: tester.element(find.byType(NoelScreen)),
        builder: (_) => const AlertDialog(content: Text('MESSAGE')),
      ),
    );
    await tester.pumpAndSettle();
    reponse.complete(_films);
    await tester.pumpAndSettle();
    expect(find.text('MESSAGE'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await toucher(tester, 'noel-principal');
    expect(find.textContaining('FICHE /item/le-grinch'), findsOneWidget);
  });

  testWidgets('en mode enfant, ni bande-annonce ni choix du fichier', (
    tester,
  ) async {
    await GetIt.instance<UserPreferences>().set(
      UserPreferences.kidsModeEnabled,
      true,
    );
    await ouvrir(tester);
    expect(find.text('Lancer la magie'), findsOneWidget);
    expect(find.byKey(const Key('noel-bande-annonce')), findsNothing);
    expect(find.byKey(const Key('noel-sources')), findsNothing);
  });

  testWidgets('détails du film indisponibles : dit, avec « Réessayer »', (
    tester,
  ) async {
    var essais = 0;
    await ouvrir(
      tester,
      chercher: () async => essais++ == 0
          ? FilmsDeNoel(principal: _klaus, tous: [_klaus], sansDetails: true)
          : _films,
    );
    expect(
      find.textContaining('bande-annonce indisponibles', findRichText: true),
      findsOneWidget,
    );
    await tester.tap(find.text('Réessayer'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('noel-bande-annonce')), findsOneWidget);
  });

  testWidgets('l\'Accueil qui finit de charger ne prend pas la sélection', (
    tester,
  ) async {
    final rangee = FocusNode();
    addTearDown(rangee.dispose);
    await ouvrir(
      tester,
      accueil: Focus(focusNode: rangee, child: const Text('ACCUEIL')),
    );
    rangee.requestFocus();
    await tester.pumpAndSettle();
    expect(choisi(tester, 'noel-principal'), isTrue);
  });

  testWidgets('on en sort par la croix au doigt, par Retour sur la télé', (
    tester,
  ) async {
    await ouvrir(tester, taille: _foldFerme);
    await tester.tap(find.byKey(const Key('noel-fermer')));
    await tester.pumpAndSettle();
    expect(find.byType(NoelScreen), findsNothing);
    expect(find.text('ACCUEIL'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await ouvrir(tester);
    expect(find.byKey(const Key('noel-fermer')), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(NoelScreen), findsNothing);
    expect(find.text('ACCUEIL'), findsOneWidget);
  });

  for (final (nom, taille) in const [
    ('téléphone', _telephone),
    ('téléphone couché', _couche),
    ('Fold fermé', _foldFerme),
    ('Fold ouvert', _foldOuvert),
    ('télé', _tele),
  ]) {
    testWidgets('tout tient sur $nom, même un titre très long', (tester) async {
      final long = _film(
        'Le très long et merveilleux Noël de la grande famille du bout du monde',
        plus: {..._grinch.rawData}..remove('Name'),
      );
      await ouvrir(
        tester,
        taille: taille,
        chercher: () async =>
            FilmsDeNoel(principal: long, enCours: long, tous: [long]),
      );
      expect(tester.takeException(), isNull);
      await toucher(tester, 'noel-accueil');
      expect(find.text('ACCUEIL'), findsOneWidget);
    });
  }

  group('à l\'ouverture de l\'Accueil', () {
    Future<void> accueil(
      WidgetTester tester,
      DateTime jour, {
      String profil = 'jon',
      bool ailleurs = false,
    }) async {
      await tester.pumpWidget(const SizedBox());
      late BuildContext contexte;
      final r = GoRouter(
        initialLocation: Destinations.home,
        routes: [
          GoRoute(
            path: Destinations.home,
            builder: (c, _) {
              contexte = c;
              return const Scaffold(body: Text('ACCUEIL'));
            },
          ),
          GoRoute(
            path: '/ailleurs',
            builder: (_, _) => const Scaffold(body: Text('AILLEURS')),
          ),
        ],
      );
      addTearDown(r.dispose);
      await tester.pumpWidget(
        MaterialApp.router(key: UniqueKey(), routerConfig: r),
      );
      if (ailleurs) {
        unawaited(r.push('/ailleurs'));
        await tester.pumpAndSettle();
      }
      unawaited(maybeShowNoel(contexte, now: jour, profile: profil));
      await tester.pumpAndSettle();
    }

    testWidgets('une fois par jour et par profil, pendant les fêtes', (
      tester,
    ) async {
      final ecran = find.byType(NoelScreen);
      await accueil(tester, DateTime(2026, 12, 10));
      expect(ecran, findsNothing);
      await accueil(tester, DateTime(2026, 12, 24, 9));
      expect(ecran, findsOneWidget);
      await accueil(tester, DateTime(2026, 12, 24, 21));
      expect(ecran, findsNothing);
      await accueil(tester, DateTime(2026, 12, 24, 21), profil: 'lea');
      expect(ecran, findsOneWidget);
      await accueil(tester, DateTime(2026, 12, 25, 9));
      expect(ecran, findsOneWidget);
      await accueil(tester, DateTime(2026, 12, 28));
      expect(ecran, findsNothing);
    });

    testWidgets('ne couvre pas ce qu\'un lien ou une alerte a ouvert', (
      tester,
    ) async {
      await accueil(tester, DateTime(2026, 12, 24), ailleurs: true);
      expect(find.byType(NoelScreen), findsNothing);
      // Pas compté comme vu : il viendra à la prochaine ouverture.
      await accueil(tester, DateTime(2026, 12, 24));
      expect(find.byType(NoelScreen), findsOneWidget);
    });
  });
}
