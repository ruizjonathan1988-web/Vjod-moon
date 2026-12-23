import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moonfin/data/services/vjod/arena/arena.dart';
import 'package:moonfin/data/services/vjod/tv_sources.dart';
import 'package:moonfin/ui/screens/games/arena/arena_channel_screen.dart';
import 'package:moonfin/ui/screens/games/arena/arena_cup_screen.dart';
import 'package:moonfin/ui/screens/games/arena/arena_home_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Une image valable, d'un seul point.
final _point = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR4nGNgAAIAAAUAAXpeqz8AAAAASUVORK5CYII=',
);

/// Une Ma TV de poche : un tournoi à 4, dont on peut dire le résultat.
class _MaTv {
  String etat = 'encours';
  String formule = 'elim';
  List<String> joueurs = ['Jon', 'Maximilienne-Alexandrine', 'Juan', 'Phil'];
  Map<String, Object?> demi = {'id': '1-1', 'tour': 1, 'nom': 'Demi-finale', 'etat': 'pret', 'j1': 'Jon', 'j2': 'Maximilienne-Alexandrine'};
  final gestes = <Map<String, dynamic>>[];

  /// Combien d'images le match envoie (0 : il est fini).
  int images = 0;

  Map<String, Object?> get cup => {
    'id': 'ab12',
    'titre': 'Tournoi Street Fighter II Turbo Hyper Fighting',
    'jeu': {'titre': 'Street Fighter II', 'systeme': 'snes', 'route': '/game-player/romm/7?core=snes'},
    'formule': formule,
    'par': 'Jon',
    'etat': etat,
    'champion': etat == 'fini' ? 'Jon' : null,
    'joueurs': joueurs,
    'matchs': etat == 'inscription'
        ? []
        : [
            demi,
            {'id': '1-2', 'tour': 1, 'nom': 'Demi-finale', 'etat': 'encours', 'j1': 'Juan', 'j2': 'Phil', 'direct': true},
            {'id': '2-1', 'tour': 2, 'nom': 'Finale', 'etat': 'attente', 'j1': null, 'j2': null},
          ],
    'classement': [
      {'nom': 'Jon', 'joues': 1, 'gagnes': 1},
    ],
    'journal': [
      {'n': 1, 'texte': 'Le tableau est tiré. Quatre joueurs entrent dans l’arène, un seul nom restera.'},
    ],
  };

  ArenaApi api() => ArenaApi(
    server: const TvSourcesServer(url: 'https://ma.tv', key: 'k'),
    client: MockClient((r) async {
      Object body;
      if (r.url.path.endsWith('/agir')) {
        gestes.add(jsonDecode(r.body) as Map<String, dynamic>);
        if (gestes.last['action'] == 'resultat') demi = {...demi, 'etat': 'fini', 'gagnant': gestes.last['gagnant']};
        body = cup;
      } else if (r.url.path.endsWith('/tournoi')) {
        body = cup;
      } else if (r.url.path.endsWith('/image')) {
        if (images == 0) return http.Response('{}', 404);
        final n = int.parse(r.url.queryParameters['apres']!) + 1;
        // Après la dernière, Ma TV garde la demande.
        await Future<void>.delayed(n > images ? const Duration(minutes: 1) : const Duration(milliseconds: 200));
        return http.Response.bytes(_point, 200, headers: {'x-arena-n': '$n'});
      } else {
        body = {
          'tournois': [cup],
          'palmares': [
            {'nom': 'Jon', 'couronnes': 2, 'tournois': 3, 'gagnes': 5, 'joues': 7},
          ],
          'directs': [],
        };
      }
      return http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
    }),
  );
}

Future<void> _show(WidgetTester tester, Size size, Widget screen) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: screen));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

/// Quitte l'écran : ses minuteries doivent s'arrêter avec lui.
Future<void> _leave(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 2));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final size in const [Size(960, 540), Size(360, 740), Size(673, 841)]) {
    final wide = '${size.width.toInt()} × ${size.height.toInt()}';

    testWidgets('l’accueil de l’Arena tient en $wide', (tester) async {
      await _show(tester, size, ArenaHomeScreen(libraryId: 'romm', api: _MaTv().api()));
      expect(find.text('Nouveau tournoi'), findsOneWidget);
      expect(find.textContaining('Tournoi Street Fighter'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _leave(tester);
    });

    for (final (etat, formule) in const [('inscription', 'elim'), ('encours', 'elim'), ('encours', 'poule'), ('fini', 'elim')]) {
      testWidgets('un tournoi ($etat, $formule) tient en $wide', (tester) async {
        final tv = _MaTv()
          ..etat = etat
          ..formule = formule;
        await _show(tester, size, ArenaCupScreen(cupId: 'ab12', me: 'Jon', api: tv.api()));
        expect(find.textContaining('Quatre joueurs entrent'), findsOneWidget);
        if (etat == 'inscription') expect(find.text('Lancer le tournoi'), findsOneWidget);
        if (etat == 'fini') expect(find.text('JON'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await _leave(tester);
      });
    }
  }

  testWidgets('à la télécommande : OK sur son match, dire qui a gagné', (tester) async {
    final tv = _MaTv();
    await _show(tester, const Size(960, 540), ArenaCupScreen(cupId: 'ab12', me: 'Jon', api: tv.api()));
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dire qui a gagné'));
    await tester.pumpAndSettle();
    expect(find.text('QUI A GAGNÉ ?'), findsOneWidget);
    await tester.tap(find.text('Jon').last);
    await tester.pumpAndSettle();
    expect(tv.gestes.single, containsPair('gagnant', 'Jon'));
    expect(find.text('Terminé'), findsOneWidget);
    await _leave(tester);
  });

  // Z5-24 : aucun moteur ici, comme sur un téléphone neuf.
  testWidgets('sans moteur encore téléchargé, le match propose de jouer', (tester) async {
    await _show(tester, const Size(960, 540), ArenaCupScreen(cupId: 'ab12', me: 'Jon', api: _MaTv().api()));
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('Jouer à deux sur cet appareil'), findsOneWidget);
    await _leave(tester);
  });

  // Z5-18 : le bouton choisi devenait « Lancer le tournoi » au deuxième inscrit.
  testWidgets('à la télécommande : OK sur « Ajouter un joueur » n’est jamais « Lancer »', (tester) async {
    final tv = _MaTv()
      ..etat = 'inscription'
      ..joueurs = ['Jon'];
    await _show(tester, const Size(960, 540), ArenaCupScreen(cupId: 'ab12', me: 'Jon', api: tv.api()));
    expect(find.text('Lancer le tournoi'), findsNothing);
    // Phil s'inscrit de chez lui : la page se relit.
    tv.joueurs = ['Jon', 'Phil'];
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(find.text('Lancer le tournoi'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(tv.gestes, isEmpty);
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Lancer le tournoi'));
    await tester.pumpAndSettle();
    expect(find.text('LANCER AVEC 2 JOUEURS ?'), findsOneWidget);
    expect(tv.gestes, isEmpty);
    await tester.tap(find.text('Lancer'));
    await tester.pumpAndSettle();
    expect(tv.gestes.single, containsPair('action', 'lancer'));
    await _leave(tester);
  });

  testWidgets('l’adversaire voit que la partie s’ouvre, puis qu’on l’attend', (tester) async {
    final tv = _MaTv();
    tv.demi = {
      ...tv.demi,
      'etat': 'encours',
      'enligne': true,
      'salon': '',
      'hote': 'Maximilienne-Alexandrine',
      'debut': DateTime.now().millisecondsSinceEpoch ~/ 1000,
    };
    await _show(tester, const Size(960, 540), ArenaCupScreen(cupId: 'ab12', me: 'Jon', api: tv.api()));
    expect(find.textContaining('ouvre la partie'), findsOneWidget);
    tv.demi = {...tv.demi, 'salon': '4827'};
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(find.textContaining('t’attend'), findsOneWidget);
    await _leave(tester);
  });

  testWidgets('la chaîne Arena ne garde en mémoire que l’image à l’écran', (tester) async {
    final cache = PaintingBinding.instance.imageCache;
    await _show(
      tester,
      const Size(960, 540),
      ArenaChannelScreen(initial: const ArenaMatchRef('ab12', '1-2'), api: (_MaTv()..images = 6).api()),
    );
    await tester.pump(const Duration(milliseconds: 200));
    cache.clear();
    // Les cinq suivantes, une par une.
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.byWidgetPredicate((w) => w is Image && w.image is MemoryImage), findsOneWidget);
    expect(cache.pendingImageCount + cache.currentSize, lessThanOrEqualTo(1));
    await _leave(tester);
    await tester.pump(const Duration(minutes: 2));
  });

  testWidgets('la chaîne Arena sans match le dit, et se ferme proprement', (tester) async {
    await _show(
      tester,
      const Size(960, 540),
      ArenaChannelScreen(initial: const ArenaMatchRef('ab12', '1-2'), api: _MaTv().api()),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('Aucun match en direct'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _leave(tester);
  });
}
