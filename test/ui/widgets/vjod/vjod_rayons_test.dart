import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/vjod/vjod_collections.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/ui/screens/vjod/explorer_screen.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_rayon_tile.dart';
import 'package:moonfin/util/vjod_rayon_art.dart';

void main() {
  group('les dessins', () {
    test('chaque rayon sans logo a le sien, et le fichier est là', () {
      for (final c in vjodCollections) {
        if (c.family == VjodFamily.platforms || c.family == VjodFamily.studios) continue;
        final art = vjodCollectionArt(c.id);
        expect(art, isNotNull, reason: 'pas de dessin pour ${c.id}');
        expect(File(art!).existsSync(), isTrue, reason: '$art manque');
      }
      expect(File(vjodAllGenresArt).existsSync(), isTrue);
    });

    test('un genre trouve son dessin en français comme en anglais', () {
      for (final nom in const [
        'Action', 'Adventure', 'Animation', 'Comedy', 'Drama', 'Romance', 'Crime',
        'Thriller', 'Science Fiction', 'Fantasy', 'Horror', 'Mystery', 'Documentary',
        'History', 'War', 'Western', 'Family', 'Music', 'Comédie', 'Policier',
      ]) {
        final art = vjodGenreArt(nom);
        expect(art, isNotNull, reason: 'pas de dessin pour $nom');
        expect(File(art!).existsSync(), isTrue, reason: '$art manque');
      }
      expect(vjodGenreArt('Téléréalité'), isNull);
    });

    test('aucun dessin livré ne sert à rien', () {
      final servis = {
        vjodAllGenresArt,
        for (final c in vjodCollections) ?vjodCollectionArt(c.id),
        for (final g in const [
          'Action', 'Aventure', 'Animation', 'Comédie', 'Romance', 'Fantastique', 'Mystère',
          'Documentaire', 'Histoire', 'Guerre', 'Western', 'Musique', 'Science', 'Voyage',
        ])
          ?vjodGenreArt(g),
      };
      final livres = {
        for (final f in Directory('assets/explorer').listSync()) f.path.replaceAll(r'\', '/'),
      };
      expect(livres.difference(servis), isEmpty);
    });
  });

  test('le rayon du moment suit la saison, puis change chaque jour', () {
    expect(vjodRayonDuMoment(DateTime(2026, 12, 24)).id, 'christmas');
    expect(vjodRayonDuMoment(DateTime(2026, 10, 31)).id, 'halloween');
    final semaine = {
      for (var j = 1; j <= 7; j++) vjodRayonDuMoment(DateTime(2027, 3, j)).id,
    };
    expect(semaine.length, greaterThan(4));
    expect(vjodRayonDuMoment(DateTime(2027, 3, 2, 8)).id, vjodRayonDuMoment(DateTime(2027, 3, 2, 23)).id);
  });

  Future<void> pose(WidgetTester tester, Widget tuile) => tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: Align(alignment: Alignment.topLeft, child: tuile)),
    ),
  );

  testWidgets('un nom très long ne déborde pas, et la tuile garde sa taille', (tester) async {
    await pose(
      tester,
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
        child: VjodRayonTile(
          width: 160,
          height: 96,
          scale: 0.9,
          title: 'Le meilleur du cinéma français des origines à nos jours',
          subtitle: 'Le rayon du moment',
          art: vjodAllGenresArt,
          onTap: () {},
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    // L'anneau de sélection est compris dedans : la rangée ne le coupe pas.
    expect(tester.getSize(find.byType(VjodRayonTile)), const Size(160, 96));
  });

  testWidgets('OK ouvre le rayon, et son nom est annoncé', (tester) async {
    final poignee = tester.ensureSemantics();
    var ouvert = 0;
    await pose(
      tester,
      VjodRayonTile(width: 240, height: 140, scale: 1, title: 'Zombies', autofocus: true, onTap: () => ouvert++),
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    expect(ouvert, 1);
    await tester.tap(find.byType(VjodRayonTile));
    expect(ouvert, 2);
    expect(find.bySemanticsLabel('Zombies'), findsOneWidget);
    poignee.dispose();
  });
}
