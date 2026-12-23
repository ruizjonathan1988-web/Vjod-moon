import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/auth/repositories/session_repository.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/models/home_row.dart';
import 'package:moonfin/data/repositories/multi_server_repository.dart';
import 'package:moonfin/data/repositories/seerr_repository.dart';
import 'package:moonfin/data/services/home_row_cache_store.dart';
import 'package:moonfin/data/services/plugin_sync_service.dart';
import 'package:moonfin/data/services/row_data_source.dart';
import 'package:moonfin/data/services/seerr/seerr_api_models.dart';
import 'package:moonfin/data/viewmodels/media_bar_view_model.dart';
import 'package:moonfin/preference/home_section_config.dart';
import 'package:moonfin/preference/preference_constants.dart';
import 'package:moonfin/preference/seerr_preferences.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/screens/home/home_view_model.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Session extends Fake implements SessionRepository {
  @override
  String? get activeUserId => 'user';
}

class _Client extends Mock implements MediaServerClient {}

class _DataSource extends Mock implements RowDataSource {}

class _MediaBar extends Mock implements MediaBarViewModel {}

class _MultiServer extends Mock implements MultiServerRepository {}

class _PluginSync extends Mock implements PluginSyncService {}

/// Ce que Seerr répond : rien du tout tant qu'il est [down].
class _Seerr extends Fake implements SeerrRepository {
  bool down = false;

  @override
  bool isAvailable = true;

  @override
  Future<void> ensureInitialized({bool force = false}) async {}

  Future<T> _answer<T>(T value) =>
      down ? Future.error(TimeoutException('Seerr')) : Future.value(value);

  @override
  Future<SeerrUser> getCurrentUser() => _answer(const SeerrUser(id: 1));

  @override
  Future<SeerrRequestListResponse> getRequests({
    String? filter,
    String? sort,
    int? requestedBy,
    int limit = 50,
    int offset = 0,
  }) => _answer(const SeerrRequestListResponse());

  @override
  Future<SeerrDiscoverPage> getWatchlist({int page = 1}) =>
      _answer(const SeerrDiscoverPage());
}

/// L'Accueil gardé de la dernière fois, avec les trois rangées de Seerr dont
/// « vide » veut dire vide.
class _Cache extends Fake implements HomeRowCacheStore {
  @override
  Future<List<HomeRow>?> read(String cacheKey) async => [
    for (final id in _seerrRows)
      HomeRow(
        id: id,
        title: id,
        rowType: HomeRowType.pluginDynamic,
        items: [AggregatedItem(id: '1', serverId: 'seerr', rawData: {'Name': id})],
      ),
  ];

  @override
  Future<void> write(String cacheKey, List<HomeRow> rows) async {}
}

const _seerrRows = [
  HomeViewModel.myRequestsRowId,
  'seerr_recent_requests',
  'seerr_watchlist',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Seerr seerr;
  late HomeViewModel vm;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = PreferenceStore();
    await store.init();
    final prefs = UserPreferences(store);
    await prefs.setHomeSectionsConfig([
      for (final cfg in HomeSectionConfig.defaults())
        cfg.copyWith(
          enabled:
              cfg.type == HomeSectionType.seerrMyRequests ||
              cfg.type == HomeSectionType.seerrRecentRequests ||
              cfg.type == HomeSectionType.seerrWatchlist,
        ),
    ]);
    await prefs.set(UserPreferences.enableMultiServerLibraries, false);
    await prefs.set(
      UserPreferences.lastExternalRowsRefreshTime,
      DateTime.now().millisecondsSinceEpoch,
    );
    final seerrPrefs = SeerrPreferences(store, _Session());
    await seerrPrefs.setEnabled(true);

    final sync = _PluginSync();
    when(() => sync.seerrAvailable).thenReturn(true);
    when(() => sync.pluginAvailable).thenReturn(true);
    seerr = _Seerr();
    GetIt.instance
      ..registerSingleton<PluginSyncService>(sync)
      ..registerSingleton<SeerrPreferences>(seerrPrefs)
      ..registerLazySingletonAsync<SeerrRepository>(() async => seerr);

    final client = _Client();
    when(() => client.userId).thenReturn('user');
    when(() => client.baseUrl).thenReturn('http://server');
    final mediaBar = _MediaBar();
    when(() => mediaBar.load(force: any(named: 'force')))
        .thenAnswer((_) async {});
    vm = HomeViewModel(
      dataSource: _DataSource(),
      prefs: prefs,
      client: client,
      mediaBarViewModel: mediaBar,
      multiServerRepo: _MultiServer(),
      cacheStore: _Cache(),
    );
    addTearDown(vm.dispose);
  });

  tearDown(() => GetIt.instance.reset());

  List<String> shown() => [
    for (final row in vm.rows)
      if (row.items.isNotEmpty) row.id,
  ];

  test('les demandes et la liste d\'envies restent quand Seerr ne répond pas', () async {
    seerr.down = true;
    await vm.load();
    expect(shown(), unorderedEquals(_seerrRows));

    // Joignable, mais pas encore connecté : pareil.
    seerr
      ..down = false
      ..isAvailable = false;
    await vm.load(preserveExisting: true);
    expect(shown(), unorderedEquals(_seerrRows));
  });

  test('elles partent quand Seerr répond qu\'il n\'y a plus rien', () async {
    await vm.load();
    expect(shown(), isEmpty);
  });
}
