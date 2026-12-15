import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/util/vjod_genres.dart';

void main() {
  test('les genres anglais passent en français', () {
    expect(vjodGenre('Adventure'), 'Aventure');
    expect(vjodGenre(' Science Fiction '), 'Science-fiction');
    expect(vjodGenre('Action & Adventure'), 'Action et aventure');
  });

  test('un genre déjà français ou inconnu reste tel quel', () {
    expect(vjodGenre('Comédie'), 'Comédie');
    expect(vjodGenre('Nanar'), 'Nanar');
  });

  test('pas de doublon une fois traduits', () {
    expect(vjodGenres(['Sci-Fi', 'Science Fiction', 'Drama', 'Drame']), ['Science-fiction', 'Drame']);
  });

  test('la fiche montre les genres en français, les données gardent l’original', () {
    const item = AggregatedItem(id: '1', serverId: 's', rawData: {'Genres': ['Adventure', 'Comedy']});
    expect(item.displayGenres, ['Aventure', 'Comédie']);
    expect(item.genres, ['Adventure', 'Comedy']);
  });
}
