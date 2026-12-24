import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/auth/repositories/session_repository.dart';
import 'package:moonfin/auth/store/authentication_store.dart';
import 'package:moonfin/auth/store/credential_store.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/services/media_server_client_factory.dart';
import 'package:moonfin/data/services/seerr/for_you_service.dart';
import 'package:moonfin/data/services/seerr/saga_service.dart';
import 'package:moonfin/data/services/seerr/seerr_api_models.dart';
import 'package:moonfin/data/viewmodels/media_bar_view_model.dart';
import 'package:moonfin/di/modules/app_module.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/screens/home/home_view_model.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Client extends Mock implements MediaServerClient {}

class _AuthStore extends Mock implements AuthenticationStore {}

class _CredentialStore extends Mock implements CredentialStore {}

class _ClientFactory extends Mock implements MediaServerClientFactory {}

class _Session extends Mock implements SessionRepository {}

/// Ce qui change quand quelqu'un d'autre prend la main sur le même serveur.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Tous les profils de la maison partagent cette adresse.
  const server = 'http://maison';

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    final client = _Client();
    when(() => client.userId).thenReturn('parent');
    when(() => client.baseUrl).thenReturn(server);
    GetIt.instance
      ..registerSingleton<UserPreferences>(UserPreferences(store))
      ..registerSingleton<MediaServerClient>(client)
      ..registerSingleton<AuthenticationStore>(_AuthStore())
      ..registerSingleton<CredentialStore>(_CredentialStore())
      ..registerSingleton<MediaServerClientFactory>(_ClientFactory())
      ..registerSingleton<SessionRepository>(_Session());
  });

  tearDown(() async {
    ForYouService.instance.reset();
    SagaService.instance.reset();
    await GetIt.instance.reset();
  });

  test('« Pour toi » et les sagas repartent de zéro pour le profil suivant', () async {
    var historyRead = 0;
    var filmsRead = 0;
    Future<void> load() async {
      await ForYouService.instance.load(
        serverId: server,
        loadHistory: () async {
          historyRead++;
          return (
            recent: const <AggregatedItem>[],
            favorites: const <AggregatedItem>[],
            abandoned: const <AggregatedItem>[],
          );
        },
        fetchRecommendations: (_) async => const SeerrDiscoverPage(),
      );
      await SagaService.instance.load(
        serverId: server,
        loadWatched: () async {
          filmsRead++;
          return const [];
        },
        collectionOf: (_) async => null,
        fetchCollection: (_) => throw StateError('aucune saga à lire'),
      );
    }

    await load();
    await load();
    expect((historyRead, filmsRead), (1, 1));

    resetUserScopedSingletons();
    await load();
    expect((historyRead, filmsRead), (2, 2));
  });

  test('l\'Accueil et le bandeau du profil quitté ne restent pas à l\'écoute', () {
    resetUserScopedSingletons();
    final home = GetIt.instance<HomeViewModel>();
    final banner = GetIt.instance<MediaBarViewModel>();

    resetUserScopedSingletons();

    expect(GetIt.instance<HomeViewModel>(), isNot(same(home)));
    // Flutter refuse un nouvel écouteur sur un modèle déjà libéré.
    for (final ChangeNotifier left in [home, banner]) {
      expect(() => left.addListener(() {}), throwsFlutterError);
    }
  });
}
