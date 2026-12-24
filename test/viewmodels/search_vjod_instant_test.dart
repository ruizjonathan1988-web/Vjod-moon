import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/data/repositories/search_repository.dart';
import 'package:moonfin/data/viewmodels/search_view_model.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockClient extends Mock implements MediaServerClient {}

class _MockItemsApi extends Mock implements ItemsApi {}

void main() {
  late _MockClient client;
  late _MockItemsApi itemsApi;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    GetIt.instance.registerSingleton<UserPreferences>(UserPreferences(store));
    client = _MockClient();
    itemsApi = _MockItemsApi();
    when(() => client.itemsApi).thenReturn(itemsApi);
    when(() => client.gamesApi).thenReturn(null);
  });

  tearDown(() => GetIt.instance.reset());

  void itemsFor(String term, List<(String, String)> items) {
    when(
      () => itemsApi.getItems(
        searchTerm: term,
        parentId: any(named: 'parentId'),
        includeItemTypes: any(named: 'includeItemTypes'),
        limit: any(named: 'limit'),
        recursive: any(named: 'recursive'),
        fields: any(named: 'fields'),
        studios: any(named: 'studios'),
      ),
    ).thenAnswer(
      (_) async => {
        'Items': [
          for (final (id, type) in items) {'Id': id, 'Type': type, 'Name': id},
        ],
      },
    );
  }

  Completer<Map<String, dynamic>> peopleFor(String term) {
    final people = Completer<Map<String, dynamic>>();
    when(
      () => itemsApi.getPersons(
        searchTerm: term,
        limit: any(named: 'limit'),
        fields: any(named: 'fields'),
        enableImageTypes: any(named: 'enableImageTypes'),
      ),
    ).thenAnswer((_) => people.future);
    return people;
  }

  test('VJOD 4.48 : une lettre de plus ne laisse aucun groupe vide (plantage « No element »)', () {
    fakeAsync((async) {
      itemsFor('ali', [('Alien', 'Movie'), ('Aladdin', 'Movie'), ('Alias', 'Series')]);
      itemsFor('alie', [('Alien', 'Movie')]);
      peopleFor('ali').complete({'Items': []});
      peopleFor('alie').complete({'Items': []});
      final vm = SearchViewModel(SearchRepository(client), client);

      vm.searchDebounced('ali');
      async.elapse(const Duration(milliseconds: 500));
      expect(vm.results, hasLength(2));
      vm.searchDebounced('alie');
      expect(vm.results.every((g) => g.items.isNotEmpty), isTrue, reason: 'la série « Alias » ne correspond plus');
      expect(vm.results, hasLength(1));
      async.elapse(const Duration(milliseconds: 500));
      vm.dispose();
    });
  });

  test('VJOD 4.47 : les résultats du serveur ne patientent pas plus de 0,4 s pour les autres sources', () {
    fakeAsync((async) {
      itemsFor('dune', [('Dune', 'Movie')]);
      final people = peopleFor('dune');
      final vm = SearchViewModel(SearchRepository(client), client);

      vm.searchImmediate('dune');
      async.elapse(const Duration(milliseconds: 450));
      expect(vm.state, SearchState.ready);
      expect(vm.results.expand((g) => g.items).map((i) => i.name), ['Dune']);

      people.complete({'Items': []});
      async.flushMicrotasks();
      vm.dispose();
    });
  });

  test('VJOD : une lettre de plus filtre aussitôt, une recherche déjà faite revient tout de suite', () {
    fakeAsync((async) {
      itemsFor('ali', [('Alien', 'Movie'), ('Aladdin', 'Movie')]);
      itemsFor('alie', [('Alien', 'Movie')]);
      peopleFor('ali').complete({'Items': []});
      peopleFor('alie').complete({'Items': []});
      final vm = SearchViewModel(SearchRepository(client), client);

      vm.searchDebounced('ali');
      async.elapse(const Duration(milliseconds: 300));
      expect(vm.state, SearchState.ready);
      expect(vm.results.expand((g) => g.items).map((i) => i.name), ['Alien', 'Aladdin']);

      // une lettre de plus : filtré sans attendre le serveur
      vm.searchDebounced('alie');
      expect(vm.results.expand((g) => g.items).map((i) => i.name), ['Alien']);
      async.elapse(const Duration(milliseconds: 300));
      expect(vm.state, SearchState.ready);

      // la lettre effacée : la recherche d'avant revient aussitôt
      vm.searchDebounced('ali');
      expect(vm.state, SearchState.ready);
      expect(vm.results.expand((g) => g.items).map((i) => i.name), ['Alien', 'Aladdin']);
      async.elapse(const Duration(seconds: 2));
      vm.dispose();
    });
  });

  test('un autre mot ne montre plus les résultats du mot d\'avant', () {
    fakeAsync((async) {
      itemsFor('ali', [('Alien', 'Movie'), ('Ali Baba', 'Movie')]);
      itemsFor('bob', [('Bob', 'Movie')]);
      peopleFor('ali').complete({'Items': []});
      peopleFor('bob').complete({'Items': []});
      final vm = SearchViewModel(SearchRepository(client), client);
      List<String> shown() => [
        for (final g in vm.results)
          for (final i in g.items) i.name,
      ];

      vm.searchDebounced('ali');
      async.elapse(const Duration(milliseconds: 300));
      expect(shown(), ['Alien', 'Ali Baba']);

      // des lettres effacées : tout ce qui est affiché convient encore
      vm.searchDebounced('al');
      expect(shown(), ['Alien', 'Ali Baba']);

      // un autre mot : seul reste ce qui lui répond
      vm.searchDebounced('baba');
      expect(vm.state, SearchState.loading);
      expect(shown(), ['Ali Baba']);
      vm.searchImmediate('bob');
      expect(vm.state, SearchState.loading);
      expect(shown(), isEmpty);

      async.elapse(const Duration(milliseconds: 500));
      expect(shown(), ['Bob']);
      vm.dispose();
    });
  });
}
