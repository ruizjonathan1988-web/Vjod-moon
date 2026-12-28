// La fenêtre « VJOD 5.x est disponible » et « ce qui change » : quelle que
// soit la longueur des nouveautés, le texte défile et les boutons restent à
// l'écran et touchables (téléphone, Fold plié ou ouvert, box TV).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/data/services/app_update_service.dart';
import 'package:moonfin/data/services/update_install.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/widgets/app_update_dialog.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_whats_new.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Une nouveauté aussi longue que celles de la 5.29.
const _long =
    'Jeux : RomM devient une source de jeux. Bouton « RomM » en haut de la '
    'bibliothèque Jeux : adresse, identifiant et mot de passe une seule fois, '
    'puis la carte « RomM » montre tes consoles et tes jeux avec leurs '
    'jaquettes. Ils se lancent dans le lecteur intégré, et ta partie est '
    'gardée dans RomM pour la reprendre sur un autre appareil.';

final _update = DesktopUpdateInfo(
  version: '2026.12.12-1600',
  downloadUri: Uri.parse('https://example.invalid/moonfin-fold.apk'),
  releaseNotesUrl: 'https://example.invalid/notes',
  builtAt: DateTime(2026, 12, 12, 16),
  vjodVersion: '5.29',
  vjodChanges: List.filled(8, _long),
);

// Écrans : téléphone, Fold plié (haut et étroit), Fold ouvert, box TV.
const _screens = {
  'téléphone': Size(360, 640),
  'Fold plié': Size(344, 780),
  'Fold ouvert': Size(700, 760),
  'box TV': Size(960, 540),
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await GetIt.instance.reset();
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    GetIt.instance.registerSingleton<UserPreferences>(UserPreferences(store));
  });

  tearDown(() => GetIt.instance.reset());

  Future<void> open(
    WidgetTester tester,
    Size size,
    Future<void> Function(BuildContext) show,
  ) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('fr'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () => show(context),
              child: const Text('ouvrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('ouvrir'));
    await tester.pumpAndSettle();
  }

  void expectOnScreen(WidgetTester tester, Finder finder, Size size) {
    expect(finder.hitTestable(), findsOneWidget);
    final rect = tester.getRect(finder);
    expect(rect.top >= 0 && rect.bottom <= size.height, isTrue,
        reason: 'bouton hors de l’écran : $rect');
  }

  for (final entry in _screens.entries) {
    testWidgets('fenêtre de mise à jour, ${entry.key} : installer reste touchable',
        (tester) async {
      await open(tester, entry.value, (c) => showAppUpdateDialog(c, _update));

      // Aucun débordement (le texte passait par-dessus les boutons).
      expect(tester.takeException(), isNull);
      expect(find.byKey(appUpdateChangesKey), findsOneWidget);
      expectOnScreen(tester, find.byKey(appUpdateDownloadKey), entry.value);
      expectOnScreen(tester, find.text('Annuler'), entry.value);

      // Le texte défile jusqu'à la dernière nouveauté.
      await tester.drag(find.byKey(appUpdateChangesKey), const Offset(0, -3000));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expectOnScreen(tester, find.byKey(appUpdateDownloadKey), entry.value);

      await tester.tap(find.text('Annuler'));
      await tester.pumpAndSettle();
      expect(find.byKey(appUpdateDownloadKey), findsNothing);
    });
  }

  testWidgets('pendant le téléchargement, on peut toujours partir', (tester) async {
    final jobs = <UpdateJob>[];
    final ends = <Completer<void>>[];
    Future<void> show(BuildContext c) => showUpdateProgress(
      c,
      title: 'Mise à jour',
      failed: 'raté',
      work: (job) {
        jobs.add(job);
        final cut = Completer<void>();
        ends.add(cut);
        return cut.future; // le réseau ne répond plus
      },
    );
    const size = Size(960, 540);
    await open(tester, size, show);
    jobs.last.advance(0.41);
    await tester.pump();
    expect(find.text('41%'), findsOneWidget);
    expectOnScreen(tester, find.text('Plus tard'), size);
    // À la télécommande : OK suffit, sans chercher le bouton.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byKey(appUpdateLeaveKey), findsNothing);
    expect(jobs.last.closed, isTrue);
    expect(jobs.last.download.cancelled, isTrue);

    ends.last.completeError('connexion fermée');
    await tester.pump();

    // Et la touche Retour aussi.
    await tester.tap(find.text('ouvrir'));
    await tester.pumpAndSettle();
    expect(jobs, hasLength(2));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    ends.last.completeError('connexion fermée');
    await tester.pump();
    expect(find.byKey(appUpdateLeaveKey), findsNothing);
    expect(jobs.last.closed, isTrue);
  });

  testWidgets('un changement d’écran n’arrête pas la mise à jour, et son échec se voit', (tester) async {
    late UpdateJob job;
    final end = Completer<void>();
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, _) => TextButton(
            onPressed: () => showUpdateProgress(
              Navigator.of(context, rootNavigator: true).context,
              title: 'Mise à jour',
              failed: 'raté',
              work: (j) {
                job = j;
                return end.future;
              },
            ),
            child: const Text('ouvrir'),
          ),
        ),
        GoRoute(path: '/accueil', builder: (_, _) => const Text('Accueil')),
      ],
    );
    await tester.pumpWidget(MaterialApp.router(
      locale: const Locale('fr'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      routerConfig: router,
    ));
    await tester.tap(find.text('ouvrir'));
    await tester.pumpAndSettle();
    router.go('/accueil');
    await tester.pumpAndSettle();
    expect(find.byKey(appUpdateLeaveKey), findsNothing);
    expect(job.closed, isFalse);
    expect(job.download.cancelled, isFalse);
    // Relancer montre la même mise à jour, sans en commencer une deuxième.
    router.go('/');
    await tester.pumpAndSettle();
    final first = job;
    await tester.tap(find.text('ouvrir'));
    await tester.pumpAndSettle();
    expect(find.byKey(appUpdateLeaveKey), findsOneWidget);
    expect(job, same(first));
    router.go('/accueil');
    await tester.pumpAndSettle();
    end.completeError(const ApkInstallRefused(6, ''));
    await tester.pumpAndSettle();
    expect(find.textContaining('Plus assez de place'), findsOneWidget);
    await tester.tap(find.text('Fermer'));
    await tester.pumpAndSettle();
    // Le signalement à Ma TV part un peu plus tard.
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('un refus d’Android remplace « Installation lancée »', (tester) async {
    late UpdateJob job;
    await open(tester, const Size(360, 640), (c) => showUpdateProgress(
      c,
      title: 'Mise à jour',
      failed: 'raté',
      work: (j) async => job = j..say('Installation lancée'),
    ));
    expect(find.text('Installation lancée'), findsOneWidget);
    job.fail('Plus de place');
    await tester.pump();
    expect(find.text('Plus de place'), findsOneWidget);
    job.say('Installation lancée');
    await tester.pump();
    expect(find.text('Plus de place'), findsOneWidget, reason: 'le refus reste affiché');
    await tester.tap(find.text('Fermer'));
    await tester.pumpAndSettle();
    expect(find.byKey(appUpdateLeaveKey), findsNothing);
  });

  testWidgets('« ce qui change » après plusieurs versions : OK reste touchable',
      (tester) async {
    // Un appareil resté en 4.1 voit toutes les versions depuis.
    SharedPreferences.setMockInitialValues({'vjod_seen_version': '4.1'});
    const size = Size(344, 780);
    await open(tester, size, maybeShowVjodWhatsNew);

    expect(tester.takeException(), isNull);
    expect(find.byKey(vjodWhatsNewListKey), findsOneWidget);
    expectOnScreen(tester, find.byKey(vjodWhatsNewOkKey), size);

    await tester.tap(find.byKey(vjodWhatsNewOkKey));
    await tester.pumpAndSettle();
    expect(find.byKey(vjodWhatsNewOkKey), findsNothing);
  });

  testWidgets('« ce qui change » à la télécommande : bas va jusqu’à la fin, OK ferme',
      variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.macOS}),
      (tester) async {
    SharedPreferences.setMockInitialValues({'vjod_seen_version': '5.90'});
    const size = Size(960, 540);
    await open(tester, size, maybeShowVjodWhatsNew);
    final position = tester
        .state<ScrollableState>(
          find.descendant(
            of: find.byKey(vjodWhatsNewListKey),
            matching: find.byType(Scrollable),
          ),
        )
        .position;
    expect(position.maxScrollExtent, greaterThan(0));
    // Une seule barre, y compris sur ordinateur.
    expect(
      find.ancestor(
        of: find.byKey(vjodWhatsNewListKey),
        matching: find.byType(Scrollbar),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(vjodWhatsNewListKey),
        matching: find.byType(Scrollbar),
      ),
      findsNothing,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(position.pixels, greaterThan(0));
    // Pas plus d'un écran à la fois, sinon des lignes passent sans être vues.
    expect(position.pixels, lessThan(position.viewportDimension));

    for (var i = 0; i < 100 && position.extentAfter > 0; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    expect(position.extentAfter, 0);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(position.extentAfter, greaterThan(0));

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byKey(vjodWhatsNewOkKey), findsNothing);
  });

  for (final size in [const Size(1440, 900), const Size(360, 640)]) {
    testWidgets('ce qui change, ${size.width.round()} de large : une marge de chaque côté', (tester) async {
      await open(tester, size, maybeShowVjodWhatsNew);
      final panel = tester.getRect(
        find.ancestor(of: find.byKey(vjodWhatsNewListKey), matching: find.byType(ConstrainedBox)).last,
      );
      final list = tester.getRect(find.byKey(vjodWhatsNewListKey));
      final ok = tester.getRect(find.byKey(vjodWhatsNewOkKey));
      expect(list.left - panel.left, greaterThanOrEqualTo(24));
      expect(panel.right - list.right, greaterThanOrEqualTo(24));
      expect(panel.right - ok.right, greaterThanOrEqualTo(24));
    });
  }
}
