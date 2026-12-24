import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/data/services/row_data_source.dart';
import 'package:server_core/server_core.dart';

class _Client extends Mock implements MediaServerClient {}

class _ItemsApi extends Mock implements ItemsApi {}

void main() {
  test('les titres attendus sont cherchés quatre à la fois, pas tous ensemble', () async {
    final itemsApi = _ItemsApi();
    var running = 0;
    var peak = 0;
    when(
      () => itemsApi.getItems(
        anyProviderIdEquals: any(named: 'anyProviderIdEquals'),
        includeItemTypes: any(named: 'includeItemTypes'),
        recursive: any(named: 'recursive'),
        limit: any(named: 'limit'),
        fields: any(named: 'fields'),
        enableTotalRecordCount: any(named: 'enableTotalRecordCount'),
      ),
    ).thenAnswer((call) async {
      running++;
      peak = math.max(peak, running);
      await Future<void>.delayed(Duration.zero);
      running--;
      final asked = call.namedArguments[#anyProviderIdEquals] as String;
      final id = asked.split('.').last;
      // La médiathèque n'a que les numéros pairs.
      return {
        'Items': [
          if (int.parse(id).isEven)
            {'Id': 'film-$id', 'Name': 'Film $id', 'Type': 'Movie', 'ProviderIds': {'Tmdb': id}},
        ],
      };
    });
    final client = _Client();
    when(() => client.itemsApi).thenReturn(itemsApi);

    final found = await RowDataSource(client).loadLibraryTmdbKeys('srv1', [
      for (var id = 1; id <= 30; id++) (mediaType: 'movie', tmdbId: id),
    ]);

    expect(found, {for (var id = 2; id <= 30; id += 2) 'movie:$id'});
    expect(peak, 4);
  });
}
