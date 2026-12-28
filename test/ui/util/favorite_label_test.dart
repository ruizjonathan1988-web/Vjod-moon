// Les favoris portent leur nom dans la langue de l'appli : « Films (1) » et
// « Favoris · Films », plus « Movies: 1 » ni « Favorite Movies ».
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/preference_constants.dart';
import 'package:moonfin/ui/util/favorite_label.dart';

void main() {
  final fr = lookupAppLocalizations(const Locale('fr'));

  test('chaque sorte de favoris a son nom français', () {
    expect([for (final t in FavoriteTypeFilter.values) favoriteTypeLabel(t, fr)], [
      'Tout',
      'Films',
      'Séries',
      'Épisodes',
      'Personnes',
      'Vidéoclips',
      'Albums',
      'Artistes',
      'Chansons',
      'Collections',
    ]);
    expect(favoriteRowLabel(FavoriteTypeFilter.movie, fr), 'Favoris · Films');
  });

  test('aucun écran n’affiche le nom anglais', () {
    for (final f in Directory('lib/ui').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      final text = f.readAsStringSync();
      expect(text, isNot(contains("'Favorite \${")), reason: f.path);
    }
    expect(
      File('lib/ui/screens/browse/favorites_screen.dart').readAsStringSync(),
      isNot(contains('type.displayName')),
    );
  });
}
