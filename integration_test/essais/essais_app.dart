// Ouvre les écrans de VJOD sur un appareil Android simulé, branché sur le
// faux serveur de tool/essais (titres inventés) : photo de chaque écran, sur
// la télé ou sur le Fold ouvert et fermé, débordements et plantages relevés,
// et la télécommande parcourt chaque écran.
//
// Lancé par .github/workflows/essais-appareils.yml ; mode d'emploi dans
// tool/essais/LISEZMOI.md.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart'
    show Finder, LiveWidgetController, find;
import 'package:moonfin/app.dart' show MoonfinApp;
import 'package:moonfin/main.dart' as app;
import 'package:moonfin/ui/navigation/app_router.dart';
import 'package:moonfin/ui/navigation/destinations.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_whats_new.dart';
import 'package:moonfin/util/image_errors.dart';
import 'package:moonfin/util/platform_detection.dart';

const _serveur = String.fromEnvironment('VJOD_SERVEUR');

/// Les identifiants du faux serveur : le nom, complété à 16 lettres, en
/// hexadécimal (voir `hx` dans serveur.js).
String _id(String nom) => [
  for (final c in nom.padRight(16, '_').codeUnits)
    c.toRadixString(16).padLeft(2, '0'),
].join();

final _ecrans = <String, String>{
  'accueil': Destinations.home,
  'explorer': Destinations.explorer,
  'genres': Destinations.allGenres,
  'films': Destinations.catalogueFor(tv: false, library: Destinations.library(_id('vfilms'))),
  'series': Destinations.catalogueFor(tv: true, library: Destinations.library(_id('vseries'))),
  'fiche-film': Destinations.item(_id('phare')),
  'fiche-serie': Destinations.item(_id('elyria')),
  'en-route': Destinations.enRoute,
  'jeux': '/games/jeux',
  'direct': Destinations.direct,
  'replay': Destinations.replay,
  'recherche': Destinations.search,
  'favoris': Destinations.allFavorites,
  'bientot': Destinations.bientot,
};

/// Ce que chaque écran doit montrer pour compter comme ouvert.
final _attendus = <String, RegExp>{
  'accueil': RegExp('^ce soir', caseSensitive: false),
  'jeux': RegExp('cosmo|gecko|super nintendo', caseSensitive: false),
  'explorer': RegExp('pépites', caseSensitive: false),
  'genres': RegExp('comédie', caseSensitive: false),
  'films': RegExp('phare|cendres|mamie|chemin|baobab|virage', caseSensitive: false),
  'series': RegExp('elyria|étage 9|coup de feu|plein cadre|buzzer', caseSensitive: false),
  'fiche-film': RegExp('gardienne de phare', caseSensitive: false),
  'fiche-serie': RegExp('menacé par les ténèbres', caseSensitive: false),
};

/// Défauts déjà connus d'écrans en travaux ailleurs (le menu, l'Accueil,
/// « En route ») : écrits au rapport, sans faire échouer l'essai. À vider
/// quand ces écrans seront refaits.
final _connus = RegExp(
  r'vjod_widgets\.dart:278|overflowed by 19 pixels.*home_screen\.dart|(accueil|en-route) : la télécommande bouge à peine',
);

/// Une taille de fenêtre, en points : l'écran simulé en a deux par point.
class _Forme {
  const _Forme(this.nom, this.largeur, this.hauteur);
  final String nom;
  final int largeur;
  final int hauteur;
}

const _tele = [_Forme('tele', 960, 540)];
// Les tailles du Fold8 de test/ui/layout/screen_form_test.dart.
const _fold = [
  _Forme('fold-ouvert', 974, 734),
  _Forme('fold-debout', 734, 974),
  _Forme('fold-ferme', 467, 737),
];

const _bas = 20, _droite = 22, _gauche = 21;

Future<void> _demande(
  String quoi, [
  Map<String, String> avec = const {},
  String? corps,
]) async {
  final client = HttpClient();
  try {
    final uri = Uri.parse('$_serveur/__essai/$quoi')
        .replace(queryParameters: avec.isEmpty ? null : avec);
    final req = corps == null
        ? await client.getUrl(uri)
        : await client.postUrl(uri);
    if (corps != null) req.add(utf8.encode(corps));
    final res = await req.close();
    await res.drain<void>();
    if (res.statusCode != 200)
      throw StateError('$quoi : réponse ${res.statusCode}');
  } finally {
    client.close();
  }
}

/// VJOD démarre par son propre `main`, comme sur un vrai appareil : le cadre
/// habituel des tests veut sa place et l'empêcherait. Le parcours le conduit
/// de l'intérieur et rend son verdict au faux serveur (`rapport.txt`).
void main() {
  app.main();
  unawaited(_parcours());
}

/// Un défaut qui arrête le parcours.
void _faut(bool vrai, String sinon) {
  if (!vrai) throw StateError(sinon);
}

Future<void> _parcours() async {
  final rapport = StringBuffer();
  final defauts = <String>[];
  var ici = 'démarrage';
  void note(String ligne) {
    rapport.writeln(ligne);
    debugPrint('[essai] $ligne');
  }

  Future<void> attends(int ms) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  Future<bool> guette(Finder f, int secondes) async {
    for (var i = 0; i < secondes * 2; i++) {
      if (f.evaluate().isNotEmpty) return true;
      await attends(500);
    }
    return false;
  }

  // VJOD pose son propre relevé d'erreurs au démarrage : le nôtre passe
  // par-dessus, une fois l'appli dessinée.
  await attends(3000);
  await guette(find.byType(MoonfinApp), 90);
  final tester = LiveWidgetController(WidgetsBinding.instance);
  FlutterError.onError = (d) {
    final texte = d.exceptionAsString().split('\n').first;
    // Les affiches de TMDB n'existent pas pour des titres inventés.
    if (d.library == 'image resource service') return;
    debugPrint('[essai] $ici\n$d');
    final ou = RegExp(r'\S+:file:\S*/(lib/\S+)').firstMatch('$d')?.group(1);
    final ligne = '$ici : $texte${ou == null ? '' : ' ($ou)'}';
    if (!defauts.contains(ligne)) defauts.add(ligne);
  };
  // Une panne hors dessin (un bouton, une demande au serveur) passe par là.
  final avant = WidgetsBinding.instance.platformDispatcher.onError;
  WidgetsBinding.instance.platformDispatcher.onError = (e, pile) {
    if (!isImageLoadException(e)) {
      debugPrint('[essai] $ici\n$e\n$pile');
      final ligne = '$ici : ${'$e'.split('\n').first}';
      if (!defauts.contains(ligne)) defauts.add(ligne);
    }
    return avant?.call(e, pile) ?? true;
  };

  final formes = PlatformDetection.isTV ? _tele : _fold;
  Future<void> forme(_Forme f) async {
    await _demande('forme', {
      'largeur': '${f.largeur * 2}',
      'hauteur': '${f.hauteur * 2}',
    });
    await attends(2500);
  }

  Future<void> photo(String nom) => _demande('photo', {'nom': nom});

  try {
    await forme(formes.first);
    // Le compte inventé, sans mot de passe.
    final alex = find.text('Alex');
    // La télé demande d'abord quel serveur : le faux s'appelle « Maison ».
    final maison = find.text('Maison');
    await guette(find.byWidgetPredicate((w) => w is Text && (w.data == 'Alex' || w.data == 'Maison')), 60);
    if (alex.evaluate().isEmpty && maison.evaluate().isNotEmpty) {
      await photo('${formes.first.nom}-00-serveur');
      await tester.tap(maison.first, warnIfMissed: false);
    }
    final trouve = await guette(alex, 30);
    await photo('${formes.first.nom}-00-connexion');
    _faut(trouve, 'la page de connexion ne montre pas le compte');
    await tester.tap(alex.first, warnIfMissed: false);
    String adresse() => appRouter.routerDelegate.currentConfiguration.uri.path;
    // Un compte neuf passe par l'accueil de VJOD, puis viennent les fenêtres du
    // jour (nouveautés, rappel du mois, Noël) : on les écarte.
    final aEcarter = find.byWidgetPredicate(
      (w) => w.key == vjodWhatsNewOkKey ||
          w is Text && const ['Ignorer la configuration', 'Skip setup', 'PLUS TARD'].contains(w.data) ||
          // Du 15 au 27 décembre, l'écran de Noël couvre l'Accueil.
          w is Text && (w.data ?? '').startsWith('Aller à l’Accueil'),
    );
    Future<void> ecarte(int secondes) async {
      for (var i = 0; i < secondes; i++) {
        if (aEcarter.evaluate().isNotEmpty) {
          await tester.tap(aEcarter.first, warnIfMissed: false);
        }
        await attends(1000);
      }
    }

    for (var i = 0; i < 30 && adresse() == Destinations.login; i++) {
      await attends(1000);
    }
    await photo('${formes.first.nom}-01-apres-connexion');
    await ecarte(15);
    appRouter.go(Destinations.home);
    await ecarte(8);
    _faut(
      adresse() == Destinations.home,
      'l’Accueil ne s’ouvre pas après la connexion (${adresse()})',
    );

    for (final e in _ecrans.entries) {
      for (final f in formes) {
        ici = '${f.nom} ${e.key}';
        if (formes.length > 1) await forme(f);
        appRouter.go(e.value);
        await attends(1000);
        // Un écran vide, en panne ou parti ailleurs n'est pas un écran vu.
        final attendu = _attendus[e.key];
        if (attendu != null && !await guette(find.textContaining(attendu, findRichText: true), 20)) {
          defauts.add('$ici : « ${attendu.pattern} » ne s’affiche pas');
        }
        // Une fenêtre du jour par-dessus : ce n'est pas l'écran qu'on voit. La
        // carte du 13 revient un moment après l'ouverture.
        await ecarte(2);
        if (aEcarter.evaluate().isNotEmpty) {
          defauts.add('$ici : une fenêtre couvre l’écran');
        }
        if (adresse() != Uri.parse(e.value).path) {
          defauts.add('$ici : l’écran montré est ${adresse()}');
        }
        await attends(4000);
        await photo('${f.nom}-${e.key}');
        // Sans Ma TV dans le faux serveur, Replay le dit et propose de réessayer.
        if (e.key != 'replay' &&
            find.text('Réessayer').evaluate().isNotEmpty) {
          defauts.add('$ici : l’écran propose de réessayer');
        }

        if (PlatformDetection.isTV) {
          // La télécommande : la sélection doit exister et bouger.
          final places = <String>{};
          var perdue = 0;
          for (final (i, t) in const [
            _bas,
            _bas,
            _droite,
            _droite,
            _bas,
            _gauche,
            _bas,
            _bas,
          ].indexed) {
            await _demande('touche', {'code': '$t'});
            await attends(450);
            final noeud = FocusManager.instance.primaryFocus;
            final boite = noeud?.context?.findRenderObject();
            if (noeud == null ||
                noeud is FocusScopeNode ||
                boite is! RenderBox ||
                !boite.attached) {
              perdue++;
            } else {
              final r = boite.localToGlobal(Offset.zero) & boite.size;
              places.add('${r.left.round()},${r.top.round()}');
            }
            if (i == 1) await photo('${f.nom}-${e.key}-bas');
          }
          await photo('${f.nom}-${e.key}-plus-bas');
          note(
            '$ici : ${places.length} places pour 8 touches, sélection perdue $perdue fois',
          );
          if (perdue > 0) defauts.add('$ici : sélection perdue $perdue fois');
          // La recherche vide n'a que son champ, les favoris qu'une affiche.
          if (places.length < 3 && !const ['recherche', 'favoris'].contains(e.key))
            defauts.add(
              '$ici : la télécommande bouge à peine (${places.length} places)',
            );
        }
      }
    }
  } catch (e) {
    defauts.add('$ici : essai interrompu, $e');
  }
  final connus = defauts.where(_connus.hasMatch).toList();
  defauts.removeWhere(_connus.hasMatch);
  if (connus.isNotEmpty) {
    note('Déjà connus, hors de cet essai :\n${connus.map((d) => '- $d').join('\n')}');
  }
  note(
    defauts.isEmpty
        ? 'Aucun défaut.'
        : 'Défauts :\n${defauts.map((d) => '- $d').join('\n')}',
  );
  await _demande('rapport', const {}, rapport.toString());
}
