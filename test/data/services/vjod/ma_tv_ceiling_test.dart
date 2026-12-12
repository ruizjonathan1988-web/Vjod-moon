import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/auth/repositories/session_repository.dart';
import 'package:moonfin/data/services/vjod/ma_tv.dart';
import 'package:moonfin/data/services/vjod/ma_tv_ceiling.dart';
import 'package:moonfin/preference/seerr_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Session extends Fake implements SessionRepository {
  @override
  String? get activeUserId => null;
}

void main() {
  final t0 = DateTime(2026, 12, 12, 21, 0);
  Duration h(int n) => Duration(hours: n);
  Duration d(int n) => Duration(days: n);

  // Trois saccades 4K, chacune un autre soir.
  LearnedCeiling threeStalls(DateTime from) => const LearnedCeiling()
      .stalled(2160, from)
      .stalled(2160, from.add(d(1)))
      .stalled(2160, from.add(d(2)));

  test('1. trois saccades en 4K sur 7 jours : le plafond appris passe à 1080', () {
    var c = const LearnedCeiling().stalled(2160, t0).stalled(2160, t0.add(d(1)));
    expect(c.ceiling(t0.add(d(1))), isNull, reason: 'deux ne suffisent pas');
    c = c.stalled(2160, t0.add(d(2)));
    expect(c.ceiling(t0.add(d(2))), 1080);
  });

  test('2. une lecture 4K fluide remet le compteur à zéro', () {
    final c = const LearnedCeiling()
        .stalled(2160, t0)
        .stalled(2160, t0.add(d(1)))
        .smooth(2160, t0.add(d(1) + h(3)))
        .stalled(2160, t0.add(d(2)));
    expect(c.ceiling(t0.add(d(2))), isNull);
    expect(c.stalls, hasLength(1));
    // Une lecture fluide en 1080p ne prouve rien pour la 4K.
    final c2 = const LearnedCeiling()
        .stalled(2160, t0)
        .stalled(2160, t0.add(d(1)))
        .smooth(1080, t0.add(d(1) + h(3)))
        .stalled(2160, t0.add(d(2)));
    expect(c2.ceiling(t0.add(d(2))), 1080);
  });

  test('3. le plafond appris s\'efface au bout de 30 jours', () {
    final c = threeStalls(t0);
    final capped = t0.add(d(2));
    expect(c.ceiling(capped.add(d(29))), 1080);
    expect(c.ceiling(capped.add(d(30))), isNull);
  });

  test('4. fenêtre de 7 jours, source 1080p ou hauteur inconnue : rien ne compte', () {
    var c = const LearnedCeiling().stalled(2160, t0).stalled(2160, t0.add(d(1)));
    c = c.stalled(2160, t0.add(d(8)));
    expect(c.ceiling(t0.add(d(8))), isNull, reason: 'la première est sortie de la fenêtre');
    var u = const LearnedCeiling();
    for (var i = 0; i < 5; i++) {
      u = u.stalled(1080, t0.add(d(i))).stalled(null, t0.add(d(i) + h(2)));
    }
    expect(u.stalls, isEmpty);
    expect(u.ceiling(t0.add(d(5))), isNull);
  });

  test('5. des saccades à la chaîne la même heure ne comptent qu\'une fois', () {
    var c = const LearnedCeiling();
    for (var i = 0; i < 6; i++) {
      c = c.stalled(2160, t0.add(Duration(minutes: i * 5)));
    }
    expect(c.stalls, hasLength(1));
    expect(c.ceiling(t0.add(h(1))), isNull);
  });

  test('6. maxHeight = min(écran, appris) en Auto ; un choix manuel gagne', () {
    expect(MaTvDevice.heightFor('auto', 2160, null), 2160);
    expect(MaTvDevice.heightFor('auto', 2160, 1080), 1080);
    expect(MaTvDevice.heightFor('auto', 720, 1080), 720);
    expect(MaTvDevice.heightFor('2160', 2160, 1080), 2160);
    expect(MaTvDevice.heightFor('720', 2160, 1080), 720);
  });

  test('7. le réglage le dit, en français', () {
    expect(MaTvDevice.labelFor('auto', learnedCap: true), 'Auto (1080p : la 4K saccadait sur cet appareil)');
    expect(MaTvDevice.labelFor('auto'), 'Auto');
    expect(MaTvDevice.labelFor('2160', learnedCap: true), '4K');
  });

  test('8. encodage : relu à l\'identique, un texte abîmé ne casse rien', () {
    final c = threeStalls(t0);
    final back = LearnedCeiling.decode(c.encode());
    expect(back.ceiling(t0.add(d(3))), 1080);
    expect(LearnedCeiling.decode('pas du json').ceiling(t0), isNull);
    expect(LearnedCeiling.decode('').stalls, isEmpty);
  });

  test('9. hauteur d\'un film : celle du lecteur, sinon la qualité de l\'adresse', () {
    expect(filmHeight(2160, 'http://h/movie/u/p/1.mkv'), 2160);
    expect(filmHeight(0, 'http://h/movie/u/p/1.mkv?q=4K'), 2160);
    expect(filmHeight(null, 'http://h/movie/u/p/1.mkv?q=1080p'), 1080);
    expect(filmHeight(null, 'http://h/movie/u/p/1.mkv'), isNull);
  });

  group('sur l\'appareil', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final store = PreferenceStore();
      await store.init();
      GetIt.instance.registerSingleton<SeerrPreferences>(SeerrPreferences(store, _Session()));
      MaTvCeiling.resetForTest();
    });
    tearDown(() async {
      await GetIt.instance.reset();
      MaTvCeiling.resetForTest();
    });

    test('10. gardé dans les préférences ; choisir soi-même 4K l\'efface', () async {
      for (var i = 0; i < 3; i++) {
        await MaTvCeiling.stalled(2160, now: t0.add(d(i)));
      }
      expect(GetIt.instance<SeerrPreferences>().maTvCeiling, isNotEmpty);
      expect(MaTvCeiling.learned(now: t0.add(d(3))), 1080);
      // Auto → 4K dans le réglage de qualité.
      expect(MaTvDevice.quality, 'auto');
      await MaTvDevice.nextQuality();
      expect(MaTvDevice.quality, '2160');
      expect(MaTvCeiling.learned(now: t0.add(d(3))), isNull);
      expect(GetIt.instance<SeerrPreferences>().maTvCeiling, isEmpty);
    });
  });
}
