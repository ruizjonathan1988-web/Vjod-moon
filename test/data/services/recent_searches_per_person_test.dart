// « Tes dernières recherches » : chacun les siennes, sur le même appareil.
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/data/services/recent_searches_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  String? user;
  Future<RecentSearchesStore> open([Map<String, Object> saved = const {}]) async {
    SharedPreferences.setMockInitialValues(saved);
    final store = PreferenceStore();
    await store.init();
    return RecentSearchesStore(store, () => user);
  }

  test('un profil ne voit pas les recherches d’un autre', () async {
    final searches = await open();
    user = 'parent';
    await searches.add('x');
    user = 'enfant';
    expect(searches.recent, isEmpty);
    await searches.add('dessin');
    user = 'parent';
    expect(searches.recent, ['x']);
  });

  test('l’ancienne liste commune va au profil actif, une seule fois', () async {
    final searches = await open({
      'recent_searches_v1': ['dune'],
    });
    user = 'parent';
    expect(searches.recent, ['dune']);
    user = 'enfant';
    expect(searches.recent, isEmpty);
    user = 'parent';
    expect(searches.recent, ['dune']);
  });

  test('personne de connecté : la liste de l’appareil sert comme avant', () async {
    final searches = await open({
      'recent_searches_v1': ['dune'],
    });
    user = null;
    await searches.add('coco');
    expect(searches.recent, ['coco', 'dune']);
  });
}
