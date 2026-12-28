// Mesure la fluidité de VJOD en mode télé : l'Accueil, Films et Séries, à
// l'ouverture puis à la télécommande. Chaque image dessinée est chronométrée
// (calcul de l'écran, puis dessin). Mode d'emploi : tool/essais/LISEZMOI.md.
//
// Les chiffres servent à comparer deux versions sur la même machine. Ils ne
// disent pas ce que fait une vraie box, bien plus lente.
import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:ui' show FramePhase, FrameTiming, KeyEventDeviceType;

// ignore: depend_on_referenced_packages
import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show debugProfileLayoutsEnabled;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart' show LiveWidgetController, find;
import 'package:moonfin/app.dart' show MoonfinApp;
import 'package:moonfin/main.dart' as app;
import 'package:get_it/get_it.dart';
import 'package:moonfin/preference/home_section_config.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/navigation/app_router.dart';
import 'package:moonfin/ui/navigation/destinations.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_whats_new.dart';
import 'package:window_manager/window_manager.dart';

const _serveur = String.fromEnvironment('VJOD_SERVEUR');

/// Détaille chaque pièce reconstruite dans la chronologie (ralentit tout :
/// pour chercher une cause, pas pour comparer).
final _detail = Platform.environment['ESSAI_DETAIL'] == '1';

String _id(String nom) => [
  for (final c in nom.padRight(16, '_').codeUnits) c.toRadixString(16).padLeft(2, '0'),
].join();

/// Les affiches de TMDB viennent du faux serveur, qui ne parle pas en chiffré.
class _AffichesLocales extends HttpOverrides {
  _AffichesLocales(this._avant);
  final HttpOverrides? _avant;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = _avant?.createHttpClient(context) ?? super.createHttpClient(context);
    final ici = Uri.parse(_serveur);
    client.connectionFactory = (uri, proxy, port) {
      if (uri.host == 'image.tmdb.org') return Socket.startConnect(ici.host, ici.port);
      return uri.scheme == 'https'
          ? SecureSocket.startConnect(uri.host, uri.port)
          : Socket.startConnect(uri.host, uri.port);
    };
    return client;
  }
}

/// Sans gestionnaire de réseau sur la machine, VJOD attendrait la réponse de
/// Linux pour toujours : l'essai dit que le réseau est là.
class _ReseauLa extends ConnectivityPlatform {
  static const _oui = [ConnectivityResult.ethernet];
  @override
  Future<List<ConnectivityResult>> checkConnectivity() async => _oui;
  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged => Stream.value(_oui);
}

Future<void> _envoie(String quoi, Map<String, String> avec, String corps) async {
  final client = HttpClient();
  try {
    final req = await client.postUrl(Uri.parse('$_serveur/__essai/$quoi').replace(queryParameters: avec));
    req.add(utf8.encode(corps));
    final res = await req.close();
    await res.drain<void>();
    if (res.statusCode != 200) throw StateError('$quoi : réponse ${res.statusCode}');
  } finally {
    client.close();
  }
}

/// Une étape du parcours et ses images.
class _Etape {
  _Etape(this.nom);
  final String nom;
  final images = <FrameTiming>[];

  static double _ms(int us) => us / 1000;

  Map<String, Object> resume() {
    final calcul = [for (final f in images) _ms(f.buildDuration.inMicroseconds)]..sort();
    final dessin = [for (final f in images) _ms(f.rasterDuration.inMicroseconds)]..sort();
    double au(List<double> l, double part) => l.isEmpty ? 0 : l[((l.length - 1) * part).round()];
    double r(double v) => (v * 10).round() / 10;
    final total = calcul.fold(0.0, (a, b) => a + b);
    return {
      'etape': nom,
      'images': images.length,
      'calcul_total': r(total),
      'calcul_median': r(au(calcul, 0.5)),
      'calcul_90': r(au(calcul, 0.9)),
      'calcul_pire': r(au(calcul, 1)),
      // Une petite box est bien plus lente que cette machine : dès 4 ms ici,
      // l'image y déborde sans doute.
      'plus_de_4ms': calcul.where((v) => v > 4).length,
      'plus_de_8ms': calcul.where((v) => v > 8).length,
      'plus_de_16ms': calcul.where((v) => v > 16).length,
      'dessin_total': r(dessin.fold(0.0, (a, b) => a + b)),
      'dessin_90': r(au(dessin, 0.9)),
      'dessin_pire': r(au(dessin, 1)),
      // Les pires images : quand, depuis le début de l'étape, et combien.
      'pires': [
        for (final f in [...images]..sort((a, b) => b.buildDuration.compareTo(a.buildDuration)))
          [
            _ms(f.timestampInMicroseconds(FramePhase.buildStart) -
                    images.first.timestampInMicroseconds(FramePhase.buildStart))
                .round(),
            r(_ms(f.buildDuration.inMicroseconds)),
          ],
      ].take(6).toList(),
    };
  }
}

void main() {
  if (Platform.isLinux) ConnectivityPlatform.instance = _ReseauLa();
  app.main();
  HttpOverrides.global = _AffichesLocales(HttpOverrides.current);
  unawaited(_parcours());
}

Future<void> _attends(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

/// Une touche de la télécommande, donnée à l'appli de l'intérieur : lancer
/// une commande à chaque touche fausserait la mesure.
Future<void> _touche(LogicalKeyboardKey l, PhysicalKeyboardKey p) async {
  void donne(KeyEvent e) {
    HardwareKeyboard.instance.handleKeyEvent(e);
    // ignore: deprecated_member_use
    ServicesBinding.instance.keyEventManager.keyMessageHandler!(KeyMessage([e], null));
  }

  final t = SchedulerBinding.instance.currentSystemFrameTimeStamp;
  const de = KeyEventDeviceType.directionalPad;
  donne(KeyDownEvent(physicalKey: p, logicalKey: l, timeStamp: t, deviceType: de));
  await _attends(40);
  donne(KeyUpEvent(physicalKey: p, logicalKey: l, timeStamp: t, deviceType: de));
}

Future<void> _parcours() async {
  final etapes = <_Etape>[];
  _Etape? ici;
  var erreur = '';

  try {
    // L'appli n'a rien dessiné : rien à chercher encore.
    await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
    for (var i = 0; i < 180 && find.byType(MoonfinApp).evaluate().isEmpty; i++) {
      await _attends(100);
    }
    // La taille d'une télé ; sur Android, l'écran a déjà la sienne.
    if (Platform.isLinux) {
      await windowManager.setPosition(Offset.zero);
      await windowManager.setSize(const Size(1920, 1080));
    }
    SchedulerBinding.instance.addTimingsCallback((l) => ici?.images.addAll(l));
    if (_detail) {
      debugProfileBuildsEnabled = true;
      debugProfileLayoutsEnabled = true;
    }
    final tester = LiveWidgetController(WidgetsBinding.instance);
    String adresse() => appRouter.routerDelegate.currentConfiguration.uri.path;

    // Une fenêtre ou une autre page par-dessus fausserait tout sans se voir.
    final carte = find.textContaining('C’EST FAIT');
    void verifie(String nom, String chemin) {
      Route<dynamic>? dessus;
      appRouter.routerDelegate.navigatorKey.currentState?.popUntil((r) {
        dessus = r;
        return true;
      });
      if (adresse() != Uri.parse(chemin).path) throw StateError('$nom : page ${adresse()} au lieu de $chemin');
      if (dessus?.settings is! Page || carte.evaluate().isNotEmpty) {
        throw StateError('$nom : une fenêtre couvre la page ($dessus)');
      }
    }

    // Flutter rend les chronos par paquets : on lui laisse le temps.
    Future<void> etape(String nom, Future<void> Function() quoi) async {
      await _attends(1200);
      ici = _Etape(nom);
      etapes.add(ici!);
      await quoi();
      await _attends(1200);
      ici = null;
    }

    Future<void> touches(LogicalKeyboardKey l, PhysicalKeyboardKey p, int n) async {
      for (var i = 0; i < n; i++) {
        await _touche(l, p);
        await _attends(360);
      }
    }

    // La connexion, puis les fenêtres du premier jour, se passent de mesure.
    // Dans cet ordre : « Maison » reste écrit au-dessus des comptes.
    final aToucher = [
      find.byKey(vjodWhatsNewOkKey),
      for (final t in const ['Ignorer la configuration', 'Skip setup', 'PLUS TARD', 'LATER', 'Alex', 'Maison']) find.text(t),
    ];
    var neuf = false;
    var calme = 0;
    ici = _Etape('lancement');
    etapes.add(ici!);
    // Quand l'Accueil est demandé : sa première seconde est comptée à part,
    // sinon elle se perd dans les images de l'ouverture de VJOD.
    int? arrivee;
    void guette() {
      if (adresse() == Destinations.home) arrivee ??= developer.Timeline.now;
    }

    appRouter.routerDelegate.addListener(guette);
    for (var i = 0; i < 60 && calme < 12; i++) {
      calme = adresse() == Destinations.home ? calme + 1 : 0;
      final cible = aToucher.where((f) => f.evaluate().isNotEmpty).firstOrNull;
      if (cible != null) {
        if (!neuf) debugPrint('[fluidite] premier lancement');
        neuf = true;
        calme = 0;
        await tester.tap(cible.first, warnIfMissed: false);
      }
      await _attends(1000);
    }
    await _attends(1200);
    ici = null;
    appRouter.routerDelegate.removeListener(guette);
    if (adresse() != Destinations.home) throw StateError('l’Accueil ne s’ouvre pas (${adresse()})');

    if (neuf) {
      // Le premier lancement ne fait que préparer : les rangées d'origine de
      // VJOD, puis la carte du 13, qui reviendrait sur les écrans mesurés.
      etapes.clear();
      final prefs = GetIt.instance<UserPreferences>();
      await prefs.setHomeSectionsConfig(HomeSectionConfig.defaults());
      appRouter.go(Destinations.catalogueFor(tv: false));
      for (var i = 0; i < 25; i++) {
        await _attends(1000);
        if (carte.evaluate().isEmpty) continue;
        await _attends(1000);
        await tester.tap(carte.first, warnIfMissed: false);
        break;
      }
      // L'Accueil complet est gardé pour la prochaine ouverture.
      appRouter.go(Destinations.home);
      await _attends(12000);
      await prefs.flushPendingWrites();
      return _rends(etapes, '');
    }

    final debut = arrivee;
    if (debut == null) throw StateError('l’arrivée sur l’Accueil n’a pas été vue');
    etapes.add(_Etape('accueil arrivée')
      ..images.addAll(etapes.first.images.where((f) {
        final t = f.timestampInMicroseconds(FramePhase.buildStart) - debut;
        return t >= 0 && t < 1000000;
      })));

    const bas = LogicalKeyboardKey.arrowDown, droite = LogicalKeyboardKey.arrowRight;
    const pBas = PhysicalKeyboardKey.arrowDown, pDroite = PhysicalKeyboardKey.arrowRight;
    final ecrans = {
      'accueil': Destinations.home,
      'films': Destinations.catalogueFor(tv: false, library: Destinations.library(_id('vfilms'))),
      'series': Destinations.catalogueFor(tv: true, library: Destinations.library(_id('vseries'))),
      'jeux': Destinations.gamesLibrary('jeux'),
    };
    for (final e in ecrans.entries) {
      if (e.key == 'accueil') {
        verifie(e.key, e.value);
        await etape('accueil bas', () => touches(bas, pBas, 10));
        await etape('accueil droite', () => touches(droite, pDroite, 8));
        verifie(e.key, e.value);
        continue;
      }
      await etape('${e.key} ouverture', () async {
        appRouter.go(e.value);
        await _attends(6000);
      });
      verifie(e.key, e.value);
      if (e.key == 'jeux') {
        // Le bas de la page est une grille de consoles : de côté d'abord, dans
        // une rangée de jeux.
        await etape('jeux droite', () async {
          await touches(bas, pBas, 3);
          await touches(droite, pDroite, 8);
        });
        await etape('jeux bas', () => touches(bas, pBas, 8));
        verifie(e.key, e.value);
        continue;
      }
      await etape('${e.key} bas', () => touches(bas, pBas, 10));
      await etape('${e.key} droite', () => touches(droite, pDroite, 5));
      verifie(e.key, e.value);
    }
    await etape('accueil retour', () async {
      appRouter.go(Destinations.home);
      await _attends(4000);
    });
    verifie('accueil retour', Destinations.home);
    for (final e in etapes) {
      if (e.images.isEmpty) throw StateError('${e.nom} : aucune image, rien n’a été mesuré');
    }
  } catch (e, pile) {
    erreur = '$e\n$pile';
  }
  await _rends(etapes, erreur);
}

Future<void> _rends(List<_Etape> etapes, String erreur) async {
  await _envoie('mesures', const {}, jsonEncode({
    'erreur': erreur,
    'etapes': [for (final e in etapes) e.resume()],
  }));
  debugPrint('[fluidite] fini $erreur');
}
