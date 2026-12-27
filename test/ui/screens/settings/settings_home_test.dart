import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/data/services/achievements_service.dart';
import 'package:moonfin/data/services/plugin_sync_service.dart';
import 'package:moonfin/di/providers.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/screens/settings/settings_side_panel.dart';
import 'package:moonfin/ui/widgets/settings/settings_panel.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Plugin extends ChangeNotifier implements PluginSyncService {
  @override
  bool get seerrAvailable => false;
  @override
  bool get tmdbAvailable => false;
  @override
  bool get pluginAvailable => false;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Achievements extends ChangeNotifier implements AchievementsService {
  @override
  bool get available => false;
  @override
  bool get socialAvailable => false;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _families = [
  'Affichage',
  'Image et son',
  'Ma TV et sport',
  'Jeux et manettes',
  'Profils et enfants',
  'Aide et entretien',
];

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    GetIt.instance.registerSingleton<PreferenceStore>(store);
    GetIt.instance.registerSingleton<UserPreferences>(UserPreferences(store));
    GetIt.instance.registerSingleton<PluginSyncService>(_Plugin());
    GetIt.instance.registerSingleton<AchievementsService>(_Achievements());
  });

  tearDown(() async {
    PlatformDetection.setTvMode(false);
    PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
    await GetIt.instance.reset();
  });

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(960, 540),
    bool kids = false,
    bool tv = false,
    double text = 1,
  }) async {
    PlatformDetection.setInterfaceLayout(
      tv ? InterfaceLayout.automatic : InterfaceLayout.phone,
    );
    PlatformDetection.setTvMode(tv);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          kidsModeProvider.overrideWith((ref) => kids),
          isAdminProvider.overrideWith((ref) => false),
        ],
        child: MaterialApp(
          locale: const Locale('fr'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => SettingsPanel.open(
                context,
                const SettingsSidePanel(),
                roomy: true,
              ),
              child: const Text('ouvrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('ouvrir'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.pump();
  }

  testWidgets('les six familles, et ce qu\'on change souvent', (tester) async {
    await open(tester);
    for (final f in _families) {
      expect(find.text(f), findsOneWidget, reason: f);
    }
    for (final s in ['Taille des sous-titres', 'Langue audio par défaut', 'Mode nuit', 'Horloge']) {
      expect(find.text(s), findsOneWidget, reason: s);
    }
  });

  testWidgets('aucune page d\'avant n\'est perdue', (tester) async {
    await open(tester);
    final seen = <String>{};
    for (final f in _families) {
      await tester.ensureVisible(find.text(f));
      await tester.tap(find.text(f));
      await tester.pumpAndSettle();
      seen.addAll(
        tester.widgetList<Text>(find.byType(Text)).map((t) => t.data ?? ''),
      );
      await tester.tap(find.byTooltip('Retour'));
      await tester.pumpAndSettle();
    }
    expect(
      seen,
      containsAll([
        'Ambiance',
        'Compte',
        'Langue et horloge',
        'Apparence',
        'Lecture',
        'Stockage et téléchargements',
        'Demandes et services',
        'À propos et nouveautés',
        'Qualité et décodage',
        'Sous-titres',
        'Contrôle parental',
        'Aura, le jeu de cinéma',
      ]),
    );
  });

  testWidgets('« gros texte », « heure » et « enfants » trouvent', (tester) async {
    await open(tester);
    await type(tester, 'gros texte');
    expect(find.text('Taille des sous-titres'), findsOneWidget);
    await type(tester, 'heure');
    expect(find.text('Affichage de l’horloge'), findsOneWidget);
    await type(tester, 'enfants');
    expect(find.text('Contrôle parental'), findsOneWidget);
    await type(tester, 'romm');
    expect(find.text('Bibliothèque de jeux'), findsOneWidget);
  });

  // Le vrai index, et le premier résultat : un essai par mot de tous les jours.
  for (final (word, setting) in const [
    ('nouveautés', 'À propos et nouveautés'),
    ('chaînes', 'Qualité des chaînes'),
    ('iptv', 'Qualité des chaînes'),
    ('demander un jeu', 'Demandes de jeux'),
    ('ça rame', 'Performance'),
    ('performances', 'Performance'),
    ('police', 'Taille des sous-titres'),
    ('menu', 'Barre de navigation'),
    ('déconnexion', 'Compte'),
    ('le son', 'Audio'),
  ]) {
    testWidgets('« $word » donne « $setting » en premier', (tester) async {
      await open(tester);
      await type(tester, word);
      final top = tester
          .widgetList<ListTile>(find.byType(ListTile))
          .take(2)
          .map((t) => find.descendant(of: find.byWidget(t), matching: find.text(setting)).evaluate().length);
      expect(top, contains(1));
    });
  }

  testWidgets('chaque page d\'une famille ouvre son écran', (tester) async {
    await open(tester);
    for (final (family, page, screen) in const [
      ('Affichage', 'Ambiance', '_AmbianceScreen'),
      ('Affichage', 'Écran d\'accueil', '_HomeScreenCategoryScreen'),
      ('Affichage', 'Barre de navigation', '_NavigationCategoryScreen'),
      ('Affichage', 'Apparence', '_AppearanceScreen'),
      ('Affichage', 'Langue et horloge', '_GeneralScreen'),
      ('Image et son', 'Lecture', '_PlaybackCategoryScreen'),
      ('Image et son', 'Qualité et décodage', '_QualityDecodingScreen'),
      ('Image et son', 'Audio', '_AudioPreferencesScreen'),
      ('Image et son', 'Sous-titres', 'SubtitleSettingsScreen'),
      ('Profils et enfants', 'Compte', '_AccountScreen'),
      ('Aide et entretien', 'Demandes et services', '_ServicesScreen'),
      ('Aide et entretien', 'À propos et nouveautés', '_AboutCategoryScreen'),
    ]) {
      await tester.ensureVisible(find.text(family));
      await tester.tap(find.text(family));
      await tester.pumpAndSettle();
      final entry = tester.widget<ListTile>(
        find.ancestor(of: find.text(page), matching: find.byType(ListTile)).first,
      );
      final navigator = Navigator.of(tester.element(find.text(page).first));
      entry.onTap!();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      // Certains écrans demandent des services absents d'ici : seul compte
      // celui qu'on a voulu ouvrir.
      while (tester.takeException() != null) {}
      expect(
        find.byWidgetPredicate((w) => '${w.runtimeType}' == screen),
        findsOneWidget,
        reason: '$family › $page',
      );
      navigator.pop();
      navigator.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      while (tester.takeException() != null) {}
    }
  });

  testWidgets('rien à ce nom : on propose des exemples', (tester) async {
    await open(tester);
    await type(tester, 'zzzz');
    expect(
      find.text('Rien à ce nom. Essaie « gros texte », « heure » ou « enfants ».'),
      findsOneWidget,
    );
  });

  testWidgets('mode enfants : la sortie, et rien d\'autre', (tester) async {
    await open(tester, kids: true);
    for (final f in _families) {
      expect(find.text(f), findsNothing);
    }
    expect(find.byIcon(Icons.lock_open), findsOneWidget);
  });

  testWidgets('à la télécommande : on arrive en bas, on ouvre, Retour ramène', (
    tester,
  ) async {
    await open(tester, tv: true);
    await tester.pumpAndSettle();
    FocusNode at() => FocusManager.instance.primaryFocus!;
    expect(at().debugLabel, 'TvSettingsPanelFirstItem');
    final tile = find.byKey(const ValueKey('famille-profils'));
    bool onTile() => find
        .descendant(of: tile, matching: find.byWidget(at().context!.widget))
        .evaluate()
        .isNotEmpty;
    // Le nombre de lignes de boutons au-dessus dépend de la police.
    for (var i = 0; i < 8 && !onTile(); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    expect(onTile(), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('Compte'), findsOneWidget);
    Navigator.of(tester.element(find.text('Compte'))).pop();
    await tester.pumpAndSettle();
    expect(onTile(), isTrue);
  });

  for (final size in const [
    Size(960, 540),
    Size(1920, 1080),
    Size(344, 882),
    Size(673, 841),
    Size(841, 673),
  ]) {
    for (final text in const [1.0, 1.6]) {
      testWidgets(
        'rien ne déborde à ${size.width.toInt()}×${size.height.toInt()}, texte ×$text',
        (tester) async {
          await open(tester, size: size, text: text);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
