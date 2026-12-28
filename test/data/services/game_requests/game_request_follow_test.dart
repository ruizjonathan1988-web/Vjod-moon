// La fiche d'un jeu demandé : l'état continue de se mettre à jour après une
// coupure, et une demande échouée ou refusée le dit.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/game_requests/game_request_models.dart';
import 'package:moonfin/data/services/game_requests/seerrng_games_client.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/ui/screens/game_requests/game_request_detail_screen.dart';
import 'package:moonfin/ui/screens/game_requests/game_requests_screen.dart';

const _snes = GameSystem(slug: 'snes', name: 'Super Nintendo', group: 'retro');
const _metroid = CatalogGame(igdbId: 1103, title: 'Super Metroid');

/// Faux SeerrNG : les demandes qu'on lui donne, ou une panne (null).
class _FakeSeerrng implements HttpClientAdapter {
  List<Map<String, Object?>>? requests = const [];
  int reads = 0;

  /// Les populaires par catégorie ; une catégorie absente est en panne.
  Map<String, List<Map<String, Object?>>> popular = {'retro': const [], 'modern': const []};
  List<Map<String, Object?>> systems = [
    {'slug': 'snes', 'name': 'Super Nintendo', 'group': 'retro'},
  ];

  /// Retient la prochaine lecture des demandes.
  Completer<void>? hold;

  /// Retient la prochaine lecture des populaires.
  Completer<void>? holdPopular;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final Object body;
    var status = 200;
    if (options.uri.path.endsWith('/request/software/status')) {
      reads++;
      status = requests == null ? 503 : 200;
      body = {'results': requests ?? const []};
      await hold?.future;
    } else if (options.method == 'POST') {
      body = _entry(9, 'pending');
    } else if (options.uri.path.endsWith('/catalog/systems')) {
      body = {'results': systems};
    } else if (options.uri.path.endsWith('/catalog/popular')) {
      final games = popular[options.uri.queryParameters['category']];
      status = games == null ? 502 : 200;
      body = {'results': games ?? const []};
      final wait = holdPopular;
      holdPopular = null;
      await wait?.future;
    } else {
      body = {'results': const [], 'game': {'igdbId': 1103, 'title': 'Super Metroid'}};
    }
    return ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}

Map<String, Object?> _entry(int id, String status, {String? message, int catalogId = 1103, String title = 'Super Metroid'}) => {
  'request': {
    'id': id,
    'title': title,
    'catalogId': catalogId,
    'platform': {'slug': 'snes', 'name': 'Super Nintendo'},
  },
  'status': status,
  'message': message,
};

GameRequest _request(int id, String status) => GameRequest.fromJson(_entry(id, status), '');

void main() {
  late _FakeSeerrng seerr;
  late SeerrngGamesClient client;

  setUp(() {
    seerr = _FakeSeerrng();
    client = SeerrngGamesClient(
      () => const GameRequestsConfig(baseUrl: 'https://jeux.exemple.fr', apiKey: 'cle'),
      dio: Dio()..httpClientAdapter = seerr,
    );
  });

  Future<void> open(WidgetTester tester, Widget home) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('fr'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: home,
    ));
    await tester.pumpAndSettle();
  }

  Future<void> openDetail(WidgetTester tester) =>
      open(tester, GameRequestDetailScreen(game: _metroid, system: _snes, client: client));

  Future<void> later(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 16));
    await tester.pumpAndSettle();
  }

  testWidgets('après une coupure, l’état continue de se mettre à jour', (tester) async {
    seerr.requests = [_entry(1, 'searching')];
    await openDetail(tester);
    expect(find.textContaining('Recherche en cours'), findsOneWidget);

    seerr.requests = null;
    await later(tester);
    expect(find.textContaining('Recherche en cours'), findsOneWidget);
    expect(find.textContaining('dernier état connu'), findsOneWidget);

    seerr.requests = [_entry(1, 'available')];
    await later(tester);
    expect(find.textContaining('Disponible :'), findsOneWidget);
    expect(find.textContaining('dernier état connu'), findsNothing);

    final reads = seerr.reads;
    await later(tester);
    expect(seerr.reads, reads, reason: 'arrivé : plus rien à suivre');
  });

  testWidgets('SeerrNG absent à l’ouverture : la demande apparaît ensuite', (tester) async {
    seerr.requests = null;
    await openDetail(tester);
    expect(find.text('Demander'), findsOneWidget);
    seerr.requests = [_entry(1, 'pending')];
    await later(tester);
    expect(find.text('Retirer la demande'), findsOneWidget);
  });

  testWidgets('une lecture partie avant « Demander » n’efface pas la demande', (tester) async {
    seerr.requests = null;
    await openDetail(tester);
    seerr
      ..requests = const []
      ..hold = Completer<void>();
    await tester.pump(const Duration(seconds: 16));
    await tester.tap(find.text('Demander'));
    await tester.pumpAndSettle();
    expect(find.text('Retirer la demande'), findsOneWidget);
    seerr.hold!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Retirer la demande'), findsOneWidget);
  });

  testWidgets('une demande qui échoue le dit, et se redemande', (tester) async {
    seerr.requests = [_entry(1, 'searching')];
    await openDetail(tester);
    seerr.requests = [_entry(1, 'failed', message: 'Aucun fichier trouvé')];
    await later(tester);
    expect(find.text('La demande a échoué. Explication de SeerrNG : Aucun fichier trouvé'), findsOneWidget);
    expect(find.text('Redemander'), findsOneWidget);
  });

  testWidgets('une demande refusée aussi', (tester) async {
    seerr.requests = [_entry(1, 'declined')];
    await openDetail(tester);
    expect(find.text('La demande a été refusée.'), findsOneWidget);
  });

  testWidgets('la page des demandes montre aussi celle qui a échoué', (tester) async {
    seerr.requests = [_entry(1, 'failed')];
    await open(tester, GameRequestsScreen(client: client));
    expect(find.text('Super Nintendo · Échec'), findsOneWidget);
  });

  const mario = {'igdbId': 7, 'title': 'Super Mario World', 'platforms': []};

  testWidgets('populaires en panne : la page le dit, et « Réessayer » les ramène', (tester) async {
    seerr.popular = {};
    await open(tester, GameRequestsScreen(client: client));
    expect(find.textContaining('Impossible de charger les jeux populaires.'), findsOneWidget);
    expect(find.text('Cherche un jeu ci-dessus pour le demander.'), findsNothing);

    // Toujours en panne : le message reste.
    await tester.tap(find.text('Réessayer'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Impossible de charger les jeux populaires.'), findsOneWidget);

    seerr.popular = {'retro': [mario]};
    await tester.tap(find.text('Réessayer'));
    await tester.pumpAndSettle();
    expect(find.text('Super Mario World'), findsWidgets);
    expect(find.text('Réessayer'), findsNothing);
  });

  testWidgets('populaires en panne à côté des demandes : les deux se voient', (tester) async {
    seerr
      ..requests = [_entry(1, 'searching')]
      ..popular = {};
    await open(tester, GameRequestsScreen(client: client));
    expect(find.text('Demandes'), findsOneWidget);
    expect(find.textContaining('Impossible de charger les jeux populaires.'), findsOneWidget);
  });

  testWidgets('une seule catégorie en panne : ses jeux manquants se disent', (tester) async {
    seerr
      ..systems = [
        {'slug': 'snes', 'name': 'Super Nintendo', 'group': 'retro'},
        {'slug': 'pc', 'name': 'PC', 'group': 'modern'},
      ]
      ..popular = {'retro': [mario]};
    await open(tester, GameRequestsScreen(client: client));
    expect(find.text('Super Mario World'), findsWidgets);
    expect(find.textContaining('Il manque des jeux populaires.'), findsOneWidget);

    seerr.popular = {'retro': [mario], 'modern': const []};
    await tester.tap(find.text('Réessayer'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Il manque des jeux populaires.'), findsNothing);
    expect(find.text('Super Mario World'), findsWidgets);
  });

  testWidgets('une vieille lecture ratée n’accuse pas les jeux arrivés depuis', (tester) async {
    final vieille = Completer<void>();
    seerr
      ..popular = {}
      ..holdPopular = vieille;
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: GameRequestsScreen(client: client)));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    seerr.popular = {'retro': [mario]};
    await tester.tap(find.text('Super Nintendo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Toutes les consoles'));
    await tester.pumpAndSettle();
    expect(find.text('Super Mario World'), findsWidgets);

    vieille.complete();
    await tester.pumpAndSettle();
    expect(find.text('Super Mario World'), findsWidgets);
    expect(find.text('Réessayer'), findsNothing);
  });

  testWidgets('aucun populaire, mais pas de panne : rien d’alarmant', (tester) async {
    await open(tester, GameRequestsScreen(client: client));
    expect(find.text('Cherche un jeu ci-dessus pour le demander.'), findsOneWidget);
    expect(find.text('Réessayer'), findsNothing);
  });

  test('un échec redemandé depuis, ou retiré, ne se montre plus', () {
    List<int> shown(List<GameRequest> r) => [for (final x in followedRequests(r)) x.id];
    expect(shown([_request(1, 'failed'), _request(2, 'searching')]), [2]);
    expect(shown([_request(2, 'cancelled'), _request(1, 'failed')]), isEmpty);
    expect(shown([_request(1, 'failed'), _request(2, 'declined')]), [2]);
    expect(shown([_request(1, 'available'), _request(2, 'failed')]), [1]);
  });
}
