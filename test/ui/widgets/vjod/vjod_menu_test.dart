import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_section.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_widgets.dart';
import 'package:moonfin_design/moonfin_design.dart';

const _tabs = [
  ('Accueil', VjodSection.accueil),
  ('Films', VjodSection.films),
  ('Séries', VjodSection.series),
  ('Direct', VjodSection.direct),
  ('Jeux', VjodSection.jeux),
  ('Sport', VjodSection.sport),
  ('Explorer', VjodSection.explorer),
  ('En route', VjodSection.route),
];

List<VjodNavItem> _items(VjodSection open, {void Function(String)? onTap}) => [
  for (final (label, section) in _tabs)
    VjodNavItem(
      label: label,
      section: section,
      selected: section == open,
      trailing: section == VjodSection.route,
      icon: Icons.shopping_cart_outlined,
      badge: section == VjodSection.route ? 2 : null,
      onTap: () => onTap?.call(label),
    ),
];

void main() {
  setUp(() => ThemeRegistry.setActiveById(ThemeRegistry.vjodId));
  tearDown(() => ThemeRegistry.setActiveById(ThemeRegistry.moonfinId));

  Future<void> pose(WidgetTester tester, Widget child, double width) async {
    tester.view.physicalSize = Size(width, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('fr'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Align(alignment: Alignment.topCenter, child: child),
        ),
      ),
    );
  }

  Widget bar(List<VjodNavItem> tabs, {List<VjodNavItem> hidden = const []}) =>
      VjodNavBar(
        tabs: tabs,
        hiddenTabs: hidden,
        onSearch: () {},
        onAvatar: () {},
        avatarInitial: 'A',
        searchHint: 'Chercher',
      );

  test('la lumière de chaque rubrique est livrée avec l’appli', () {
    for (final section in VjodSection.values) {
      expect(File(section.halo).existsSync(), isTrue, reason: section.halo);
    }
    expect(File('assets/images/vjod_logo.webp').existsSync(), isTrue);
  });

  testWidgets('seul l’onglet ouvert est allumé, à la couleur de sa rubrique', (tester) async {
    for (final (_, section) in _tabs) {
      await pose(tester, bar(_items(section)), 1280);
      expect(tester.takeException(), isNull);
      final light = tester.widget<VjodNavLight>(find.byType(VjodNavLight));
      expect(light.color, section.color);
    }
  });

  testWidgets('« En route » reste en vue quand les onglets ne tiennent plus', (tester) async {
    final opened = <String>[];
    await pose(
      tester,
      bar(_items(VjodSection.accueil, onTap: opened.add)),
      760,
    );
    expect(tester.takeException(), isNull);
    final enRoute = tester.getRect(find.text('En route'));
    expect(enRoute.right, lessThan(760));
    await tester.tap(find.text('En route'));
    expect(opened, ['En route']);
  });

  testWidgets('le nombre d’« En route » est écrit, dans sa couleur', (tester) async {
    await pose(tester, bar(_items(VjodSection.films)), 1280);
    expect(
      tester.widget<Text>(find.text('2')).style!.color,
      VjodSection.route.color,
    );
  });

  testWidgets('la barre du bas marque l’onglet ouvert et compte « En route »', (tester) async {
    await pose(
      tester,
      VjodBottomBar(tabs: _items(VjodSection.films).sublist(3)),
      344,
    );
    expect(tester.takeException(), isNull);
    expect(find.text('2'), findsOneWidget);
  });
}
