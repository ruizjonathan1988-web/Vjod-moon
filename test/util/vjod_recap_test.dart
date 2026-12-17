import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/vjod_recap.dart';

void main() {
  group('VJOD 5.54 : Précédemment', () {
    final now = DateTime.utc(2026, 12, 17);
    Map<String, dynamic> ep(String id, int s, int e, {String? played}) => {
          'Id': id,
          'ParentIndexNumber': s,
          'IndexNumber': e,
          'Name': 'Épisode $e',
          'Overview': 'Résumé $e',
          'UserData': {if (played != null) 'LastPlayedDate': played},
        };

    test('série laissée depuis plus de trois semaines : le résumé de l’épisode d’avant', () {
      final r = previouslyRecap([ep('3', 1, 3), ep('1', 1, 1, played: '2026-10-01T20:00:00Z'), ep('2', 1, 2, played: '2026-10-02T20:00:00Z')], '3', now);
      expect(r?.label, 'S01E02 · Épisode 2');
      expect(r?.overview, 'Résumé 2');
    });

    test('rien si on a regardé récemment, ou si c’est le premier épisode', () {
      expect(previouslyRecap([ep('1', 1, 1, played: '2026-12-10T20:00:00Z'), ep('2', 1, 2)], '2', now), isNull);
      expect(previouslyRecap([ep('1', 1, 1), ep('2', 1, 2)], '1', now), isNull);
      expect(previouslyRecap([ep('1', 1, 1), ep('2', 1, 2)], '2', now), isNull);
    });
  });
}
