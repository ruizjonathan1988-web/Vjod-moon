import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/auth/repositories/session_repository.dart';
import 'package:moonfin/data/models/media_bar_slide_item.dart';
import 'package:moonfin/data/models/media_bar_state.dart';
import 'package:moonfin/data/repositories/mdblist_repository.dart';
import 'package:moonfin/data/repositories/media_bar_repository.dart';
import 'package:moonfin/data/repositories/seerr_repository.dart';
import 'package:moonfin/data/services/tonight/tonight_models.dart';
import 'package:moonfin/data/services/tonight/tonight_service.dart';
import 'package:moonfin/data/viewmodels/media_bar_view_model.dart';
import 'package:moonfin/preference/seerr_preferences.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Session extends Fake implements SessionRepository {
  @override
  String? get activeUserId => null;
}

/// Un serveur vide : tout ce qu'on lui demande échoue, et rien ne se propose.
class _Client extends Fake implements MediaServerClient {
  @override
  String get baseUrl => 'http://maison';

  @override
  String? get userId => 'enfant';
}

class _Seerr extends Fake implements SeerrRepository {
  int asked = 0;

  @override
  bool get isAvailable => true;

  @override
  Future<void> ensureInitialized({bool force = false}) async => asked++;
}

class _Banner extends Mock implements MediaBarRepository {}

class _Ratings extends Mock implements MdbListRepository {}

/// Seerr ne dit pas l'âge des titres qu'il propose : en mode enfant, rien de
/// ce qui vient de lui ne doit paraître.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late UserPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = PreferenceStore();
    await store.init();
    prefs = UserPreferences(store);
    GetIt.instance
      ..registerSingleton<UserPreferences>(prefs)
      ..registerSingleton<SeerrPreferences>(SeerrPreferences(store, _Session()))
      ..registerSingleton<MediaServerClient>(_Client());
  });

  tearDown(() async {
    TonightService.instance.reset();
    await GetIt.instance.reset();
  });

  test('« Ce soir ? » et la Une ne demandent rien à Seerr', () async {
    final seerr = _Seerr();
    GetIt.instance.registerLazySingletonAsync<SeerrRepository>(
      () async => seerr,
    );
    final evening = TonightAnswers(
      company: TonightCompany.alone,
      time: TonightTime.evening,
      mood: TonightMood.laugh,
      at: DateTime.now(),
    );

    await prefs.set(UserPreferences.kidsModeEnabled, true);
    await TonightService.instance.load(evening);
    // Le titre « pas encore là » du bandeau passe par ici.
    await TonightService.instance.load(evening, requestableOnly: true);
    expect(seerr.asked, 0);

    await prefs.set(UserPreferences.kidsModeEnabled, false);
    await TonightService.instance.load(evening);
    expect(seerr.asked, greaterThan(0));
  });

  test('allumer le mode enfant retire aussitôt ce que la Une montrait', () async {
    MediaBarState slides(String id) => MediaBarReady([
      MediaBarSlideItem(itemId: id, serverId: 'serveur', title: id),
    ]);
    final fresh = Completer<MediaBarState>();
    var asked = 0;
    final banner = _Banner();
    when(() => banner.loadItems()).thenAnswer(
      (_) => asked++ == 0 ? Future.value(slides('adulte')) : fresh.future,
    );
    final vm = MediaBarViewModel(banner, _Ratings(), prefs, _Client());
    addTearDown(vm.dispose);
    await vm.load();
    expect(vm.items.single.itemId, 'adulte');

    await prefs.set(UserPreferences.kidsModeEnabled, true);
    expect(vm.items, isEmpty);

    fresh.complete(slides('enfant'));
    await pumpEventQueue();
    expect(vm.items.single.itemId, 'enfant');
  });

  test('une panne au même moment ne ramène pas la Une des adultes', () async {
    var asked = 0;
    final banner = _Banner();
    when(() => banner.loadItems()).thenAnswer(
      (_) async => asked++ == 0
          ? const MediaBarReady([
              MediaBarSlideItem(
                itemId: 'adulte',
                serverId: 'serveur',
                title: 'adulte',
              ),
            ])
          : const MediaBarError('coupure'),
    );
    final vm = MediaBarViewModel(banner, _Ratings(), prefs, _Client());
    addTearDown(vm.dispose);
    await vm.load();
    expect(vm.items.single.itemId, 'adulte');

    await prefs.set(UserPreferences.kidsModeEnabled, true);
    await pumpEventQueue();
    expect(asked, 2);
    expect(vm.items, isEmpty);
  });
}
