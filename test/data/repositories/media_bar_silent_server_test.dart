import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/data/models/media_bar_slide_item.dart';
import 'package:moonfin/data/models/media_bar_state.dart';
import 'package:moonfin/data/repositories/mdblist_repository.dart';
import 'package:moonfin/data/repositories/media_bar_repository.dart';
import 'package:moonfin/data/services/library_scope_service.dart';
import 'package:moonfin/data/viewmodels/media_bar_view_model.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Un serveur qui ne répond à rien.
class _Client extends Fake implements MediaServerClient {
  @override
  String get baseUrl => 'http://maison';

  @override
  String? get userId => 'moi';
}

class _Views extends Fake implements UserViewsApi {
  @override
  Future<Map<String, dynamic>> getUserViews({bool includeHidden = false}) async =>
      {
        'Items': [
          {'Id': 'films', 'Name': 'Films', 'CollectionType': 'movies'},
        ],
      };
}

/// Une médiathèque dont tous les films sont classés [rating].
class _Films implements ItemsApi {
  String rating = 'R';

  @override
  dynamic noSuchMethod(Invocation call) => Future<Map<String, dynamic>>.value({
    'TotalRecordCount': 1,
    'Items': [
      {
        'Id': 'film',
        'Name': 'Film',
        'Type': 'Movie',
        'OfficialRating': rating,
        'BackdropImageTags': ['fond'],
      },
    ],
  });
}

class _Images implements ImageApi {
  @override
  dynamic noSuchMethod(Invocation call) => 'http://maison/image';
}

/// Un serveur en bonne santé.
class _Healthy extends _Client {
  @override
  final UserViewsApi userViewsApi = _Views();

  @override
  final _Films itemsApi = _Films();

  @override
  final ImageApi imageApi = _Images();
}

class _Scope extends Fake implements LibraryScopeService {
  @override
  Future<List<String>> retainPermitted(Iterable<String> ids) async =>
      ids.toList();
}

class _Banner extends Mock implements MediaBarRepository {}

class _Ratings extends Mock implements MdbListRepository {}

/// Serveur lent au démarrage : la Une ne doit pas s'effacer pour la soirée.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late UserPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = PreferenceStore();
    await store.init();
    prefs = UserPreferences(store);
    await prefs.set(
      UserPreferences.mediaBarSourceType,
      UserPreferences.mediaBarSourceRandom,
    );
    GetIt.instance.registerSingleton<LibraryScopeService>(_Scope());
  });

  tearDown(() => GetIt.instance.reset());

  test('médiathèques sans réponse : une panne, pas une Une éteinte', () async {
    final repository = MediaBarRepository(_Client(), prefs);
    GetIt.instance.registerSingleton<MediaBarRepository>(repository);

    expect(await repository.loadItems(), isA<MediaBarError>());

    await prefs.set(UserPreferences.mediaBarMode, UserPreferences.mediaBarModeOff);
    expect(await repository.loadItems(), isA<MediaBarDisabled>());
  });

  test('rien pour l’âge permis : pas de Une, et pas de panne annoncée', () async {
    GetIt.instance.registerSingleton<UserPreferences>(prefs);
    final server = _Healthy();
    final repository = MediaBarRepository(server, prefs);
    GetIt.instance.registerSingleton<MediaBarRepository>(repository);

    await prefs.set(UserPreferences.blockedParentalRatings, 'R');
    expect(await repository.loadItems(), isA<MediaBarDisabled>());

    // Le même tirage, une fois permis, se montre.
    await prefs.set(UserPreferences.blockedParentalRatings, '');
    expect(await repository.loadItems(), isA<MediaBarReady>());
  });

  test('après une panne, la Une d’avant reste puis se remet à jour seule', () async {
    MediaBarState slides(String id) => MediaBarReady([
      MediaBarSlideItem(itemId: id, serverId: 'serveur', title: id),
    ]);
    final answers = [
      slides('hier'),
      const MediaBarError('coupure'),
      slides('ce soir'),
    ];
    var asked = 0;
    final banner = _Banner();
    when(() => banner.loadItems()).thenAnswer((_) async => answers[asked++]);
    final vm = MediaBarViewModel(banner, _Ratings(), prefs, _Client());
    addTearDown(vm.dispose);

    await vm.load();
    await vm.load(force: true);
    expect(vm.items.single.itemId, 'hier');

    // L'Accueil qui se recharge ne force rien.
    await vm.load();
    expect(vm.items.single.itemId, 'ce soir');
    await vm.load();
    expect(asked, 3);
  });
}
