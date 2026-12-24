import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/auth/repositories/session_repository.dart';
import 'package:moonfin/data/repositories/seerr_repository.dart';
import 'package:moonfin/data/services/row_data_source.dart';
import 'package:moonfin/data/services/seerr/for_you_service.dart';
import 'package:moonfin/data/services/seerr/seerr_api_models.dart';
import 'package:moonfin/data/services/tonight/tonight_models.dart';
import 'package:moonfin/data/services/tonight/tonight_service.dart';
import 'package:moonfin/data/services/user_data_sync.dart';
import 'package:moonfin/preference/seerr_preferences.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Session extends Fake implements SessionRepository {
  @override
  String? get activeUserId => null;
}

/// Une médiathèque vide qui note chaque liste qu'on lui demande.
class _Items implements ItemsApi {
  final asked = <String>[];
  bool down = false;

  @override
  dynamic noSuchMethod(Invocation call) {
    asked.add('${call.memberName} ${call.namedArguments}');
    if (down) return Future<Map<String, dynamic>>.error(StateError('coupure'));
    return Future<Map<String, dynamic>>.delayed(
      Duration.zero,
      () => {'Items': <dynamic>[]},
    );
  }
}

class _Images extends Fake implements ImageApi {}

class _Client extends Fake implements MediaServerClient {
  _Client(this.itemsApi, {this.userId = 'parent'});

  @override
  final ItemsApi itemsApi;

  @override
  final String? userId;

  @override
  String get baseUrl => 'http://maison';

  @override
  ImageApi get imageApi => _Images();
}

class _Seerr extends Fake implements SeerrRepository {
  final asked = <String>[];

  @override
  bool get isAvailable => true;

  @override
  Future<void> ensureInitialized({bool force = false}) async {}

  @override
  dynamic noSuchMethod(Invocation call) {
    if (call.memberName != #discoverMovies && call.memberName != #discoverTv) {
      return super.noSuchMethod(call);
    }
    asked.add('${call.memberName} ${call.namedArguments}');
    return Future<SeerrDiscoverPage>.delayed(
      Duration.zero,
      () => const SeerrDiscoverPage(),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(RowDataSource.clearRecommendationCache);

  tearDown(() async {
    TonightService.instance.reset();
    ForYouService.instance.reset();
    RowDataSource.clearRecommendationCache();
    userDataSync.reset();
    await GetIt.instance.reset();
  });

  test('les deux tirages de la Une ne demandent chaque liste qu’une fois', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = PreferenceStore();
    await store.init();
    final items = _Items();
    final seerr = _Seerr();
    GetIt.instance
      ..registerSingleton<UserPreferences>(UserPreferences(store))
      ..registerSingleton<SeerrPreferences>(SeerrPreferences(store, _Session()))
      ..registerSingleton<MediaServerClient>(_Client(items))
      ..registerLazySingletonAsync<SeerrRepository>(() async => seerr);
    final evening = TonightAnswers(
      company: TonightCompany.alone,
      time: TonightTime.evening,
      mood: TonightMood.laugh,
      at: DateTime.now(),
    );

    await Future.wait([
      TonightService.instance.load(evening, requestableOnly: true),
      TonightService.instance.load(evening, libraryOnly: true),
    ]);

    expect(items.asked, isNotEmpty);
    expect(items.asked.toSet(), hasLength(items.asked.length));
    // Deux pages de films et une de séries.
    expect(seerr.asked, hasLength(3));
  });

  test('un serveur muet ne passe pas pour une envie qui ne donne rien', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = PreferenceStore();
    await store.init();
    final items = _Items()..down = true;
    GetIt.instance
      ..registerSingleton<UserPreferences>(UserPreferences(store))
      ..registerSingleton<SeerrPreferences>(SeerrPreferences(store, _Session()))
      ..registerSingleton<MediaServerClient>(_Client(items))
      ..registerLazySingletonAsync<SeerrRepository>(() async => _Seerr());
    final evening = TonightAnswers(
      company: TonightCompany.alone,
      time: TonightTime.evening,
      mood: TonightMood.laugh,
      at: DateTime.now(),
    );

    final silent = await TonightService.instance.load(evening);
    expect(silent.result.picks, isEmpty);
    expect(silent.serverSilent, isTrue);

    // Une médiathèque vide a répondu, elle.
    items.down = false;
    final empty = await TonightService.instance.load(evening);
    expect(empty.result.picks, isEmpty);
    expect(empty.serverSilent, isFalse);
  });

  group('ce que la personne a regardé', () {
    late _Items items;
    setUp(() => items = _Items());

    Future<int> read({String user = 'parent'}) async {
      final before = items.asked.length;
      await RowDataSource(_Client(items, userId: user)).loadTasteHistory('srv');
      return items.asked.length - before;
    }

    test('se lit une fois pour tous ceux qui le demandent', () async {
      expect(await read(), greaterThan(0));
      expect(await read(), 0);
    });

    test('se relit pour un autre profil', () async {
      await read();
      expect(await read(user: 'enfant'), greaterThan(0));
    });

    test('se relit dès qu’un titre est marqué vu ou aimé', () async {
      await read();
      userDataSync.publish('film', {'Played': true});
      expect(await read(), greaterThan(0));
      expect(await read(), 0);
    });

    test('se relit s’il manquait une liste', () async {
      items.down = true;
      await read();
      items.down = false;
      expect(await read(), greaterThan(0));
      expect(await read(), 0);
    });
  });
}
