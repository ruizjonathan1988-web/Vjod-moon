// La fiche quand le serveur est en panne : un message en français, jamais le
// texte brut du serveur, et « Réessayer » à portée de la télécommande.
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin/data/offline/offline_errors.dart';
import 'package:moonfin/data/services/connectivity_service.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/ui/screens/detail/detail_error_view.dart';

DioException _answer(int code, Object? data) {
  final request = RequestOptions(path: '/Items/1');
  return DioException(
    requestOptions: request,
    type: DioExceptionType.badResponse,
    response: Response(requestOptions: request, statusCode: code, data: data),
  );
}

class _Network extends ChangeNotifier implements ConnectivityService {
  bool online = false;
  bool server = false;
  int checks = 0;
  final answersCheck = <bool>[];

  void set({required bool online, required bool server}) {
    this.online = online;
    this.server = server;
    notifyListeners();
  }

  @override
  Future<void> recheckNow() async {
    checks++;
    set(online: online, server: answersCheck.removeAt(0));
  }

  @override
  bool get isOnline => online;

  @override
  bool get canReachServer => online && server;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  tearDown(GetIt.instance.reset);

  var retried = 0;

  Future<void> show(
    WidgetTester tester,
    Object? error, {
    bool fromLibrary = true,
    bool autoReload = true,
  }) async {
    retried = 0;
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('fr'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: DetailErrorView(
        error: error,
        onRetry: () => retried++,
        fromLibrary: fromLibrary,
        autoReload: autoReload,
      )),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('serveur en panne : pas son texte brut, et OK réessaie', (tester) async {
    await show(tester, _answer(503, 'panne'));
    expect(find.textContaining('panne'), findsNothing);
    expect(find.textContaining('Cette fiche n’a pas pu s’ouvrir'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(retried, 1);
  });

  testWidgets('titre retiré du serveur', (tester) async {
    await show(tester, _answer(404, {'title': 'Not Found'}));
    expect(find.text('Ce titre n’est plus sur le serveur.'), findsOneWidget);
  });

  testWidgets('un message interne en anglais n’arrive pas à l’écran', (tester) async {
    await show(tester, 'Media not found on Seerr');
    expect(find.textContaining('Seerr'), findsNothing);
    expect(find.text('Réessayer'), findsOneWidget);
  });

  testWidgets('réseau coupé : le dire, puis recharger seule à son retour', (tester) async {
    final network = _Network();
    GetIt.instance.registerSingleton<ConnectivityService>(network);
    await show(tester, offlineNotFound('/Items/1'));
    expect(find.textContaining('404'), findsNothing);
    expect(find.textContaining('plus sur le serveur'), findsNothing);
    expect(find.textContaining('Pas de réseau'), findsOneWidget);

    network.set(online: true, server: false);
    await tester.pump();
    expect(retried, 0);
    expect(find.textContaining('Le serveur ne répond pas'), findsOneWidget);

    network.set(online: true, server: true);
    network.set(online: true, server: true);
    await tester.pump();
    expect(retried, 1);
  });

  testWidgets('hors ligne détecté trop tard : pas « plus sur le serveur »', (tester) async {
    await show(tester, offlineNotFound('/Items/1'));
    expect(find.text('Impossible de se connecter au serveur'), findsOneWidget);
  });

  testWidgets('serveur tombé, réseau intact : on le vérifie et on guette son retour', (tester) async {
    final network = _Network()
      ..online = true
      ..server = true
      ..answersCheck.add(false);
    GetIt.instance.registerSingleton<ConnectivityService>(network);
    await show(tester, _answer(503, 'panne'));
    expect(network.checks, 1);
    expect(find.textContaining('toute seule'), findsOneWidget);
    network.set(online: true, server: true);
    expect(retried, 1);
  });

  testWidgets('une fiche qui lance la lecture ne repart pas seule', (tester) async {
    final network = _Network()..online = true;
    GetIt.instance.registerSingleton<ConnectivityService>(network);
    await show(tester, offlineNotFound('/Items/1'), autoReload: false);
    expect(find.textContaining('toute seule'), findsNothing);
    network.set(online: true, server: true);
    await tester.pumpAndSettle();
    expect(retried, 0);
  });

  testWidgets('sous un autre écran, elle attend d’être revue', (tester) async {
    final network = _Network()..online = true;
    GetIt.instance.registerSingleton<ConnectivityService>(network);
    await show(tester, offlineNotFound('/Items/1'));
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.push(MaterialPageRoute<void>(builder: (_) => const SizedBox()));
    await tester.pumpAndSettle();
    network.set(online: true, server: true);
    await tester.pumpAndSettle();
    expect(retried, 0);
    navigator.pop();
    await tester.pumpAndSettle();
    expect(retried, 1);
  });

  testWidgets('session expirée, accès refusé, catalogue des demandes', (tester) async {
    await show(tester, _answer(401, null));
    expect(find.textContaining('Reconnecte-toi'), findsOneWidget);
    await show(tester, _answer(403, null));
    expect(find.textContaining('n’a pas accès'), findsOneWidget);
    await show(tester, _answer(404, null), fromLibrary: false);
    expect(find.textContaining('plus sur le serveur'), findsNothing);
    expect(find.textContaining('n’a pas pu s’ouvrir'), findsOneWidget);
  });

  testWidgets('« Réessayer » échoue aussitôt : le serveur est revérifié', (tester) async {
    final network = _Network()
      ..online = true
      ..server = true
      ..answersCheck.addAll([true, false]);
    GetIt.instance.registerSingleton<ConnectivityService>(network);
    await show(tester, _answer(503, 'panne'));
    expect(network.checks, 1);
    await show(tester, _answer(503, 'panne'));
    expect(network.checks, 2);
    expect(find.textContaining('toute seule'), findsOneWidget);
  });
}
