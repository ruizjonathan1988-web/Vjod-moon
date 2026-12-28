// Les consoles de Jeux : leur nom, leur groupe de tri, leur coque et leur
// icône, reconnus d'après tous les noms que donnent le serveur, RomM ou un
// dossier (snes, sfc, pce, md, genesis, saturn, mega-cd, ps1…).
import 'dart:ui' show Rect;

import 'package:server_core/server_core.dart';

import '../../data/services/games/local_game_thumbnails.dart';

/// Les groupes de consoles, dans l'ordre des filtres de Jeux.
enum GameFamily {
  eight('8 bits'),
  sixteen('16 bits'),
  sixtyFour('64 bits'),
  portable('Portable'),
  disc('À disques'),
  other('Autres');

  const GameFamily(this.label);

  final String label;
}

/// Une cartouche ou un boîtier : une image déjà percée, posée sur la jaquette.
class GameShell {
  /// Le nom de l'image dans `assets/coques/`, vide pour le boîtier simple.
  final String name;

  /// Largeur sur hauteur.
  final double ratio;

  /// La fenêtre où passe la jaquette, en parts de la coque.
  final Rect window;

  const GameShell(this.name, this.ratio, this.window);

  String get asset => 'assets/coques/$name.webp';

  /// Une console sans coque à elle : un boîtier simple, sans marque.
  static const plain = GameShell('', 0.72, Rect.fromLTWH(0.075, 0, 0.925, 1));

  static const d3do = GameShell('3do', 0.7389, Rect.fromLTWH(0.158, 0.0234, 0.819, 0.9533));
  static const atari2600 = GameShell('atari-2600', 0.8367, Rect.fromLTWH(0.0678, 0.1179, 0.8564, 0.8277));
  static const atari5200 = GameShell('atari-5200', 1.0411, Rect.fromLTWH(0.1338, 0.2922, 0.7325, 0.4726));
  static const atari7800 = GameShell('atari-7800', 0.8435, Rect.fromLTWH(0.086, 0.4127, 0.8253, 0.5283));
  static const atariJaguar = GameShell('atari-jaguar', 1.2362, Rect.fromLTWH(0.0807, 0.3045, 0.8365, 0.4751));
  static const atariLynx = GameShell('atari-lynx', 1.0348, Rect.fromLTWH(0.028, 0.2377, 0.9468, 0.6406));
  static const channelF = GameShell('channel-f', 0.8141, Rect.fromLTWH(0.1339, 0.2756, 0.7297, 0.5769));
  static const colecovision = GameShell('colecovision', 0.8514, Rect.fromLTWH(0.0873, 0.0811, 0.8201, 0.6914));
  static const dreamcast = GameShell('dreamcast', 1.1574, Rect.fromLTWH(0.119, 0.0231, 0.84, 0.9583));
  static const famicom = GameShell('famicom', 1.4599, Rect.fromLTWH(0.097, 0.2117, 0.806, 0.5051));
  static const gameCom = GameShell('game-com', 1.1312, Rect.fromLTWH(0.0866, 0.2958, 0.8306, 0.4729));
  static const gameGear = GameShell('game-gear', 0.957, Rect.fromLTWH(0.0731, 0.195, 0.8537, 0.609));
  static const gamecube = GameShell('gamecube', 0.709, Rect.fromLTWH(0.1114, 0.028, 0.8533, 0.944));
  static const gb = GameShell('gb', 0.866, Rect.fromLTWH(0.1328, 0.286, 0.7333, 0.577));
  static const gba = GameShell('gba', 1.7301, Rect.fromLTWH(0.139, 0.2336, 0.721, 0.6401));
  static const gbc = GameShell('gbc', 0.848, Rect.fromLTWH(0.1297, 0.319, 0.7406, 0.578));
  static const gizmondo = GameShell('gizmondo', 0.7736, Rect.fromLTWH(0.1016, 0.1415, 0.7927, 0.761));
  static const hucardPce = GameShell('hucard-pce', 0.643, Rect.fromLTWH(0.0404, 0.381, 0.9191, 0.541));
  static const intellivision = GameShell('intellivision', 0.8389, Rect.fromLTWH(0.072, 0.5235, 0.8533, 0.4251));
  static const leapster = GameShell('leapster', 1.622, Rect.fromLTWH(0.1262, 0.1339, 0.746, 0.7612));
  static const masterSystem = GameShell('master-system', 1.4045, Rect.fromLTWH(0.028, 0.3947, 0.947, 0.5772));
  static const megaCdPal = GameShell('mega-cd-pal', 1.1418, Rect.fromLTWH(0.1263, 0.0331, 0.824, 0.9362));
  static const megaDrive = GameShell('mega-drive', 1.5408, Rect.fromLTWH(0.148, 0.1002, 0.704, 0.7858));
  static const nGage = GameShell('n-gage', 0.7736, Rect.fromLTWH(0.1057, 0.1415, 0.7886, 0.761));
  static const n64 = GameShell('n64', 1.5456, Rect.fromLTWH(0.256, 0.0896, 0.488, 0.8238));
  static const nds = GameShell('nds', 0.961, Rect.fromLTWH(0.1041, 0.071, 0.7908, 0.79));
  static const neoGeoAes = GameShell('neo-geo-aes', 1.2576, Rect.fromLTWH(0.247, 0.048, 0.5, 0.4242));
  static const neoGeoCd = GameShell('neo-geo-cd', 1.1348, Rect.fromLTWH(0.125, 0.0355, 0.8313, 0.9291));
  static const neoGeoPocket = GameShell('neo-geo-pocket', 1.0897, Rect.fromLTWH(0.1118, 0.2436, 0.7765, 0.4808));
  static const nes = GameShell('nes', 0.934, Rect.fromLTWH(0.3983, 0.01, 0.4679, 0.675));
  static const pokemonMini = GameShell('pokemon-mini', 1.0545, Rect.fromLTWH(0.0862, 0.2727, 0.8276, 0.5818));
  static const psp = GameShell('psp', 0.578, Rect.fromLTWH(0.1211, 0.025, 0.8322, 0.95));
  static const psx = GameShell('psx', 1.1521, Rect.fromLTWH(0.119, 0.0242, 0.842, 0.9585));
  static const saturnPal = GameShell('saturn-pal', 0.7325, Rect.fromLTWH(0.1565, 0.017, 0.8348, 0.966));
  static const sega32x = GameShell('sega32x', 1.4178, Rect.fromLTWH(0.1703, 0.0993, 0.6582, 0.6216));
  static const sg1000 = GameShell('sg-1000', 1.203, Rect.fromLTWH(0.0951, 0.2362, 0.8083, 0.5314));
  static const snesPalSfc = GameShell('snes-pal-sfc', 1.4327, Rect.fromLTWH(0.093, 0.0831, 0.814, 0.4155));
  static const snesUs = GameShell('snes-us', 1.4535, Rect.fromLTWH(0.19, 0.0029, 0.621, 0.468));
  static const supergrafx = GameShell('supergrafx', 0.6562, Rect.fromLTWH(0.0601, 0.3344, 0.8822, 0.5789));
  static const vectrex = GameShell('vectrex', 0.9556, Rect.fromLTWH(0.0879, 0.4593, 0.8165, 0.4272));
  static const virtualBoy = GameShell('virtual-boy', 1.044, Rect.fromLTWH(0.1566, 0.1195, 0.6847, 0.5849));
  static const wonderswan = GameShell('wonderswan', 1.5806, Rect.fromLTWH(0.051, 0.1694, 0.898, 0.543));

  static const all = [d3do, atari2600, atari5200, atari7800, atariJaguar, atariLynx, channelF, colecovision, dreamcast, famicom, gameCom, gameGear, gamecube, gb, gba, gbc, gizmondo, hucardPce, intellivision, leapster, masterSystem, megaCdPal, megaDrive, nGage, n64, nds, neoGeoAes, neoGeoCd, neoGeoPocket, nes, pokemonMini, psp, psx, saturnPal, sega32x, sg1000, snesPalSfc, snesUs, supergrafx, vectrex, virtualBoy, wonderswan];
}

/// Une console connue de Jeux.
class VjodConsole {
  /// Le nom de son icône dans `assets/consoles/`.
  final String key;
  final String label;
  final GameFamily family;
  final GameShell shell;

  /// Ses noms, en minuscules, les tirets devenus des espaces.
  final String names;

  const VjodConsole(this.key, this.label, this.family, this.shell, this.names);

  String get icon => 'assets/consoles/$key.webp';
}

/// Dans l'ordre de la rangée des consoles.
const vjodConsoles = [
  VjodConsole('snes', 'Super Nintendo', GameFamily.sixteen, GameShell.snesPalSfc,
      r'super ?nintendo|super ?nes\b|super ?famicom|\bsnes|\bsfc\b|\bsfam\b'),
  VjodConsole('megadrive', 'Mega Drive', GameFamily.sixteen, GameShell.megaDrive,
      r'mega ?drive|genesis|\bsega ?md\b|\bmd\b|\bsmd\b'),
  VjodConsole('nes', 'NES', GameFamily.eight, GameShell.nes,
      r'nintendo entertainment|\bnes\b|nintendo ?nes\b|famicom|\bfds\b|\bfc\b'),
  VjodConsole('mastersystem', 'Master System', GameFamily.eight, GameShell.masterSystem,
      r'master ?system|\bsms\b|\bsega ?ms\b|mark ?iii'),
  VjodConsole('n64', 'Nintendo 64', GameFamily.sixtyFour, GameShell.n64, r'nintendo ?64|\bn64(dd)?\b|\b64dd\b'),
  VjodConsole('gb', 'Game Boy', GameFamily.portable, GameShell.gb, r'game ?boy|\bgb\b'),
  VjodConsole('gbc', 'Game Boy Color', GameFamily.portable, GameShell.gbc, r'game ?boy ?colou?r|\bgbc\b'),
  VjodConsole('gba', 'Game Boy Advance', GameFamily.portable, GameShell.gba, r'game ?boy ?advance|\bgba\b'),
  VjodConsole('psx', 'PlayStation', GameFamily.disc, GameShell.psx,
      r'play ?station( ?(1|one))?(?! ?([2-9]|portable|vita))\b|\bps ?(1|x|one)?\b(?! ?([2-9]|vita|portable|p\b))'),
  VjodConsole('pcengine', 'PC Engine', GameFamily.sixteen, GameShell.hucardPce,
      r'pc ?engine|turbo ?grafx|\bpce\b|\btg ?16\b'),
  VjodConsole('neogeo', 'Neo Geo', GameFamily.sixteen, GameShell.neoGeoAes, r'neo ?geo'),
  VjodConsole('sega32x', 'Mega Drive 32X', GameFamily.sixteen, GameShell.sega32x, r'32x\b'),
  VjodConsole('supergrafx', 'SuperGrafx', GameFamily.sixteen, GameShell.supergrafx, r'super ?grafx|\bsgx\b'),
  VjodConsole('atari2600', 'Atari 2600', GameFamily.eight, GameShell.atari2600,
      r'atari ?2600|atari ?vcs|^ ?\W* ?2600\b|\ba26\b'),
  VjodConsole('atari5200', 'Atari 5200', GameFamily.eight, GameShell.atari5200, r'atari ?5200|\ba52\b'),
  VjodConsole('atari7800', 'Atari 7800', GameFamily.eight, GameShell.atari7800, r'atari ?7800|\ba78\b'),
  VjodConsole('colecovision', 'ColecoVision', GameFamily.eight, GameShell.colecovision, r'coleco'),
  VjodConsole('intellivision', 'Intellivision', GameFamily.eight, GameShell.intellivision, r'intellivision'),
  VjodConsole('vectrex', 'Vectrex', GameFamily.eight, GameShell.vectrex, r'vectrex'),
  VjodConsole('channelf', 'Channel F', GameFamily.eight, GameShell.channelF, r'channel ?f\b'),
  VjodConsole('sg-1000', 'SG-1000', GameFamily.eight, GameShell.sg1000, r'\bsg ?1000'),
  VjodConsole('atarijaguar', 'Jaguar', GameFamily.sixtyFour, GameShell.atariJaguar, r'jaguar'),
  VjodConsole('gamegear', 'Game Gear', GameFamily.portable, GameShell.gameGear, r'game ?gear|\bgg\b|\bsega ?gg\b'),
  VjodConsole('atarilynx', 'Lynx', GameFamily.portable, GameShell.atariLynx, r'lynx'),
  VjodConsole('ngpc', 'Neo Geo Pocket', GameFamily.portable, GameShell.neoGeoPocket,
      r'neo ?geo ?pocket|\bngpc?\b'),
  VjodConsole('wonderswan', 'WonderSwan', GameFamily.portable, GameShell.wonderswan, r'wonder ?swan|\bwsc?\b'),
  VjodConsole('nds', 'Nintendo DS', GameFamily.portable, GameShell.nds, r'nintendo ?ds|\bnds\b|\bds\b'),
  VjodConsole('psp', 'PSP', GameFamily.portable, GameShell.psp, r'play ?station ?portable|\bpsp\b|\bps ?portable\b'),
  VjodConsole('virtualboy', 'Virtual Boy', GameFamily.portable, GameShell.virtualBoy, r'virtual ?boy|\bvb\b'),
  VjodConsole('pokemini', 'Pokémon Mini', GameFamily.portable, GameShell.pokemonMini, r'pok[eé](mon)? ?mini'),
  VjodConsole('gamecom', 'Game.com', GameFamily.portable, GameShell.gameCom, r'game[ .]?com\b'),
  VjodConsole('ngage', 'N-Gage', GameFamily.portable, GameShell.nGage, r'\bn ?gage'),
  VjodConsole('leapster', 'Leapster', GameFamily.portable, GameShell.leapster, r'leapster'),
  VjodConsole('gizmondo', 'Gizmondo', GameFamily.portable, GameShell.gizmondo, r'gizmondo'),
  VjodConsole('saturn', 'Saturn', GameFamily.disc, GameShell.saturnPal, r'saturn'),
  VjodConsole('megacd', 'Mega-CD', GameFamily.disc, GameShell.megaCdPal, r'mega ?cd|sega ?cd|\bscd\b'),
  VjodConsole('dreamcast', 'Dreamcast', GameFamily.disc, GameShell.dreamcast, r'dreamcast|\bdc\b'),
  VjodConsole('gamecube', 'GameCube', GameFamily.disc, GameShell.gamecube, r'game ?cube|\bngc\b|\bgcn?\b'),
  VjodConsole('3do', '3DO', GameFamily.disc, GameShell.d3do, r'3do'),
  VjodConsole('neogeocd', 'Neo Geo CD', GameFamily.disc, GameShell.neoGeoCd, r'neo ?geo ?cd'),
];

/// Les plus précis d'abord : un « Super Famicom » contient « Famicom », un
/// « Mega Drive 32X » contient « Mega Drive ».
const _specificFirst = [
  'neogeocd', 'megacd', 'psp', 'saturn', 'dreamcast', 'gamecube', '3do',
  'sega32x', 'supergrafx', 'ngpc', 'gba', 'gbc', 'virtualboy',
  'snes', 'n64', 'nds', 'sg-1000', 'mastersystem', 'gamegear',
];

final List<({RegExp names, VjodConsole console})> _matchers = () {
  int rank(VjodConsole c) {
    final i = _specificFirst.indexOf(c.key);
    return i < 0 ? _specificFirst.length : i;
  }

  final sorted = [for (final (i, c) in vjodConsoles.indexed) (i, c)]
    ..sort((a, b) {
      final byRank = rank(a.$2).compareTo(rank(b.$2));
      return byRank != 0 ? byRank : a.$1.compareTo(b.$1);
    });
  return [for (final (_, c) in sorted) (names: RegExp(c.names), console: c)];
}();

/// Des consoles à disques sans coque à elles.
final _otherDisc = RegExp(
  r'pc ?engine ?cd|turbo ?grafx ?(16 ?)?cd|\bpce ?cd\b|play ?station|\bps ?([2-9]|vita)\b|\bcd ?i\b|\bwii\b',
);

/// Une salle d'arcade n'est pas une Neo Geo de salon.
final _arcade = RegExp(r'arcade|\bmame\b|fbneo|final ?burn|\bfba\b|\bcps ?\d?\b|\bmvs\b');

final _cdEngine = RegExp(r'(engine|grafx|pce)( ?16)? ?cd');

String _textOf(String id, String name, String core) {
  final label = libretroThumbnailSystem(core)?.label ?? libretroThumbnailSystem(id)?.label ?? '';
  // « snes-1 », « sega_cd », « Mega-CD », « genesis-slash-megadrive ».
  return '$label | $name | $id'.toLowerCase().replaceAll(RegExp('[-_/]+'), ' ');
}

/// La console, d'après ses noms (celui du serveur, de RomM ou de l'appareil),
/// ou null si VJOD n'a pas de coque pour elle. Pur, testé.
VjodConsole? vjodConsoleOf({String id = '', String name = '', String core = ''}) =>
    // Demandé pour chaque console à chaque dessin de Jeux : lu une fois.
    _known.putIfAbsent((id, name, core), () => _read(id, name, core));

final Map<(String, String, String), VjodConsole?> _known = {};

VjodConsole? _read(String id, String name, String core) {
  // Le nom d'abord : un même émulateur sert plusieurs consoles (Game Boy et
  // Game Boy Color, Mega Drive et Mega-CD).
  final own = _textOf('', name, '');
  final known = _match(own);
  if (known != null || _arcade.hasMatch(own) || _cdEngine.hasMatch(own)) return known;
  return _match(_textOf(id, '', core));
}

VjodConsole? _match(String text) {
  if (_arcade.hasMatch(text) || _cdEngine.hasMatch(text)) return null;
  for (final m in _matchers) {
    if (m.names.hasMatch(text)) return m.console;
  }
  return null;
}

VjodConsole? vjodConsoleOfSystem(GameSystem s) => vjodConsoleOf(id: s.id, name: s.name, core: s.core);

/// Le groupe d'une console. Inconnue : « Autres », jamais un faux « 16 bits ».
/// Pur, testé.
GameFamily gameFamilyOf({String id = '', String name = '', String core = ''}) =>
    vjodConsoleOf(id: id, name: name, core: core)?.family ??
    _otherFamilies.putIfAbsent(
      (id, name, core),
      () => _otherDisc.hasMatch(_textOf(id, name, core)) ? GameFamily.disc : GameFamily.other,
    );

final Map<(String, String, String), GameFamily> _otherFamilies = {};

GameFamily gameFamilyOfSystem(GameSystem s) => gameFamilyOf(id: s.id, name: s.name, core: s.core);

final _american = RegExp(r'\((usa?|ntsc ?-?u)\)', caseSensitive: false);
final _japanese = RegExp(r'\((japan|jp|j)\)', caseSensitive: false);

/// La coque d'un jeu : celle de sa console, dans sa version américaine ou
/// japonaise quand elle avait une autre forme et que le fichier le dit.
/// Pur, testé.
GameShell gameShellOf(VjodConsole? console, {String system = '', String fileName = ''}) {
  if (console == null) return GameShell.plain;
  if (console.key == 'snes' && _american.hasMatch(fileName)) return GameShell.snesUs;
  if (console.key == 'nes') {
    final name = system.toLowerCase();
    if (name.contains('famicom') || _japanese.hasMatch(fileName)) return GameShell.famicom;
  }
  return console.shell;
}
