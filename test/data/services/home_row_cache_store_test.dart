import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/models/home_row.dart';
import 'package:moonfin/data/services/home_row_cache_store.dart';
import 'package:moonfin/data/services/kept_text.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.supportPath);

  final String supportPath;

  @override
  Future<String?> getApplicationSupportPath() async => supportPath;
}

HomeRow _row(String id, HomeRowType type) => HomeRow(
  id: id,
  title: id,
  rowType: type,
  items: [
    AggregatedItem(
      id: '$id-item',
      serverId: 'server',
      rawData: {'Name': id, 'Type': 'Program'},
    ),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory support;
  late HomeRowCacheStore store;

  setUp(() {
    support = Directory.systemTemp.createTempSync('moonfin_home_rows');
    PathProviderPlatform.instance = _FakePathProvider(support.path);
    store = HomeRowCacheStore();
  });

  tearDown(() {
    if (support.existsSync()) support.deleteSync(recursive: true);
  });

  test('navigateur : déconnecté, un Accueil encore en route ne garde plus rien', () async {
    KeptText.inBrowser = true;
    addTearDown(() {
      KeptText.inBrowser = false;
      KeptText.signedIn();
    });
    await KeptText.signedOut();
    await store.write('key', [_row('resume', HomeRowType.resume)]);
    expect(await store.read('key'), isNull);

    KeptText.signedIn();
    await store.write('key', [_row('resume', HomeRowType.resume)]);
    expect(await store.read('key'), hasLength(1));
  });

  test('appli : se déconnecter ne change rien à ce qui est gardé', () async {
    await KeptText.signedOut();
    await store.write('key', [_row('resume', HomeRowType.resume)]);
    expect(await store.read('key'), hasLength(1));
  });

  test('does not persist the time-bound On Now row', () async {
    await store.write('key', [
      _row('liveTvOnNow', HomeRowType.liveTvOnNow),
      _row('resume', HomeRowType.resume),
    ]);

    final rows = await store.read('key');

    expect(rows?.map((r) => r.rowType), [HomeRowType.resume]);
  });

  test('la télé du moment garde sa place sans ses programmes, le match d’hier s’en va', () async {
    await store.write('key', [
      _row('resume', HomeRowType.resume),
      _row('vjod_sport_live', HomeRowType.pluginDynamic),
      _row('vjod_tv_now', HomeRowType.pluginDynamic),
      _row('top10_movies', HomeRowType.pluginDynamic),
    ]);

    final rows = await store.read('key');

    expect(rows?.map((r) => r.id), ['resume', 'vjod_tv_now', 'top10_movies']);
    final place = rows![1];
    expect(place.items, isEmpty);
    expect(place.isLoading, isTrue);
    expect(place.hasMore, isFalse);
  });

  test('la place reste gardée si l’Accueil s’enregistre avant la réponse', () async {
    await store.write('key', [
      _row('resume', HomeRowType.resume),
      const HomeRow(
        id: 'vjod_tv_now',
        title: 'En ce moment à la télé',
        rowType: HomeRowType.pluginDynamic,
        isLoading: true,
      ),
    ]);

    final rows = await store.read('key');

    expect(rows?.map((r) => r.id), ['resume', 'vjod_tv_now']);
  });

  test('une rangée que sa source ne remplit plus vieillit, même regravée à chaque ouverture', () async {
    HomeRow since(Duration age) => _row(
      'demandes-${age.inDays}',
      HomeRowType.pluginDynamic,
    ).copyWith(fetchedAt: DateTime.now().subtract(age));

    await store.write('key', [
      _row('resume', HomeRowType.resume),
      since(const Duration(days: 1)),
      since(const Duration(days: 4)),
    ]);
    final rows = await store.read('key');
    expect(rows?.map((r) => r.id), ['resume', 'demandes-1']);

    // La relire puis l'enregistrer ne la rajeunit pas.
    await store.write('key', rows!);
    final again = await store.read('key');
    expect(
      DateTime.now().difference(again!.last.fetchedAt!).inHours,
      greaterThanOrEqualTo(24),
    );
  });

  // The home saves once its sections load and again when the resume row
  // refreshes behind them, and the bigger first save takes longer to encode.
  test('a newer save lands after an older one still encoding', () async {
    final older = store.write('key', [
      for (var i = 0; i < 400; i++) _row('latest$i', HomeRowType.latestMedia),
      _row('stale', HomeRowType.resume),
    ]);
    final newer = store.write('key', [_row('fresh', HomeRowType.resume)]);
    await Future.wait([older, newer]);

    final rows = await store.read('key');

    expect(rows?.map((r) => r.id), ['fresh']);
  });

  test('a home that loaded empty drops its saved rows', () async {
    await store.write('key', [_row('resume', HomeRowType.resume)]);

    await store.write('key', const []);

    expect(await store.read('key'), isNull);
  });

  test('an empty home leaves rows saved under another key alone', () async {
    await store.write('online', [_row('resume', HomeRowType.resume)]);

    await store.write('offline', const []);

    expect((await store.read('online'))?.map((r) => r.id), ['resume']);
  });

  test('rows an older build saved are not painted', () async {
    File('${support.path}/home_rows_cache.json').writeAsStringSync(
      jsonEncode({
        'key': 'key',
        'savedAt': DateTime.now().millisecondsSinceEpoch,
        'rows': [
          {
            'id': 'top10',
            'title': 'Top 10',
            'rowType': 'pluginDynamic',
            'totalCount': 1,
            'items': [
              {'id': '1', 'serverId': 'seerr', 'rawData': {'Name': 'x'}},
            ],
          },
        ],
      }),
    );

    expect(await store.read('key'), isNull);
  });
}
