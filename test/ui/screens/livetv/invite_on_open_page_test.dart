// Une invitation reçue quand « Listes IPTV » est déjà ouverte.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/vjod/catalog_invite.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/ui/navigation/app_router.dart';
import 'package:moonfin/ui/screens/livetv/vjod_tv_launch_screen.dart';

import '../../widgets/bottom_nav/bottom_nav_fakes.dart';

void main() {
  setUp(setUpBottomNav);
  tearDown(tearDownBottomNav);

  final received = ValueNotifier<String?>(null);

  Future<void> wait(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(WidgetTester tester) async {
    received.value = null;
    usePhoneView(tester, size: const Size(1000, 1000));
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: appRouter.routerDelegate.navigatorKey,
        // L'appli enveloppe ses pages de la même façon : ses messages passent
        // au-dessus de tout.
        builder: (_, child) =>
            Overlay(initialEntries: [OverlayEntry(builder: (_) => child!)]),
        locale: const Locale('fr'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ValueListenableBuilder<String?>(
          valueListenable: received,
          builder: (_, invite, _) => VjodTvLaunchScreen(catalogInvite: invite),
        ),
      ),
    );
    await wait(tester);
  }

  testWidgets('elle est proposée', (tester) async {
    await open(tester);
    expect(find.text('Catalogue de la seedbox'), findsNothing);
    received.value = buildCatalogInvite('https://exemple.test/catalog.json');
    await wait(tester);
    expect(find.text('Catalogue de la seedbox'), findsOneWidget);
  });

  testWidgets('illisible, c’est dit', (tester) async {
    await open(tester);
    received.value = 'n’importe quoi';
    await wait(tester);
    expect(find.text('VJOD ne reconnaît pas ce lien.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });
}
