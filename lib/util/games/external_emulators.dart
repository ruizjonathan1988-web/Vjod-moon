// VJOD 5.48 : jouer avec les émulateurs installés sur l'appareil (Dolphin,
// PPSSPP, melonDS, Flycast). Pour les consoles lourdes, ils tournent mieux
// que les cœurs intégrés et gardent leurs propres réglages et manettes. VJOD
// prépare le jeu sur l'appareil (gardé ensuite) puis l'ouvre directement
// dans l'émulateur, sans passer par son menu.
//
// Les petites consoles restent dans VJOD : elles démarrent en une seconde,
// sans changer d'appli, et leurs sauvegardes vont au serveur.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';

import '../../preference/user_preferences.dart';
import '../platform_detection.dart';
import '../vjod_light.dart';

/// Comment l'émulateur reçoit le jeu.
enum ExternalRomVia {
  /// Dans les données de l'intent (`-d uri`).
  data,

  /// Dans un extra nommé [ExternalEmulator.extraKey] (`-e clé uri`).
  extra,
}

/// Un émulateur installable et la façon de lui ouvrir un jeu directement.
class ExternalEmulator {
  const ExternalEmulator({
    required this.id,
    required this.name,
    required this.packages,
    required this.activity,
    required this.action,
    required this.via,
    this.extraKey,
    this.clearTask = false,
  });

  final String id;
  final String name;

  /// Les paquets possibles (stable, nightly, TV…), le premier installé sert.
  final List<String> packages;

  /// Le nom complet de l'activité (ne dépend pas du paquet installé).
  final String activity;
  final String action;
  final ExternalRomVia via;
  final String? extraKey;
  final bool clearTask;

  /// Le paquet proposé dans le Play Store.
  String get storePackage => packages.first;
}

const _view = 'android.intent.action.VIEW';

/// Les émulateurs connus, par cœur VJOD (la clé des consoles : `gamecube`,
/// `psp`, `nds`, `dc`). Ordre = préférence.
const Map<String, List<ExternalEmulator>> externalEmulatorsByCore = {
  'gamecube': [
    ExternalEmulator(
      id: 'dolphin',
      name: 'Dolphin',
      packages: ['org.dolphinemu.dolphinemu', 'org.dolphinemu.handheld'],
      activity: 'org.dolphinemu.dolphinemu.ui.main.MainActivity',
      action: _view,
      via: ExternalRomVia.extra,
      extraKey: 'AutoStartFile',
    ),
  ],
  'psp': [
    ExternalEmulator(
      id: 'ppsspp',
      name: 'PPSSPP',
      packages: ['org.ppsspp.ppsspp', 'org.ppsspp.ppssppgold'],
      activity: 'org.ppsspp.ppsspp.PpssppActivity',
      action: _view,
      via: ExternalRomVia.data,
    ),
  ],
  'nds': [
    ExternalEmulator(
      id: 'melonds',
      name: 'melonDS',
      packages: ['me.magnum.melonds', 'me.magnum.melonds.nightly'],
      activity: 'me.magnum.melonds.ui.emulator.EmulatorActivity',
      action: 'me.magnum.melonds.LAUNCH_ROM',
      via: ExternalRomVia.extra,
      extraKey: 'uri',
    ),
  ],
  'dc': [
    ExternalEmulator(
      id: 'flycast',
      name: 'Flycast',
      packages: ['com.flycast.emulator'],
      activity: 'com.flycast.emulator.MainActivity',
      action: _view,
      via: ExternalRomVia.data,
    ),
  ],
};

/// Le nom d'une console pour l'écran des réglages.
const Map<String, String> externalEmulatorConsoleNames = {
  'gamecube': 'GameCube',
  'psp': 'PlayStation Portable',
  'nds': 'Nintendo DS',
  'dc': 'Dreamcast',
};

/// Le choix pour une console : automatique (l'émulateur installé s'il y en
/// a un), l'émulateur intégré, ou un émulateur précis.
const externalChoiceAuto = 'auto';
const externalChoiceBuiltIn = 'vjod';

/// Les choix enregistrés, « cœur=choix » séparés par « | ». Pur, testé.
Map<String, String> decodeExternalChoices(String raw) => {
  for (final part in raw.split('|'))
    if (part.contains('='))
      part.substring(0, part.indexOf('=')): part.substring(part.indexOf('=') + 1),
};

String encodeExternalChoices(Map<String, String> choices) => [
  for (final e in choices.entries)
    if (e.value != externalChoiceAuto) '${e.key}=${e.value}',
].join('|');

/// L'émulateur à utiliser pour [core], d'après le [choice] et les paquets
/// [installed] ; null = l'émulateur intégré. Pur, testé.
({ExternalEmulator emulator, String package})? pickExternalEmulator(
  String core,
  String choice,
  Set<String> installed, {
  bool strongDevice = false,
}) {
  if (choice == externalChoiceBuiltIn) return null;
  if (choice == externalChoiceAuto && builtInIsEnough(core, strongDevice: strongDevice)) return null;
  for (final e in externalEmulatorsByCore[core] ?? const <ExternalEmulator>[]) {
    if (choice != externalChoiceAuto && choice != e.id) continue;
    for (final pkg in e.packages) {
      if (installed.contains(pkg)) return (emulator: e, package: pkg);
    }
  }
  return null;
}

/// VJOD 5.49 : en automatique, sur un appareil puissant, la DS et la PSP
/// tournent bien dans VJOD : pas de changement d'appli, sauvegardes sur le
/// serveur. La GameCube et la Dreamcast vont toujours à l'émulateur installé.
bool builtInIsEnough(String core, {required bool strongDevice}) =>
    strongDevice && (core == 'nds' || core == 'psp');

/// Gibioctets à partir desquels un téléphone est « puissant » pour les jeux.
const strongDeviceMemoryBytes = 6 * 1024 * 1024 * 1024 * 0.9; // 6 Go annoncés

/// Un appareil assez puissant pour la DS et la PSP intégrées. Pur, testé :
/// pas en marche allégée, pas une box TV, 8 cœurs et 6 Go au moins.
bool strongGameDevice({
  required bool light,
  required bool isTv,
  required int cpus,
  required Object? totalMem,
}) =>
    !light && !isTv && cpus >= 8 && totalMem is num && totalMem >= strongDeviceMemoryBytes;

/// Proposer d'installer l'émulateur de [core] ? Seulement en automatique,
/// s'il n'est pas déjà là, si VJOD ne suffit pas sur cet appareil, et une
/// seule fois par console. Pur, testé.
bool shouldSuggestEmulator(
  String core, {
  required String choice,
  required Set<String> installed,
  required bool strongDevice,
  required Set<String> alreadyAsked,
}) {
  if (choice != externalChoiceAuto || alreadyAsked.contains(core)) return false;
  if (!externalEmulatorsByCore.containsKey(core)) return false;
  if (builtInIsEnough(core, strongDevice: strongDevice)) return false;
  return pickExternalEmulator(core, choice, installed, strongDevice: strongDevice) == null;
}

/// Un fichier qu'un autre émulateur peut ouvrir seul : pas un .cue, .gdi ou
/// .m3u qui renvoie à d'autres fichiers à côté (un lien de partage ne donne
/// accès qu'à un seul fichier). Pur, testé.
bool externalCanOpen(String path) {
  final lower = path.toLowerCase();
  return !(lower.endsWith('.cue') || lower.endsWith('.gdi') || lower.endsWith('.m3u'));
}

/// Le pont vers Android, et ce qu'on sait déjà des paquets installés.
class ExternalEmulators {
  static const _channel = MethodChannel('org.moonfin.vjod/emulators');

  /// Les paquets installés, lus une fois par session (et après les réglages).
  static Set<String>? _installed;
  static Set<String>? get installedNow => _installed;

  static bool get supported => !kIsWeb && Platform.isAndroid;

  static List<String> get _allPackages => [
    for (final list in externalEmulatorsByCore.values)
      for (final e in list) ...e.packages,
  ];

  static Future<Set<String>> refresh() async {
    if (!supported) return _installed = const {};
    try {
      final found = await _channel.invokeListMethod<String>('installed', {'packages': _allPackages});
      return _installed = {...?found};
    } catch (e) {
      debugPrint('[Émulateurs] $e');
      return _installed = const {};
    }
  }

  static bool get strongDevice => strongGameDevice(
        light: VjodLight.on,
        isTv: PlatformDetection.isTV,
        cpus: Platform.numberOfProcessors,
        totalMem: PlatformDetection.deviceMemory['totalMem'],
      );

  static UserPreferences? get _prefs =>
      GetIt.instance.isRegistered<UserPreferences>() ? GetIt.instance<UserPreferences>() : null;

  static Map<String, String> get choices =>
      decodeExternalChoices(_prefs?.get(UserPreferences.vjodExternalEmulators) ?? '');

  static String choiceFor(String core) => choices[core] ?? externalChoiceAuto;

  static Future<void> setChoice(String core, String choice) async {
    final p = _prefs;
    if (p == null) return;
    final next = {...choices, core: choice};
    await p.set(UserPreferences.vjodExternalEmulators, encodeExternalChoices(next));
  }

  /// L'émulateur installé à utiliser pour [core], ou null (intégré).
  static Future<({ExternalEmulator emulator, String package})?> resolve(String core) async {
    if (!supported || !externalEmulatorsByCore.containsKey(core)) return null;
    final installed = _installed ?? await refresh();
    return pickExternalEmulator(core, choiceFor(core), installed, strongDevice: strongDevice);
  }

  /// La même chose sans attendre, d'après la dernière lecture.
  static ({ExternalEmulator emulator, String package})? resolvedNow(String core) {
    final installed = _installed;
    if (!supported || installed == null) return null;
    return pickExternalEmulator(core, choiceFor(core), installed, strongDevice: strongDevice);
  }

  /// VJOD 5.49 : l'émulateur à proposer d'installer (une seule fois par
  /// console), quand il ferait nettement mieux que VJOD ici. Null sinon.
  static ExternalEmulator? suggestionFor(String core) {
    final installed = _installed;
    if (!supported || installed == null) return null;
    if (!shouldSuggestEmulator(
      core,
      choice: choiceFor(core),
      installed: installed,
      strongDevice: strongDevice,
      alreadyAsked: (_prefs?.get(UserPreferences.vjodEmulatorSuggested) ?? '').split('|').toSet(),
    )) {
      return null;
    }
    return externalEmulatorsByCore[core]!.first;
  }

  static Future<void> markSuggested(String core) async {
    final p = _prefs;
    if (p == null) return;
    final asked = p.get(UserPreferences.vjodEmulatorSuggested).split('|').where((e) => e.isNotEmpty).toSet()..add(core);
    await p.set(UserPreferences.vjodEmulatorSuggested, asked.join('|'));
  }

  /// Ouvre [filePath] dans l'émulateur. Faux si Android a refusé.
  static Future<bool> launch(ExternalEmulator e, String package, String filePath) async {
    try {
      return await _channel.invokeMethod<bool>('launch', {
            'package': package,
            'activity': e.activity,
            'action': e.action,
            'path': filePath,
            'extraKey': e.via == ExternalRomVia.extra ? e.extraKey : null,
            'clearTask': e.clearTask,
          }) ??
          false;
    } catch (err) {
      debugPrint('[Émulateurs] lancement : $err');
      return false;
    }
  }

  /// Faux si rien ne s'est ouvert : ni Play Store, ni navigateur.
  static Future<bool> openStore(String package) async {
    try {
      return await _channel.invokeMethod<bool>('openStore', {
            'package': package,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }
}
