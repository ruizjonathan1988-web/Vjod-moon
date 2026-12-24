import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/data/models/aggregated_library.dart';
import 'package:moonfin/data/repositories/user_views_repository.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/navigation/app_router.dart';
import 'package:moonfin/ui/screens/settings/library_settings_screen.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Un serveur avec une médiathèque ; [saves] répond à chaque enregistrement.
class _Views extends Fake implements UserViewsRepository {
  final saves = <Completer<void>>[];

  @override
  Future<List<AggregatedLibrary>> getAllViewsIncludingHidden() async => const [
    AggregatedLibrary(
      id: 'films',
      name: 'Films',
      collectionType: 'movies',
      serverId: 'serveur',
    ),
  ];

  @override
  Future<UserConfiguration> getUserConfiguration() async =>
      const UserConfiguration();

  @override
  Future<void> updateUserConfiguration(UserConfiguration config) {
    final save = Completer<void>();
    saves.add(save);
    return save.future;
  }
}

/// Médiathèque masquée pendant que le serveur ne répond pas : l'interrupteur
/// revient en arrière, et l'appli dit pourquoi, page fermée comprise.
void main() {
  // `appRouter`, lu plus bas, en créerait un vrai à la place.
  TestWidgetsFlutterBinding.ensureInitialized();
  const refused =
      'Réglage pas enregistré : le serveur ne répond pas. Réessaie.';
  late _Views views;

  setUp(() async {
    PlatformDetection.setInterfaceLayout(InterfaceLayout.phone);
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    views = _Views();
    GetIt.instance
      ..registerSingleton<PreferenceStore>(store)
      ..registerSingleton<UserPreferences>(UserPreferences(store))
      ..registerSingleton<UserViewsRepository>(views);
  });

  tearDown(() async {
    PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
    await GetIt.instance.reset();
  });

  final navigator = appRouter.routerDelegate.navigatorKey;

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        // The app wraps its navigator in an overlay the same way.
        builder: (_, child) =>
            Overlay(initialEntries: [OverlayEntry(builder: (_) => child!)]),
        locale: const Locale('fr'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: SizedBox.expand()),
      ),
    );
    unawaited(
      navigator.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const LibraryVisibilityScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  bool shown(WidgetTester tester) =>
      tester.widget<Switch>(find.byType(Switch).first).value;

  Future<void> hide(WidgetTester tester) async {
    await tester.tap(find.byType(Switch).first);
    await tester.pump();
  }

  testWidgets('refusé : l\'interrupteur revient et la raison est dite', (
    tester,
  ) async {
    await open(tester);
    expect(shown(tester), isTrue);
    await hide(tester);
    expect(shown(tester), isFalse);

    views.saves.single.completeError(StateError('coupure'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(shown(tester), isTrue);
    expect(find.text(refused), findsOneWidget);

    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
    expect(find.text(refused), findsNothing);
  });

  for (final (status, reason) in [
    (403, 'ton compte n\'a pas le droit de le changer.'),
    (500, 'le serveur a répondu une erreur (500).'),
  ]) {
    testWidgets('le serveur répond $status : c\'est ce qui est dit', (
      tester,
    ) async {
      await open(tester);
      await hide(tester);
      final request = RequestOptions(path: '/Users/Configuration');
      views.saves.single.completeError(
        DioException.badResponse(
          statusCode: status,
          requestOptions: request,
          response: Response<void>(requestOptions: request, statusCode: status),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Réglage pas enregistré : $reason'), findsOneWidget);
      expect(find.text(refused), findsNothing);
      expect(shown(tester), isTrue);

      await tester.pump(const Duration(seconds: 8));
      await tester.pumpAndSettle();
    });
  }

  testWidgets('deux changements refusés : rien ne passe pour enregistré', (
    tester,
  ) async {
    await open(tester);
    await hide(tester);
    await tester.tap(find.byType(Switch).last);
    await tester.pump();

    views.saves.first.completeError(StateError('coupure'));
    await tester.pump();
    expect(find.text(refused), findsNothing, reason: 'le second le reprend');
    views.saves.last.completeError(StateError('coupure'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(refused), findsOneWidget);
    expect(
      tester.widgetList<Switch>(find.byType(Switch)).map((s) => s.value),
      everyElement(isTrue),
    );

    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
  });

  testWidgets('page déjà fermée : la raison est dite quand même', (
    tester,
  ) async {
    await open(tester);
    await hide(tester);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.byType(LibraryVisibilityScreen), findsNothing);

    views.saves.single.completeError(StateError('coupure'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(refused), findsOneWidget);

    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
  });
}
