import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/auth/repositories/session_repository.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/models/home_row.dart';
import 'package:moonfin/data/repositories/multi_server_repository.dart';
import 'package:moonfin/data/services/home_row_cache_store.dart';
import 'package:moonfin/data/services/plugin_sync_service.dart';
import 'package:moonfin/data/services/row_data_source.dart';
import 'package:moonfin/data/services/vjod/ma_tv.dart';
import 'package:moonfin/data/models/media_bar_slide_item.dart';
import 'package:moonfin/data/viewmodels/media_bar_view_model.dart';
import 'package:moonfin/preference/home_section_config.dart';
import 'package:moonfin/preference/preference_constants.dart';
import 'package:moonfin/preference/seerr_preferences.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/screens/home/home_view_model.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Client extends Mock implements MediaServerClient {}

class _DataSource extends Mock implements RowDataSource {}

class _MediaBar extends Mock implements MediaBarViewModel {
  @override
  List<MediaBarSlideItem> get items => const [];
}

class _MultiServer extends Mock implements MultiServerRepository {}

class _PluginSync extends Mock implements PluginSyncService {}

class _Session extends Fake implements SessionRepository {
  @override
  String? get activeUserId => 'parent';
}

class _Cache extends Fake implements HomeRowCacheStore {
  _Cache(this.cached);

  final List<HomeRow>? cached;

  @override
  Future<List<HomeRow>?> read(String cacheKey) async => cached;

  @override
  Future<void> write(String cacheKey, List<HomeRow> rows) async {}
}

HomeRow populated(String id, HomeRowType type) => HomeRow(
  id: id,
  title: id,
  rowType: type,
  items: [
    AggregatedItem(id: '$id-item', serverId: 'server', rawData: {'Name': id}),
  ],
);

/// La place que la mémoire de l'Accueil garde à la télé.
const place = HomeRow(
  id: HomeViewModel.tvNowRowId,
  title: 'En ce moment à la télé',
  rowType: HomeRowType.pluginDynamic,
  isLoading: true,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late HttpServer maTv;
  late UserPreferences prefs;
  late _DataSource source;
  late Map<String, String> onNow;
  late List<String> asked;
  late bool down;

  setUp(() async {
    // Le test parle à une vraie petite « Ma TV », sur cette machine.
    HttpOverrides.global = null;
    maTv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    onNow = {'1': 'Le journal', '2': 'Un film'};
    asked = [];
    down = false;
    maTv.listen((request) {
      asked.add(request.uri.path);
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final body = switch (request.uri.path) {
        '/tv/api/chans' => {
          'chans': [
            for (final MapEntry(:key, :value) in onNow.entries)
              {
                'id': key,
                'num': int.parse(key),
                'name': 'Chaîne $key',
                'now': {'t': value, 's': now - 600, 'e': now + 3000},
              },
          ],
        },
        '/tv/api/cats' => {'cats': <Object>[]},
        '/tv/api/rec' => {'items': <Object>[]},
        _ => <String, Object>{},
      };
      request.response
        ..statusCode = down ? 500 : 200
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(body))
        ..close();
    });
    MaTvClient.forgetCache();

    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    prefs = UserPreferences(store);
    await prefs.setHomeSectionsConfig([
      for (final cfg in HomeSectionConfig.defaults())
        cfg.copyWith(
          enabled:
              cfg.type == HomeSectionType.resume ||
              cfg.type == HomeSectionType.nextUp,
        ),
    ]);
    await prefs.set(UserPreferences.mergeContinueWatchingNextUp, false);
    await prefs.set(UserPreferences.enableMultiServerLibraries, false);
    await prefs.set(
      UserPreferences.lastExternalRowsRefreshTime,
      DateTime.now().millisecondsSinceEpoch,
    );
    final seerrPrefs = SeerrPreferences(store, _Session());
    await seerrPrefs.setVjodTvSourcesJson(
      jsonEncode({'url': 'http://127.0.0.1:${maTv.port}', 'key': 'cle'}),
    );
    await seerrPrefs.setMaTvFavorites(['1', '2']);

    final pluginSync = _PluginSync();
    when(() => pluginSync.seerrAvailable).thenReturn(false);
    when(() => pluginSync.pluginAvailable).thenReturn(false);
    GetIt.instance.registerSingleton<PluginSyncService>(pluginSync);
    GetIt.instance.registerSingleton<SeerrPreferences>(seerrPrefs);

    source = _DataSource();
    when(() => source.loadResume('http://server'))
        .thenAnswer((_) async => populated('resume', HomeRowType.resume));
    when(() => source.loadNextUp('http://server'))
        .thenAnswer((_) async => populated('nextUp', HomeRowType.nextUp));
  });

  tearDown(() async {
    await GetIt.instance.reset();
    await maTv.close(force: true);
  });

  HomeViewModel model({List<HomeRow>? cached}) {
    final client = _Client();
    when(() => client.userId).thenReturn('user');
    when(() => client.baseUrl).thenReturn('http://server');
    final mediaBar = _MediaBar();
    when(() => mediaBar.load(force: any(named: 'force')))
        .thenAnswer((_) async {});
    final vm = HomeViewModel(
      dataSource: source,
      prefs: prefs,
      client: client,
      mediaBarViewModel: mediaBar,
      multiServerRepo: _MultiServer(),
      cacheStore: _Cache(cached),
    );
    addTearDown(vm.dispose);
    return vm;
  }

  List<String> ids(HomeViewModel vm) => [for (final row in vm.rows) row.id];

  /// Ce que la rangée « En ce moment à la télé » montre, ou null sans rangée.
  List<String>? tv(HomeViewModel vm) => vm.rows
      .where((row) => row.id == HomeViewModel.tvNowRowId)
      .map((row) => [for (final item in row.items) item.name])
      .firstOrNull;

  Future<void> until(HomeViewModel vm, bool Function() done) async {
    if (done()) return;
    final reached = Completer<void>();
    void check() {
      if (!reached.isCompleted && done()) reached.complete();
    }

    vm.addListener(check);
    await reached.future.timeout(const Duration(seconds: 10));
    vm.removeListener(check);
  }

  Future<HomeViewModel> withTvRow() async {
    final vm = model();
    await vm.load();
    await until(vm, () => tv(vm)?.isNotEmpty ?? false);
    return vm;
  }

  test('la place gardée se remplit de ce qui passe maintenant, sans bouger', () async {
    final vm = model(
      cached: [
        populated('resume', HomeRowType.resume),
        place,
        populated('nextUp', HomeRowType.nextUp),
      ],
    );
    final seen = <String>{};
    vm.addListener(() => seen.add(ids(vm).join(' ')));

    await vm.load();
    await until(vm, () => tv(vm)?.isNotEmpty ?? false);

    expect(tv(vm), ['Le journal', 'Un film']);
    expect(seen..remove(''), {'resume vjod_tv_now nextUp'});
  });

  test('« Reprendre » passe dans la bannière, et revient dans les rangées sans elle', () async {
    final vm = model();
    await vm.load();
    await until(vm, () => vm.rows.any((r) => r.id == 'nextUp' && r.items.isNotEmpty));
    List<String> shown() => [for (final r in vm.homeRows) r.id];
    expect(shown(), contains('resume'));
    expect(vm.bannerRow, isNull);

    var banner = true;
    vm.bannerTakesRow = () => banner;
    expect(vm.bannerRow?.id, 'resume');
    expect(shown(), isNot(contains('resume')), reason: 'jamais deux fois à l’écran');

    // « Ranger l'Accueil » la garde en tête : elle se masque, sans bouger.
    expect(vm.homeRowsForArranging.first.id, 'resume');
    await vm.moveHomeRow('resume', 1);
    await vm.moveHomeRow('nextUp', -1);
    expect(vm.homeRowsForArranging.first.id, 'resume');
    await vm.hideHomeRow('resume');
    expect(vm.bannerRow, isNull);
    expect(shown(), isNot(contains('resume')));
    await vm.showHomeRow('resume');

    // La bannière ne se charge pas : la rangée reprend sa place.
    banner = false;
    expect(shown(), contains('resume'));
  });

  test('sans réponse, la place gardée ne reste pas à attendre', () async {
    down = true;
    final vm = model(cached: [populated('resume', HomeRowType.resume), place]);

    await vm.load();
    await until(vm, () => tv(vm) == null);

    expect(ids(vm), isNot(contains(HomeViewModel.tvNowRowId)));
  });

  test('un moment sans réponse n’enlève pas la rangée', () async {
    final vm = await withTvRow();

    down = true;
    await vm.refreshLiveRows();

    expect(tv(vm), ['Le journal', 'Un film']);
  });

  test('la rangée s’en va quand Ma TV dit que rien ne passe', () async {
    final vm = await withTvRow();

    onNow = {};
    await vm.refreshLiveRows();

    expect(tv(vm), isNull);
  });

  test('sous la télécommande, les programmes changent mais pas les cartes', () async {
    final vm = await withTvRow();
    vm.rowInUse = () => HomeViewModel.tvNowRowId;

    onNow = {'1': 'La météo', '2': 'Un autre film'};
    await vm.refreshLiveRows();
    expect(tv(vm), ['La météo', 'Un autre film']);

    onNow = {'2': 'Un autre film', '3': 'Un match'};
    await vm.refreshLiveRows();
    expect(tv(vm), ['La météo', 'Un autre film']);

    onNow = {};
    await vm.refreshLiveRows();
    expect(tv(vm), ['La météo', 'Un autre film']);

    vm.rowInUse = () => 'resume';
    onNow = {'2': 'Un autre film', '3': 'Un match'};
    await vm.refreshLiveRows();
    expect(tv(vm), ['Un autre film', 'Un match']);
  });

  test('sous la télécommande, une chaîne partie ne fige pas les autres', () async {
    final vm = await withTvRow();
    vm.rowInUse = () => HomeViewModel.tvNowRowId;

    onNow = {'2': 'Le débat'};
    await vm.refreshLiveRows();
    expect(tv(vm), ['Le journal', 'Le débat']);
  });

  test('sans « Continuer », la rangée reste quand le module répond', () async {
    await prefs.setHomeSectionsConfig([
      for (final cfg in HomeSectionConfig.defaults())
        cfg.copyWith(enabled: cfg.type == HomeSectionType.nextUp),
    ]);
    final vm = await withTvRow();

    await vm.refresh(newSectionsOnly: true);
    expect(ids(vm), [HomeViewModel.tvNowRowId, 'nextUp']);
  });

  test('Ma TV muette au premier appel est redemandée au retour', () async {
    down = true;
    final vm = model();
    await vm.load();
    await vm.refreshLiveRows();
    expect(tv(vm), isNull);

    down = false;
    await vm.refreshLiveRows(olderThan: const Duration(minutes: 2));
    expect(tv(vm), ['Le journal', 'Un film']);
  });

  test('la place gardée se remplit même si la télécommande y est', () async {
    final vm = model(cached: [populated('resume', HomeRowType.resume), place]);
    vm.rowInUse = () => HomeViewModel.tvNowRowId;

    await vm.load();
    await until(vm, () => tv(vm)?.isNotEmpty ?? false);

    expect(tv(vm), ['Le journal', 'Un film']);
  });

  test('Ma TV n’est pas redemandée quand elle vient de répondre', () async {
    final vm = await withTvRow();
    asked.clear();

    await vm.refreshLiveRows(olderThan: const Duration(minutes: 2));
    expect(asked, isEmpty);

    await vm.refreshLiveRows();
    expect(asked, contains('/tv/api/chans'));
  });

  test('la rangée reste là pendant que « Continuer » se recharge', () async {
    final vm = await withTvRow();
    var gone = false;
    vm.addListener(() => gone = gone || tv(vm) == null);

    await vm.refresh(preserveExisting: true);
    await vm.refreshLiveRows();

    expect(gone, isFalse);
    expect(tv(vm), ['Le journal', 'Un film']);
  });
}
