// Changer le tri ou un filtre pendant qu'une page arrive : la liste montrée
// est toujours celle du dernier choix, et la page gardée sur l'appareil aussi.
import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/data/repositories/mdblist_repository.dart';
import 'package:moonfin/data/services/vjod/vjod_snapshots.dart';
import 'package:moonfin/data/viewmodels/library_browse_view_model.dart';
import 'package:moonfin/preference/preference_constants.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Un serveur dont chaque réponse attend qu'on la laisse partir.
class _FakeItemsApi implements ItemsApi {
  final asked = <({String sort, int start, List<String>? genres, Completer<Map<String, dynamic>> answer})>[];

  /// La fiche de la bibliothèque ne répond pas.
  bool libraryDown = false;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final named = invocation.namedArguments;
    if (invocation.memberName == #getItem) {
      if (libraryDown) {
        return Future<Map<String, dynamic>>.error(DioException(
          requestOptions: RequestOptions(path: '/Items/films'),
          type: DioExceptionType.connectionTimeout,
        ));
      }
      return Future<Map<String, dynamic>>.value({'Name': 'Films', 'CollectionType': 'movies'});
    }
    if (invocation.memberName == #getItems) {
      final answer = Completer<Map<String, dynamic>>();
      asked.add((
        sort: named[#sortBy] as String,
        start: named[#startIndex] as int? ?? 0,
        genres: named[#genres] as List<String>?,
        answer: answer,
      ));
      return answer.future;
    }
    return super.noSuchMethod(invocation);
  }

  void reply(int index, List<String> ids, {int? total}) => asked[index].answer.complete({
    'TotalRecordCount': total ?? ids.length,
    'Items': [
      for (final id in ids) {'Id': id, 'Name': id, 'Type': 'Movie'},
    ],
  });
}

class _FakeClient implements MediaServerClient {
  _FakeClient(this.itemsApi);

  @override
  final ItemsApi itemsApi;

  @override
  String get baseUrl => 'http://server';

  @override
  String? get userId => 'user';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeMdbListRepository implements MdbListRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _FakeItemsApi api;
  late PreferenceStore store;
  late Directory saved;

  LibraryBrowseViewModel open() {
    final vm = LibraryBrowseViewModel(
      libraryId: 'films',
      client: _FakeClient(api),
      prefs: UserPreferences(store),
      mdbListRepository: _FakeMdbListRepository(),
    );
    addTearDown(vm.dispose);
    return vm;
  }

  /// Laisse passer ce qui est en route (réglages, fichiers) jusqu'à [count]
  /// demandes de liste.
  Future<void> asked(int count) async {
    for (var i = 0; i < 100 && api.asked.length < count; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(api.asked, hasLength(count));
  }

  List<String> ids(LibraryBrowseViewModel vm) => [for (final i in vm.items) i.id];

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    store = PreferenceStore();
    await store.init();
    api = _FakeItemsApi();
    saved = Directory.systemTemp.createTempSync('vjod_lists');
    VjodSnapshots.directoryForTests = saved;
  });

  tearDown(() async {
    VjodSnapshots.directoryForTests = null;
    // La page est gardée sans qu'on l'attende : son écriture peut encore être
    // en cours et empêcher d'effacer le dossier.
    for (var tries = 0; ; tries++) {
      try {
        saved.deleteSync(recursive: true);
        break;
      } on FileSystemException {
        if (tries == 100) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }
  });

  test('la réponse de l’ancien tri arrive en dernier : elle est laissée', () async {
    final vm = open();
    final first = vm.load();
    await asked(1);
    final second = vm.setSortBy(LibrarySortBy.dateAdded);
    await asked(2);
    expect(api.asked[1].sort, isNot(api.asked[0].sort));

    api.reply(1, ['neuf', 'vieux']);
    await second;
    expect(ids(vm), ['neuf', 'vieux']);
    api.reply(0, ['a', 'b', 'c']);
    await first;
    expect(ids(vm), ['neuf', 'vieux']);
    expect(vm.totalCount, 2);
  });

  test('la réponse de l’ancien tri arrive en premier : rien ne manque', () async {
    final vm = open();
    final first = vm.load();
    await asked(1);
    final second = vm.setSortBy(LibrarySortBy.dateAdded);
    await asked(2);

    api.reply(0, ['a', 'b']);
    await first;
    expect(vm.items, isEmpty);
    expect(vm.state, LibraryBrowseState.loading);
    api.reply(1, ['b', 'a']);
    await second;
    expect(ids(vm), ['b', 'a']);
  });

  test('une erreur de l’ancien tri ne remplace pas la liste', () async {
    final vm = open();
    final first = vm.load();
    await asked(1);
    final second = vm.setSortBy(LibrarySortBy.dateAdded);
    await asked(2);
    api.reply(1, ['neuf']);
    await second;
    api.asked[0].answer.completeError(const SocketException('coupure'));
    await first;
    expect(vm.state, LibraryBrowseState.ready);
    expect(ids(vm), ['neuf']);
  });

  test('la suite de l’ancienne liste ne s’ajoute pas à la nouvelle', () async {
    final vm = open();
    final first = vm.load();
    await asked(1);
    api.reply(0, ['a', 'b'], total: 4);
    await first;
    final more = vm.loadMore();
    await asked(2);
    final second = vm.setSortBy(LibrarySortBy.dateAdded);
    await asked(3);
    api.reply(2, ['d', 'c'], total: 4);
    await second;
    api.reply(1, ['c', 'd'], total: 4);
    await more;
    expect(ids(vm), ['d', 'c']);
    expect(vm.hasMore, isTrue);
  });

  test('la page gardée est celle du bon tri', () async {
    final vm = open();
    final first = vm.load();
    await asked(1);
    // Le tri vient d'être choisi, la réponse du précédent arrive aussitôt.
    final second = vm.setSortBy(LibrarySortBy.dateAdded);
    api.reply(0, ['a', 'b']);
    await first;
    await asked(2);
    expect(vm.items, isEmpty, reason: 'rien de gardé pour ce tri');
    api.reply(1, ['neuf']);
    await second;
  });

  test('la page gardée tient compte du genre choisi', () async {
    final vm = open();
    final first = vm.load();
    await asked(1);
    api.reply(0, ['a', 'b']);
    await first;
    final filtered = vm.toggleGenreFilter('Drame');
    await asked(2);
    expect(vm.items, isEmpty);
    api.reply(1, ['a']);
    await filtered;
    final cleared = vm.toggleGenreFilter('Drame');
    await asked(3);
    expect(ids(vm), ['a', 'b'], reason: 'la page entière, gardée avant le filtre');
    api.reply(2, ['a', 'b']);
    await cleared;
  });

  test('descendre pendant que la page fraîche arrive ne vide pas la liste', () async {
    var vm = open();
    var load = vm.load();
    await asked(1);
    api.reply(0, ['a', 'b'], total: 4);
    await load;

    vm = open();
    load = vm.load();
    await asked(2);
    expect(ids(vm), ['a', 'b'], reason: 'la page gardée');
    await vm.loadMore();
    expect(api.asked, hasLength(2));
    api.reply(1, ['a', 'b'], total: 4);
    await load;
    expect(ids(vm), ['a', 'b']);
  });

  group('serveur en panne, page gardée affichée', () {
    Future<LibraryBrowseViewModel> reopenedWhileDown() async {
      var vm = open();
      var load = vm.load();
      await asked(1);
      api.reply(0, ['a', 'b'], total: 4);
      await load;
      expect(vm.showingOldList, isFalse);

      vm = open();
      load = vm.load();
      await asked(2);
      expect(ids(vm), ['a', 'b']);
      expect(vm.showingOldList, isFalse, reason: 'le serveur peut encore répondre');
      api.asked[1].answer.completeError(DioException(
        requestOptions: RequestOptions(path: '/Items'),
        type: DioExceptionType.connectionError,
      ));
      await load;
      return vm;
    }

    test('la liste reste, et on sait qu’elle est ancienne', () async {
      final vm = await reopenedWhileDown();
      expect(vm.state, LibraryBrowseState.ready);
      expect(ids(vm), ['a', 'b']);
      expect(vm.showingOldList, isTrue);
      expect(vm.isNetworkError, isTrue);
    });

    test('nouvel essai : dit ancienne jusqu’à la réponse, puis plus', () async {
      final vm = await reopenedWhileDown();
      final again = vm.load();
      await asked(3);
      expect(vm.showingOldList, isTrue);
      expect(vm.loadingFirstPage, isTrue);
      api.reply(2, ['neuf', 'a', 'b']);
      await again;
      expect(vm.showingOldList, isFalse);
      expect(ids(vm), ['neuf', 'a', 'b']);
    });

    test('nouvel essai avec une recherche ou une lettre : la liste reste', () async {
      final vm = await reopenedWhileDown();
      var count = 2;
      for (final choose in [() => vm.setSearchQuery('a'), () => vm.setLetterFilter('B')]) {
        choose();
        final again = vm.retry();
        await asked(++count);
        expect(vm.state, LibraryBrowseState.ready);
        api.asked.last.answer.completeError(const SocketException('coupure'));
        await again;
        expect(vm.state, LibraryBrowseState.ready);
        expect(vm.totalCount, 4);
        expect(vm.showingOldList, isTrue);
      }
      vm.setSearchQuery('');
      expect(ids(vm), ['a', 'b']);
    });

    test('la bibliothèque elle-même ne répond pas : dit sans attendre la liste', () async {
      final vm = open();
      final first = vm.load();
      await asked(1);
      api.reply(0, ['a', 'b']);
      await first;

      api.libraryDown = true;
      final later = open();
      final load = later.load();
      await asked(2);
      expect(ids(later), ['a', 'b']);
      expect(later.showingOldList, isTrue);
      api.reply(1, ['neuf']);
      await load;
      expect(later.showingOldList, isFalse);
    });

    test('en descendant, la page fraîche arrive : plus rien à dire', () async {
      final vm = await reopenedWhileDown();
      final more = vm.loadMore();
      await asked(3);
      expect(api.asked[2].start, 0);
      api.reply(2, ['neuf', 'a']);
      await more;
      expect(ids(vm), ['neuf', 'a']);
      expect(vm.showingOldList, isFalse);
    });

    test('rien de gardé pour ce tri : c’est la page d’erreur', () async {
      final vm = await reopenedWhileDown();
      final sorted = vm.setSortBy(LibrarySortBy.dateAdded);
      await asked(3);
      expect(vm.showingOldList, isFalse);
      api.asked[2].answer.completeError(const SocketException('coupure'));
      await sorted;
      expect(vm.state, LibraryBrowseState.error);
      expect(vm.showingOldList, isFalse);
    });
  });
}
