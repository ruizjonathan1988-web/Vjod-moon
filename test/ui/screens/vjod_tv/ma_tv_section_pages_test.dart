// Les pages ouvertes depuis la télé gardent la couleur de leur onglet.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moonfin/data/services/vjod/ma_tv.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/ui/screens/vjod_tv/ma_tv_guide.dart';
import 'package:moonfin/ui/screens/vjod_tv/ma_tv_recordings_screen.dart';
import 'package:moonfin/ui/screens/vjod_tv/ma_tv_replay_screen.dart';
import 'package:moonfin/ui/screens/vjod_tv/ma_tv_search_screen.dart';
import 'package:moonfin/ui/screens/vjod_tv/ma_tv_sports_screen.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_section.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../widgets/bottom_nav/bottom_nav_fakes.dart';

void main() {
  final chans = [MaTvChannel(id: 'c1', number: 1, name: 'Chaîne 1')];

  setUp(() async {
    await setUpBottomNav();
    ThemeRegistry.setActiveById(ThemeRegistry.vjodId);
  });
  tearDown(tearDownBottomNav);

  Future<void> show(WidgetTester tester, Widget page, void Function() check) => http.runWithClient(() async {
    tester.view
      ..physicalSize = const Size(960, 540)
      ..devicePixelRatio = 1
      ..padding = const FakeViewPadding(top: 40);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('fr'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: page,
    ));
    await tester.pump(const Duration(milliseconds: 300));
    check();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  }, () => MockClient((_) async => http.Response('', 500)));

  for (final (name, page, section) in [
    ('Grille', MaTvGuideScreen(channels: chans, startIndex: 0), VjodSection.direct),
    ('Mes émissions', const MaTvReplayMineScreen(), VjodSection.direct),
    ('Enregistrements', const MaTvRecordingsScreen(), VjodSection.direct),
    ('Chercher une chaîne', const MaTvSearchScreen(), VjodSection.direct),
    ('Sports', const MaTvSportsScreen(), VjodSection.sport),
  ]) {
    testWidgets('$name : la couleur part du haut de l’écran', (tester) => show(tester, page, () {
      final glow = find.byType(VjodSectionGlow);
      expect(tester.widget<VjodSectionGlow>(glow).section, section);
      final image = tester.getRect(find.descendant(of: glow, matching: find.byType(Image)));
      expect(image.topLeft, Offset.zero);
      expect(image.width, 960);
    }));
  }

  testWidgets('la Grille ouverte sur une chaîne qui joue laisse voir l’image', (tester) => show(
    tester,
    MaTvGuideScreen(channels: chans, startIndex: 0, overPicture: true),
    () => expect(find.byType(VjodSectionGlow), findsNothing),
  ));
}
