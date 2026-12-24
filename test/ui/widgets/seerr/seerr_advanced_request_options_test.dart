// « Options avancées » d'une demande : un Sonarr (ou Radarr) en panne ne cache
// plus les autres, et une erreur ne passe plus pour « aucun serveur ».
import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/data/repositories/seerr_repository.dart';
import 'package:moonfin/data/services/seerr/seerr_api_models.dart';
import 'package:moonfin/data/services/seerr/seerr_http_client.dart' show seerrPause;
import 'package:moonfin/data/services/vjod/ma_tv_reports.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/widgets/seerr/seerr_advanced_request_options.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _normal = SeerrServiceServer(
  id: 1,
  name: 'sonarr',
  isDefault: true,
  activeProfileId: 10,
  activeDirectory: '/series',
);
const _russe = SeerrServiceServer(
  id: 2,
  name: 'sonarr2',
  is4k: true,
  isDefault: true,
  activeProfileId: 20,
  activeDirectory: '/series-ru',
);

SeerrServiceServerDetails _detailsOf(SeerrServiceServer s) =>
    SeerrServiceServerDetails(
      server: s,
      profiles: [SeerrQualityProfile(id: s.activeProfileId, name: 'Profil ${s.name}')],
      rootFolders: [SeerrRootFolder(id: s.id * 100, path: s.activeDirectory)],
    );

DioException _refus(String message) {
  final options = RequestOptions(path: '/service/sonarr');
  return DioException(
    requestOptions: options,
    response: Response(requestOptions: options, statusCode: 500, data: {'message': message}),
  );
}

class _FakeSeerr extends Fake implements SeerrRepository {
  List<SeerrServiceServer> list = const [_normal, _russe];
  Object? listFailure;
  final Map<int, Object> down = {};
  Completer<void>? gate;

  /// Celui qui fait attendre ; null : tous.
  int? slow;

  Future<List<SeerrServiceServer>> _list() async {
    if (listFailure case final e?) throw e;
    return list;
  }

  Future<SeerrServiceServerDetails> _details(int id) async {
    if (slow == null || slow == id) await gate?.future;
    if (down[id] case final e?) throw e;
    return _detailsOf(list.firstWhere((s) => s.id == id));
  }

  @override
  Future<List<SeerrServiceServer>> getSonarrServers() => _list();

  @override
  Future<List<SeerrServiceServer>> getRadarrServers() => _list();

  @override
  Future<SeerrServiceServerDetails> getSonarrServerDetails(int serverId) => _details(serverId);

  @override
  Future<SeerrServiceServerDetails> getRadarrServerDetails(int serverId) => _details(serverId);
}

void main() {
  late _FakeSeerr seerr;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    MaTvReports.instance.serverOf = () => null;
    MaTvReports.instance.debounce = Duration.zero;
    await GetIt.instance.reset();
    final store = PreferenceStore();
    await store.init();
    GetIt.instance.registerSingleton<UserPreferences>(UserPreferences(store));
    seerr = _FakeSeerr();
    GetIt.instance.registerLazySingletonAsync<SeerrRepository>(() async => seerr);
  });

  Future<SeerrAdvancedRequestController> open(
    WidgetTester tester, {
    bool isTv = true,
    bool is4k = false,
  }) async {
    final controller = SeerrAdvancedRequestController(isTv: isTv, is4k: is4k);
    unawaited(controller.load());
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('fr'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: SingleChildScrollView(child: SeerrAdvancedRequestOptions(controller: controller)),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Options avancées'));
    await tester.pumpAndSettle();
    return controller;
  }

  // En premier : les signalements s'écrivent l'un après l'autre, et ceux des
  // testWidgets restent en attente dans leur horloge simulée.
  test('la panne part dans les signalements', () async {
    seerr.down[2] = _refus('connect ECONNREFUSED signalement');
    await SeerrAdvancedRequestController(isTv: true).load();
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final report = (await MaTvReports.instance.pending()).single;
    expect(report.where, 'seerr');
    expect(report.message, contains('Sonarr « sonarr2 » ne répond pas'));
    expect(report.message, contains('ECONNREFUSED signalement'));
  });

  const none = 'Aucun serveur de service configuré';

  for (final isTv in [true, false]) {
    testWidgets('un ${isTv ? 'Sonarr' : 'Radarr'} en panne ne cache pas l’autre', (tester) async {
      seerr.down[2] = _refus('connect ECONNREFUSED');
      final controller = await open(tester, isTv: isTv);

      expect(find.text(none), findsNothing);
      expect(find.text('sonarr'), findsOneWidget);
      expect(find.text('Profil sonarr'), findsOneWidget);
      expect(find.textContaining('sonarr2 ne répond pas'), findsOneWidget);
      expect(find.textContaining('ECONNREFUSED'), findsOneWidget);
      expect(find.text('Réessayer'), findsOneWidget);
      expect(controller.effectiveServerId, 1);
      expect(controller.effectiveRootFolderPath, '/series');
    });
  }

  testWidgets('une demande en russe ne part pas vers le Sonarr normal', (tester) async {
    seerr.down[2] = _refus('connect ECONNREFUSED');
    final controller = await open(tester, is4k: true);

    expect(controller.effectiveServerId, 2);
    expect(controller.effectiveProfileId, isNull);
    expect(controller.effectiveRootFolderPath, isNull);
    expect(find.text('sonarr2 (4K) (ne répond pas)'), findsOneWidget);
    expect(find.text('Profil sonarr'), findsNothing);

    // Ouvrir la liste et valider ce qui est coché ne change pas de serveur.
    await tester.tap(find.text('sonarr2 (4K) (ne répond pas)'));
    await tester.pumpAndSettle();
    expect(find.text('sonarr'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(controller.effectiveServerId, 2);
    expect(controller.effectiveRootFolderPath, isNull);

    // Choisi exprès, l'autre reste possible.
    controller.onServerChanged(1);
    await tester.pumpAndSettle();
    expect(controller.effectiveRootFolderPath, '/series');
    expect(find.text('Profil sonarr'), findsOneWidget);
  });

  testWidgets('un serveur enregistré en panne garde sa place', (tester) async {
    seerr.down[2] = _refus('connect ECONNREFUSED');
    final controller = await open(tester);
    controller.applySavedPreferences(serverId: '2', profileId: '20', resetSelection: true, is4k: true);

    expect(controller.effectiveServerId, 2);
    expect(controller.effectiveProfileId, 20);
    expect(controller.effectiveRootFolderPath, isNull);
  });

  testWidgets('« Réessayer » relit les serveurs', (tester) async {
    seerr.down[1] = _refus('panne');
    seerr.down[2] = _refus('panne');
    final controller = await open(tester);
    expect(find.text(none), findsNothing);
    expect(find.textContaining('sonarr ne répond pas'), findsOneWidget);
    expect(find.textContaining('sonarr2 ne répond pas'), findsOneWidget);

    seerr.down.clear();
    await tester.tap(find.text('Réessayer'));
    await tester.pumpAndSettle();
    expect(find.text('Réessayer'), findsNothing);
    expect(find.text('Profil sonarr'), findsOneWidget);
    expect(controller.effectiveServerId, 1);
  });

  testWidgets('un autre serveur choisi ne reçoit pas le profil enregistré', (tester) async {
    seerr.down[2] = _refus('panne');
    final controller = SeerrAdvancedRequestController(isTv: true)
      ..applySavedPreferences(serverId: '1', profileId: '10', rootFolderId: '100');
    unawaited(controller.load());
    await tester.pumpAndSettle();
    controller.onServerChanged(2);

    // « Réessayer » : le premier répond encore, pas le deuxième.
    unawaited(controller.load());
    await tester.pumpAndSettle();
    expect(controller.effectiveServerId, 2);
    expect(controller.effectiveProfileId, isNull);
    expect(controller.effectiveRootFolderPath, isNull);

    seerr.down.clear();
    unawaited(controller.load());
    await tester.pumpAndSettle();
    expect(controller.effectiveProfileId, 20);
    expect(controller.effectiveRootFolderPath, '/series-ru');
  });

  testWidgets('un serveur lent ne retarde pas les autres', (tester) async {
    seerr
      ..gate = Completer<void>()
      ..slow = 2;
    final controller = SeerrAdvancedRequestController(isTv: true);
    unawaited(controller.load());
    await tester.pump();
    await tester.pump();
    expect(controller.loading, isTrue);
    expect(controller.activeServer?.server.id, 1);
    expect(controller.unreachable, isEmpty);
    seerr.gate!.complete();
    await tester.pumpAndSettle();
    expect(controller.loading, isFalse);
  });

  testWidgets('la raison dit ce qui se passe, sans adresse', (tester) async {
    Future<String> reason(Object error) async {
      seerr.down[2] = error;
      final controller = SeerrAdvancedRequestController(isTv: true);
      unawaited(controller.load());
      await tester.pumpAndSettle();
      return controller.unreachable.single.reason;
    }

    expect(await reason(_refus('connect ECONNREFUSED 192.168.1.20:8989')),
        'erreur 500, connect ECONNREFUSED [adresse]');
    expect(await reason(_refus('getaddrinfo ENOTFOUND sonarr2.maison')), 'erreur 500, getaddrinfo ENOTFOUND');
    expect(await reason(_refus('http://jean:secret@hote/sonarr a échoué')), 'erreur 500, [adresse] a échoué');
    expect(await reason(TypeError()), 'réponse illisible');

    final now = DateTime.now();
    for (var i = 0; i < 3; i++) {
      seerrPause.timedOut(now);
    }
    addTearDown(seerrPause.answered);
    expect(
      await reason(DioException(
        requestOptions: RequestOptions(path: '/service/sonarr'),
        type: DioExceptionType.connectionError,
      )),
      'Seerr ne répond pas, réessaie dans deux minutes',
    );
  });

  testWidgets('la liste illisible n’est pas « aucun serveur »', (tester) async {
    seerr.listFailure = DioException(
      requestOptions: RequestOptions(path: '/service/sonarr'),
      type: DioExceptionType.receiveTimeout,
    );
    await open(tester);

    expect(find.text(none), findsNothing);
    expect(find.text('Impossible de lire les serveurs : pas de réponse à temps'), findsOneWidget);
    expect(find.text('Réessayer'), findsOneWidget);
  });

  testWidgets('sans aucun serveur, le message reste', (tester) async {
    seerr.list = const [];
    await open(tester);

    expect(find.text(none), findsOneWidget);
    expect(find.text('Réessayer'), findsNothing);
  });

  test('fermer la fenêtre pendant la lecture ne casse rien', () async {
    seerr.gate = Completer<void>();
    final controller = SeerrAdvancedRequestController(isTv: true);
    final loading = controller.load();
    await Future<void>.delayed(Duration.zero);
    controller.dispose();
    seerr.gate!.complete();
    await loading;
  });
}
