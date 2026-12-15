import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/screens/seerr/bientot_screen.dart';

void main() {
  group('Bientôt : les filtres', () {
    test('Tout montre films, séries et sport', () {
      expect(bientotShows(filter: 0, isTv: false, isSport: false), isTrue);
      expect(bientotShows(filter: 0, isTv: true, isSport: false), isTrue);
      expect(bientotShows(filter: 0, isTv: false, isSport: true), isTrue);
    });
    test('Films ne montre ni séries ni sport', () {
      expect(bientotShows(filter: 1, isTv: false, isSport: false), isTrue);
      expect(bientotShows(filter: 1, isTv: true, isSport: false), isFalse);
      expect(bientotShows(filter: 1, isTv: false, isSport: true), isFalse);
    });
    test('Séries ne montre que les séries', () {
      expect(bientotShows(filter: 2, isTv: true, isSport: false), isTrue);
      expect(bientotShows(filter: 2, isTv: false, isSport: false), isFalse);
      expect(bientotShows(filter: 2, isTv: false, isSport: true), isFalse);
    });
    test('Sport ne montre que le sport', () {
      expect(bientotShows(filter: 3, isTv: false, isSport: true), isTrue);
      expect(bientotShows(filter: 3, isTv: false, isSport: false), isFalse);
      expect(bientotShows(filter: 3, isTv: true, isSport: false), isFalse);
    });
  });
}
