// Parcourir : la liste montrée est celle du dernier choix, une lettre rare
// finit par se trouver, et une collection d'Explorer obéit à « Trier et
// filtrer ».
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/repositories/seerr_repository.dart';
import 'package:moonfin/data/services/seerr/seerr_api_models.dart';
import 'package:moonfin/data/services/vjod/vjod_collection_service.dart';
import 'package:moonfin/data/services/vjod/vjod_collections.dart';
import 'package:moonfin/data/viewmodels/seerr_browse_view_model.dart';

class _Seerr extends Fake implements SeerrRepository {
  final asked = <Map<Symbol, dynamic>>[];
  late FutureOr<SeerrDiscoverPage> Function(int page) answer;

  @override
  Future<void> ensureInitialized({bool force = false}) async {}

  @override
  Future<SeerrUser> getCurrentUser() async => const SeerrUser(id: 1);

  @override
  dynamic noSuchMethod(Invocation call) {
    switch (call.memberName) {
      case #getRequests:
        return Future.value(const SeerrRequestListResponse(results: []));
      case #keywordId:
        return Future<int?>.value(9);
      case #discoverMovies || #discoverTv:
        asked.add(call.namedArguments);
        final page = call.namedArguments[#page] as int? ?? 1;
        return Future<SeerrDiscoverPage>.sync(() => answer(page));
    }
    return super.noSuchMethod(call);
  }
}

SeerrDiscoverPage _page(
  int page,
  List<String> titles, {
  int of = 1,
  List<int> genres = const [],
}) => SeerrDiscoverPage(
  page: page,
  totalPages: of,
  results: [
    for (final (i, title) in titles.indexed)
      SeerrDiscoverItem(id: page * 100 + i, title: title, genreIds: genres),
  ],
);

void main() {
  late _Seerr seerr;

  setUp(() {
    VjodCollectionService.clearCache();
    seerr = _Seerr()..answer = (page) => _page(page, ['Dune']);
  });

  SeerrBrowseViewModel open({VjodCollection? collection}) {
    final vm = SeerrBrowseViewModel(
      seerr,
      mediaType: collection?.query.mediaType ?? 'movie',
      filterType: collection == null ? null : vjodFilterType,
      filterId: collection?.id,
    );
    addTearDown(vm.dispose);
    return vm;
  }

  List<String> titles(SeerrBrowseViewModel vm) => [
    for (final item in vm.state.items) item.displayTitle,
  ];

  Future<void> settle(SeerrBrowseViewModel vm) async {
    for (var i = 0; i < 200 && (vm.state.isLoading || i < 5); i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  group('collection d’Explorer', () {
    test('le tri choisi est demandé à Seerr', () async {
      final collection = vjodCollections.firstWhere(
        (c) =>
            c.query.mediaType == 'movie' &&
            c.query.sortBy == 'popularity.desc' &&
            !c.readyOnly,
      );
      final vm = open(collection: collection);
      await vm.load();
      expect(seerr.asked.last[#sortBy], 'popularity.desc');
      final before = seerr.asked.length;

      vm.setSortBy(
        vm.sortOptions.firstWhere((o) => o.value == 'vote_average.desc'),
      );
      await settle(vm);
      expect(seerr.asked.length, greaterThan(before));
      expect(
        seerr.asked.skip(before).map((a) => a[#sortBy]),
        everyElement('vote_average.desc'),
      );
      // La collection reste elle-même.
      expect(seerr.asked.last[#studio], collection.query.studio);
    });

    test('un genre s’ajoute à ceux de la collection', () async {
      final collection = vjodCollections.firstWhere(
        (c) => c.query.genre == '18,10749',
      );
      final vm = open(collection: collection);
      vm.toggleGenre(35);
      await settle(vm);
      expect(seerr.asked.first[#genre], '18,10749,35');
    });

    test('« un de ces genres » et un genre choisi : les deux comptent', () async {
      final collection = vjodCollections.firstWhere(
        (c) => c.query.genre == '28|12' && !c.readyOnly,
      );
      seerr.answer = (page) => SeerrDiscoverPage(
        page: page,
        totalPages: 1,
        results: const [
          SeerrDiscoverItem(id: 1, title: 'Aventure drôle', genreIds: [12, 35]),
          SeerrDiscoverItem(id: 2, title: 'Drôle tout court', genreIds: [35]),
        ],
      );
      final vm = open(collection: collection);
      vm.toggleGenre(35);
      await settle(vm);
      expect(seerr.asked.first[#genre], '35');
      expect(titles(vm), ['Aventure drôle']);
    });

    test('le nombre de votes choisi n’est pas contourné par la suite', () async {
      final collection = vjodCollections.firstWhere(
        (c) => (c.query.voteCountGte ?? 0) > 5 && !c.readyOnly,
      );
      final vm = open(collection: collection);
      vm.setMinVotes(SeerrMinVotes.fiveHundred);
      await settle(vm);
      expect(seerr.asked, isNotEmpty);
      expect(seerr.asked.map((a) => a[#voteCountGte]), everyElement(500));
    });

    test('une autre langue que la sienne : rien, et pas une autre liste', () async {
      final collection = vjodCollections.firstWhere(
        (c) => c.query.language == 'ko',
      );
      final vm = open(collection: collection);
      vm.setLanguage('fr');
      await settle(vm);
      expect(seerr.asked, isEmpty);
      expect(vm.state.items, isEmpty);
      expect(vm.state.error, isNull);
    });
  });

  test('« Q » puis « Tout » : la réponse à « Q » n’écrase pas la liste', () async {
    final answers = <Completer<SeerrDiscoverPage>>[];
    seerr.answer = (page) {
      final answer = Completer<SeerrDiscoverPage>();
      answers.add(answer);
      return answer.future;
    };
    final vm = open();
    vm.setLetterFilter('Q');
    await Future<void>.delayed(Duration.zero);
    vm.setLetterFilter('');
    await Future<void>.delayed(Duration.zero);
    expect(answers, hasLength(2));

    answers[1].complete(_page(1, ['Dune', 'Coco']));
    await Future<void>.delayed(Duration.zero);
    expect(titles(vm), ['Dune', 'Coco']);

    answers[0].complete(_page(1, ['Quasimodo']));
    await Future<void>.delayed(Duration.zero);
    expect(titles(vm), ['Dune', 'Coco']);
    expect(vm.state.isLoading, isFalse);
  });

  test('une lettre rare est cherchée au-delà de la sixième page', () async {
    seerr.answer = (page) =>
        _page(page, [page == 7 ? 'Quasimodo' : 'Dune'], of: 7);
    final vm = open();
    vm.setLetterFilter('Q');
    await settle(vm);
    expect(titles(vm), ['Quasimodo']);
  });

  test('une lettre introuvable ne fait pas lire tout le catalogue', () async {
    seerr.answer = (page) => _page(page, ['Dune'], of: 500);
    final vm = open();
    vm.setLetterFilter('Q');
    await settle(vm);
    expect(seerr.asked, hasLength(30));
    // La suite reste à demander, et une panne y est dite.
    expect(vm.state.canLoadMore, isTrue);
    seerr.answer = (_) => throw StateError('coupure');
    await vm.loadMore();
    expect(vm.state.error, isNotNull);
  });

  test('« Élite » est à la lettre E, pas à #', () async {
    seerr.answer = (page) => _page(page, ['Élite', '1917']);
    final vm = open();
    vm.setLetterFilter('E');
    await settle(vm);
    expect(titles(vm), ['Élite']);
    vm.setLetterFilter('#');
    await settle(vm);
    expect(titles(vm), ['1917']);
  });
}
