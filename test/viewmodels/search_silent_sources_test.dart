// Une source en panne ou en retard ne fait pas dire « Aucun résultat ».
import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/data/repositories/search_repository.dart';
import 'package:moonfin/data/repositories/seerr_repository.dart';
import 'package:moonfin/data/services/seerr/seerr_api_models.dart';
import 'package:moonfin/data/viewmodels/search_view_model.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Le serveur ne trouve rien, ou ne répond pas ([down], [peopleDown]).
class _Items extends Fake implements ItemsApi {
  bool down = false;
  bool peopleDown = false;
  Duration delay = Duration.zero;

  @override
  Future<Map<String, dynamic>> getPersons({
    required String searchTerm,
    int? limit,
    String? fields,
    String? enableImageTypes,
  }) async {
    if (peopleDown) throw StateError('coupure');
    return {'Items': <Object>[]};
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => _search();

  Future<Map<String, dynamic>> _search() async {
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    if (down) throw StateError('coupure');
    return {'Items': <Object>[]};
  }
}

class _Client extends Fake implements MediaServerClient {
  _Client(this.itemsApi);

  @override
  final ItemsApi itemsApi;

  @override
  GamesApi? get gamesApi => null;
}

/// Répond ce que dit [answer] à chaque recherche.
class _Seerr extends Fake implements SeerrRepository {
  _Seerr(this.answer);

  Future<List<String>> Function(String query) answer;
  final asked = <String>[];

  @override
  bool get isAvailable => true;

  @override
  Future<void> ensureInitialized({bool force = false}) async {}

  @override
  Future<SeerrDiscoverPage> search(
    String query, {
    String? mediaType,
    int limit = 20,
    int offset = 0,
  }) async {
    asked.add(query);
    final titles = await answer(query);
    return SeerrDiscoverPage(
      results: [
        for (final (i, title) in titles.indexed)
          SeerrDiscoverItem(id: i + 1, mediaType: 'movie', title: title),
      ],
    );
  }
}

void main() {
  late _Items items;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    GetIt.instance.registerSingleton<UserPreferences>(UserPreferences(store));
    items = _Items();
  });

  tearDown(() => GetIt.instance.reset());

  SearchViewModel model({String? library}) {
    final client = _Client(items);
    return SearchViewModel(
      SearchRepository(client),
      client,
      scopedParentId: library,
    )..serverChannelsRedundant = () async => true;
  }

  Future<List<String>> later(Duration delay, [List<String>? titles]) =>
      Future.delayed(
        delay,
        () => titles ?? (throw StateError('coupure')),
      );

  test('une source encore attendue n’est pas « rien trouvé »', () {
    fakeAsync((async) {
      final seerr = _Seerr((_) => later(const Duration(seconds: 3), ['Dune']));
      final vm = model()..connectSeerr = () async => seerr;

      vm.searchImmediate('dune');
      async.elapse(const Duration(seconds: 1));
      expect(vm.state, SearchState.ready);
      expect(vm.waiting, isTrue);
      expect(vm.failedSources, isEmpty);

      async.elapse(const Duration(seconds: 3));
      expect(vm.waiting, isFalse);
      expect(vm.failedSources, isEmpty);
      expect(vm.seerrResults.single.title, 'Dune');
      vm.dispose();
    });
  });

  test('le serveur en panne : son erreur attend la réponse des autres', () {
    fakeAsync((async) {
      items.down = true;
      final seerr = _Seerr((_) => later(const Duration(seconds: 3)));
      final vm = model()..connectSeerr = () async => seerr;

      vm.searchImmediate('dune');
      async.elapse(const Duration(seconds: 1));
      expect(vm.waiting, isTrue);
      expect(vm.state, SearchState.ready);

      async.elapse(const Duration(seconds: 3));
      expect(vm.state, SearchState.error);
      expect(
        vm.failedSources,
        containsAll([SearchSource.server, SearchSource.seerr]),
      );
      vm.dispose();
    });
  });

  test('Seerr absent : aucune attente, aucun reproche', () {
    fakeAsync((async) {
      final vm = model()..connectSeerr = () async => null;
      vm.searchImmediate('dune');
      async.elapse(const Duration(seconds: 1));
      expect(vm.state, SearchState.ready);
      expect(vm.waiting, isFalse);
      expect(vm.failedSources, isEmpty);
      vm.dispose();
    });
  });

  test('Seerr pas encore branché à l’ouverture l’est à la recherche suivante', () {
    fakeAsync((async) {
      final seerr = _Seerr((_) async => ['Dune']);
      var up = false;
      final vm = model()
        ..connectSeerr = () async =>
            up ? seerr : throw StateError('pas encore');
      vm.warmUpSeerr();
      vm.searchImmediate('dune');
      async.elapse(const Duration(seconds: 1));
      expect(vm.failedSources, {SearchSource.seerr});

      up = true;
      vm.searchImmediate('dune');
      async.elapse(const Duration(seconds: 1));
      expect(vm.failedSources, isEmpty);
      expect(vm.seerrResults.single.title, 'Dune');
      vm.dispose();
    });
  });

  test('une lettre tapée puis effacée n’efface pas la panne', () {
    fakeAsync((async) {
      items.delay = const Duration(milliseconds: 100);
      final seerr = _Seerr((_) async => throw StateError('coupure'));
      final vm = model()..connectSeerr = () async => seerr;

      vm.searchImmediate('dune');
      // Seerr a déjà échoué, le serveur cherche encore.
      async.elapse(const Duration(milliseconds: 10));
      vm.searchDebounced('dunes');
      vm.searchDebounced('dune');
      for (var i = 0; i < 20; i++) {
        async.elapse(const Duration(milliseconds: 50));
        if (vm.state == SearchState.ready) {
          expect(vm.failedSources, {SearchSource.seerr});
        }
      }
      expect(vm.state, SearchState.ready);
      vm.dispose();
    });
  });

  test('la recherche des acteurs en panne se dit aussi', () {
    fakeAsync((async) {
      items.peopleDown = true;
      final vm = model();
      vm.searchImmediate('hanks');
      async.elapse(const Duration(seconds: 1));
      expect(vm.state, SearchState.ready);
      expect(vm.failedSources, {SearchSource.people});
      vm.dispose();
    });
  });

  test('dans une bibliothèque, Seerr n’est ni demandé ni attendu', () {
    fakeAsync((async) {
      final seerr = _Seerr((_) => later(const Duration(minutes: 1)));
      final vm = model(library: 'livres')..connectSeerr = () async => seerr;
      vm.warmUpSeerr();
      vm.searchImmediate('dune');
      async.elapse(const Duration(seconds: 1));
      expect(vm.state, SearchState.ready);
      expect(vm.waiting, isFalse);
      expect(vm.failedSources, isEmpty);
      expect(seerr.asked, isEmpty);
      vm.dispose();
    });
  });

  test('l’écran fermé pendant l’attente : plus rien ne bouge', () {
    fakeAsync((async) {
      final seerr = _Seerr((_) => later(const Duration(seconds: 30), ['Dune']));
      final vm = model()..connectSeerr = () async => seerr;
      vm.searchImmediate('dune');
      async.elapse(const Duration(seconds: 1));
      vm.dispose();
      async.elapse(const Duration(seconds: 40));
      expect(vm.seerrResults, isEmpty);
      expect(async.pendingTimers, isEmpty);
    });
  });
}
