import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/genre_fr.dart';

void main() {
  test('les genres anglais passent en français', () {
    expect(genreFr('Comedy'), 'Comédie');
    expect(genreFr('Science Fiction'), 'Science-fiction');
    expect(genreFr('Science-Fiction'), 'Science-fiction');
    expect(genreFr('Drame'), 'Drame');
    expect(genreFr('драма'), 'драма');
  });

  test('les doublons ne font plus qu’un genre', () {
    final merged = mergeGenresFr([
      {'Id': 'a', 'Name': 'Comedy', 'MovieCount': 3},
      {'Id': 'b', 'Name': 'Drame'},
      {'Id': 'c', 'Name': 'Comédie', 'MovieCount': 2, 'SeriesCount': 1},
    ]);
    expect(merged.map((g) => g['Name']), ['Comédie', 'Drame']);
    expect(merged.first['Id'], 'a|c');
    expect(merged.first['MovieCount'], 5);
    expect(merged.first['SeriesCount'], 1);
    expect(genreIdList(merged.first['Id'] as String), ['a', 'c']);
    expect(genreIdList('x'), ['x']);
  });
}
