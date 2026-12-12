// Captures des écrans de jeux de la 5.28 et de la 5.29, avec de vraies
// jaquettes (Steam), pour voir le rendu réel de VJOD avant la bêta.
// La CI le lance avec --update-goldens à côté de vjod_preview_test.dart et
// range les images sur la branche « captures ». Il ne vérifie rien.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/requestz/requestz_client.dart';
import 'package:moonfin/data/services/requestz/requestz_models.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/ui/screens/admin/libraries/admin_server_games_screen.dart';
import 'package:moonfin/ui/screens/requestz/game_request_detail_screen.dart';
import 'package:moonfin/ui/screens/requestz/game_requests_screen.dart';
import 'package:moonfin/util/games/server_games_setup.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../util/games/server_games_fakes.dart';

/// Jeux Steam connus : id de l'appli, nom, année, plateformes, genres.
const _games = [
  (367520, 'Hollow Knight', 2017, ['PC', 'Switch'], ['Metroidvania']),
  (1145360, 'Hades', 2020, ['PC', 'Switch'], ['Rogue-like', 'Action']),
  (504230, 'Celeste', 2018, ['PC', 'Switch'], ['Plateforme']),
  (413150, 'Stardew Valley', 2016, ['PC', 'Switch'], ['Simulation', 'RPG']),
  (588650, 'Dead Cells', 2018, ['PC', 'Switch'], ['Rogue-like']),
  (268910, 'Cuphead', 2017, ['PC', 'Switch'], ['Plateforme', 'Tir']),
  (105600, 'Terraria', 2011, ['PC'], ['Bac à sable', 'Aventure']),
  (1057090, 'Ori and the Will of the Wisps', 2020, ['PC'], ['Plateforme']),
  (584400, 'Sonic Mania', 2017, ['PC', 'Switch'], ['Plateforme']),
  (620, 'Portal 2', 2011, ['PC'], ['Réflexion']),
];

const _summaries = {
  413150:
      'Tu hérites de la vieille ferme de ton grand-père à Pélican Ville. '
      'Cultive, élève des animaux, pêche, explore les mines et fais-toi des '
      'amis parmi les habitants, à ton rythme.',
  1145360:
      'Zagreus, fils d’Hadès, tente de s’échapper des Enfers. Chaque '
      'évasion est différente, et les dieux de l’Olympe lui prêtent main '
      'forte.',
  367520:
      'Un petit chevalier explore Hallownest, un royaume d’insectes en '
      'ruine, plein de secrets, de combats exigeants et de chemins cachés.',
};

late Directory _dir;

Future<void> _font(String family, List<String> paths) async {
  final loader = FontLoader(family);
  var any = false;
  for (final p in paths) {
    final f = File(p);
    if (!f.existsSync()) continue;
    any = true;
    loader.addFont(Future.value(ByteData.view(f.readAsBytesSync().buffer)));
  }
  if (any) await loader.load();
}

/// Télécharge la jaquette et le grand visuel de chaque jeu. Un échec laisse
/// simplement l'emplacement vide : la capture se fait quand même.
Future<void> _downloadArt() async {
  final saved = HttpOverrides.current;
  HttpOverrides.global = null;
  final http = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  Future<void> fetch(List<String> urls, String name) async {
    for (final url in urls) {
      try {
        final request = await http.getUrl(Uri.parse(url));
        final response = await request.close().timeout(
          const Duration(seconds: 20),
        );
        if (response.statusCode != 200) {
          await response.drain<void>();
          continue;
        }
        final bytes = <int>[];
        await for (final chunk in response) {
          bytes.addAll(chunk);
        }
        File('${_dir.path}/$name').writeAsBytesSync(bytes);
        return;
      } catch (_) {}
    }
  }

  try {
    await Future.wait([
      for (final game in _games) ...[
        fetch([
          'https://cdn.cloudflare.steamstatic.com/steam/apps/${game.$1}/library_600x900.jpg',
          'https://shared.akamai.steamstatic.com/store_item_assets/steam/apps/${game.$1}/library_600x900.jpg',
        ], 'cover_${game.$1}.jpg'),
        fetch([
          'https://cdn.cloudflare.steamstatic.com/steam/apps/${game.$1}/library_hero.jpg',
          'https://shared.akamai.steamstatic.com/store_item_assets/steam/apps/${game.$1}/library_hero.jpg',
        ], 'hero_${game.$1}.jpg'),
      ],
    ]);
  } finally {
    http.close(force: true);
    HttpOverrides.global = saved;
  }
}

Map<String, Object?> _json(int index) {
  final g = _games[index];
  return {
    'igdb_id': '${g.$1}',
    'title': g.$2,
    'release_date': '${g.$3}-06-01T00:00:00.000Z',
    'platforms': g.$4,
    'genres': g.$5,
    'rating': 88,
    'summary': _summaries[g.$1] ?? '',
    // Chemins relatifs : le client les complète avec l'adresse du serveur,
    // qui est ici le dossier des images téléchargées.
    'cover_url': '/cover_${g.$1}.jpg',
    'screenshots': ['/hero_${g.$1}.jpg'],
  };
}

class _Server implements HttpClientAdapter {
  _Server(this.answers);

  final Map<String, Object?> answers;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    final key = answers.keys.firstWhere(
      (k) => path.endsWith(k),
      orElse: () => '',
    );
    final body = key.isEmpty ? {'success': false} : answers[key];
    return ResponseBody.fromString(
      jsonEncode(body),
      key.isEmpty ? 404 : 200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

RequestzClient _client({List<Map<String, Object?>> requests = const []}) {
  final server = _Server({
    '/api/request': {'success': true, 'requests': requests},
    '/api/games/popular': {
      'success': true,
      'games': [for (var i = 3; i < 10; i++) _json(i)],
    },
    '/api/games/recent': {
      'success': true,
      'games': [for (var i = 9; i >= 2; i--) _json(i)],
    },
    '/api/search': {
      'success': true,
      'hits': [
        for (final i in [0, 4, 2, 5, 8, 7]) {'document': _json(i)},
      ],
    },
    for (var i = 0; i < _games.length; i++)
      '/api/games/${_games[i].$1}': _json(i),
  });
  return RequestzClient(
    () => RequestzConfig(baseUrl: _dir.path, apiKey: 'ggr_capture'),
    dio: Dio()..httpClientAdapter = server,
  );
}

const _myRequests = [
  {'id': 3, 'title': 'Hades', 'status': 'approved'},
  {'id': 2, 'title': 'Celeste', 'status': 'fulfilled'},
  {'id': 1, 'title': 'Hollow Knight', 'status': 'pending'},
];

Widget _app(Widget home) => MaterialApp(
  debugShowCheckedModeBanner: false,
  locale: const Locale('fr'),
  localizationsDelegates: const [
    AppLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  supportedLocales: AppLocalizations.supportedLocales,
  theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Roboto'),
  home: home,
);

Future<void> _settle(WidgetTester tester) async {
  for (var round = 0; round < 3; round++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      for (final element in find.byType(Image).evaluate()) {
        final image = element.widget as Image;
        try {
          await precacheImage(image.image, element);
        } catch (_) {}
      }
    });
    await tester.pump(const Duration(milliseconds: 700));
  }
  await tester.pumpAndSettle();
}

Future<void> _shoot(
  WidgetTester tester,
  Widget home,
  Size size,
  String name, {
  Future<void> Function(WidgetTester tester)? before,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(_app(home));
  await _settle(tester);
  if (before != null) {
    await before(tester);
    await _settle(tester);
  }
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('captures/$name.png'),
  );
}

RequestzGame _game(int index) =>
    RequestzGame.fromJson(_json(index), _dir.path);

void main() {
  const tv = Size(1280, 720);
  const phone = Size(412, 915);

  setUpAll(() async {
    await _font('Roboto', [
      'assets/fonts/Roboto-Regular.ttf',
      'assets/fonts/Roboto-Medium.ttf',
      'assets/fonts/Roboto-Bold.ttf',
    ]);
    final root = Platform.environment['FLUTTER_ROOT'];
    if (root != null) {
      await _font('MaterialIcons', [
        '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
      ]);
    }
    ThemeRegistry.setActiveById('vjod');
    _dir = Directory.systemTemp.createTempSync('vjod_jeux_');
    await _downloadArt();
  });

  testWidgets('5.29 Demander un jeu (TV)', (tester) async {
    await _shoot(
      tester,
      GameRequestsScreen(client: _client(requests: _myRequests)),
      tv,
      'jeux_529_demander_tv',
    );
  });

  testWidgets('5.29 Recherche (TV)', (tester) async {
    await _shoot(
      tester,
      GameRequestsScreen(client: _client(requests: _myRequests)),
      tv,
      'jeux_529_recherche_tv',
      before: (tester) async {
        await tester.enterText(find.byType(TextField), 'plateforme');
        await tester.pump(const Duration(milliseconds: 700));
      },
    );
  });

  testWidgets('5.29 Fiche à demander (TV)', (tester) async {
    await _shoot(
      tester,
      GameRequestDetailScreen(game: _game(3), client: _client()),
      tv,
      'jeux_529_fiche_tv',
    );
  });

  testWidgets('5.29 Fiche en route (TV)', (tester) async {
    await _shoot(
      tester,
      GameRequestDetailScreen(
        game: _game(1),
        client: _client(requests: _myRequests),
      ),
      tv,
      'jeux_529_fiche_en_route_tv',
    );
  });

  testWidgets('5.29 Demander un jeu (téléphone)', (tester) async {
    await _shoot(
      tester,
      GameRequestsScreen(client: _client(requests: _myRequests)),
      phone,
      'jeux_529_demander_telephone',
    );
  });

  testWidgets('5.29 Fiche (téléphone)', (tester) async {
    await _shoot(
      tester,
      GameRequestDetailScreen(game: _game(3), client: _client()),
      phone,
      'jeux_529_fiche_telephone',
    );
  });

  testWidgets('5.28 Jeux du serveur', (tester) async {
    final setup = ServerGamesSetup(
      libraries: FakeLibraries([
        fakeFolder('Films', 'f1', ['/media/Films']),
        fakeFolder('Séries', 's1', ['/media/Series']),
        fakeFolder('Jeux', 'j1', ['/media/Jeux']),
      ]),
      plugins: FakePlugins({
        'GamesEnabled': true,
        'GameLibraryIds': <String>['j1'],
        'PublicServerUrl': 'https://exemple',
      }),
      environment: FakeEnvironment(const {'/media/Jeux'}),
      items: FakeItems(),
    );
    await _shoot(
      tester,
      Scaffold(
        backgroundColor: AppColorScheme.background,
        body: AdminServerGamesScreen(setup: setup),
      ),
      tv,
      'jeux_528_jeux_du_serveur',
    );
  });
}
