// La feuille d'une série : chaque choix qui ne demande qu'une saison le dit.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/ui/widgets/seerr/seerr_for_you_sheet.dart';

import '../bottom_nav/bottom_nav_fakes.dart';

void main() {
  setUp(setUpBottomNav);
  tearDown(tearDownBottomNav);

  Future<void> open(WidgetTester tester, String type) async {
    usePhoneView(tester);
    late BuildContext page;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('fr'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) {
              page = context;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    unawaited(
      showSeerrForYouSheet(
        context: page,
        item: AggregatedItem(
          id: '5',
          serverId: 'seerr',
          rawData: {'Name': 'Titre', 'SeerrMediaType': type},
        ),
        because: null,
        openDetails: () {},
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('série : « Demander la saison 1 en russe »', (tester) async {
    await open(tester, 'tv');
    expect(find.text('Demander la saison 1 en russe'), findsOneWidget);
    expect(find.text('Demander en russe'), findsNothing);
  });

  testWidgets('film : « Demander en russe »', (tester) async {
    await open(tester, 'movie');
    expect(find.text('Demander en russe'), findsOneWidget);
  });
}
