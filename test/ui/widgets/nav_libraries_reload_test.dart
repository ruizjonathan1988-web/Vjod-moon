import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin/data/models/aggregated_library.dart';
import 'package:moonfin/data/repositories/user_views_repository.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/widgets/left_sidebar.dart';
import 'package:moonfin/ui/widgets/top_toolbar.dart';

import 'bottom_nav/bottom_nav_fakes.dart';

/// Compte les fois où la liste des médiathèques est demandée au serveur.
class _CountedViews extends ChangeNotifier implements UserViewsRepository {
  int asked = 0;
  bool down = false;

  @override
  Future<List<AggregatedLibrary>> getUserViews() async {
    asked++;
    if (down) throw StateError('coupure');
    return const [];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late UserPreferences prefs;
  late _CountedViews views;

  setUp(() async {
    prefs = (await setUpBottomNav()).prefs;
    views = _CountedViews();
    GetIt.instance.unregister<UserViewsRepository>();
    GetIt.instance.registerSingleton<UserViewsRepository>(views);
  });

  tearDown(tearDownBottomNav);

  Future<void> open(WidgetTester tester, Widget bar) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: bar),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> write(WidgetTester tester, Future<void> writing) async {
    await writing;
    await tester.pump(const Duration(seconds: 1));
  }

  for (final (name, bar) in [
    ('barre du haut', const TopToolbar()),
    ('menu de gauche', const LeftSidebar()),
  ]) {
    testWidgets('$name : un réglage écrit ne redemande plus les médiathèques', (tester) async {
      await open(tester, bar);
      expect(views.asked, 1);

      await write(tester, prefs.set(UserPreferences.use24HourClock, false));
      await write(tester, prefs.set(UserPreferences.backdropEnabled, false));
      expect(views.asked, 1);

      // Les médiathèques masquées passent par leur propre signal.
      views.notifyListeners();
      await tester.pump(const Duration(seconds: 1));
      expect(views.asked, 2);
    });

    testWidgets('$name : une liste jamais lue est redemandée', (tester) async {
      views.down = true;
      await open(tester, bar);
      expect(views.asked, 1);

      views.down = false;
      await write(tester, prefs.set(UserPreferences.use24HourClock, false));
      expect(views.asked, 2);
      await write(tester, prefs.set(UserPreferences.use24HourClock, true));
      expect(views.asked, 2);
    });
  }
}
