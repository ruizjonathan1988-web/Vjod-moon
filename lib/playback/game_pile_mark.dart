import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'game_cards.dart';

/// La pile d'un jeu, à côté de la sauvegarde VJOD : voir [GamePileMark.news].
enum GamePileNews {
  /// Pas de pile, ou la même que lors de la dernière sauvegarde VJOD.
  none,

  /// Le joueur a sauvegardé dans le jeu depuis.
  changed,

  /// Il y en a une, et rien ne dit laquelle est la plus récente.
  unknown,
}

/// L'émulateur DS range la pile lui-même, sous le nom du fichier du jeu, et
/// deux à trois secondes après : VJOD n'en écrit pas pour lui.
bool writesOwnPile(String coreId) => coreId == 'melonds';

/// Où l'émulateur range la pile d'un jeu, et sa marque.
class GamePilePlace {
  const GamePilePlace._(this.saveDir, this.saveId, this.mark);

  /// Le dossier et le nom à donner au moteur.
  final String saveDir;
  final String saveId;
  final GamePileMark mark;

  /// Chaque profil ([owner]) a sa pile, comme il a sa sauvegarde VJOD : sinon
  /// reprendre celle de l'un efface la partie de l'autre. Celle d'avant, commune
  /// à tous, est copiée la première fois, avec ce que VJOD en avait retenu :
  /// personne ne perd la sienne, ni ne répond deux fois à la même question.
  ///
  /// La Dreamcast, la GameCube et la PSP rangent leurs cartes elles-mêmes : voir
  /// [prepareGameCards], qui a besoin de [systemDir] et, pour la Dreamcast, du
  /// réglage [cardOption] enregistré jusqu'ici. [fresh] : un match, qui ne
  /// reprend la carte de personne.
  static Future<GamePilePlace> prepare({
    required String saveDir,
    required String gameId,
    required String owner,
    required String coreId,
    required String contentPath,
    String? systemDir,
    String? cardOption,
    bool fresh = false,
  }) async {
    final own = writesOwnPile(coreId);
    final ownName = '${p.basenameWithoutExtension(contentPath)}.sav';
    // Un numéro de jeu qui sort du dossier : le moteur le refuse ensuite.
    final safe = !gameId.contains(RegExp(r'[/\\]')) && !gameId.contains('..');
    if (safe && keepsOwnCards(coreId)) {
      final dir = await prepareGameCards(
        saveDir: saveDir,
        systemDir: systemDir,
        gameId: gameId,
        owner: owner,
        coreId: coreId,
        contentPath: contentPath,
        cardOption: cardOption,
        fresh: fresh,
      );
      final id = owner.isEmpty ? gameId : '$gameId--$owner';
      return GamePilePlace._(
        dir,
        id,
        // Les sauvegardes VJOD de la GameCube et de la PSP ne touchent pas à la
        // carte : rien à comparer. Celles de la Dreamcast la contiennent.
        GamePileMark(dir, id, cards: cardInSaveState(coreId)),
      );
    }
    if (owner.isEmpty || !safe) {
      return GamePilePlace._(
        saveDir,
        gameId,
        GamePileMark(
          saveDir,
          gameId,
          pile: own ? File(p.join(saveDir, ownName)) : null,
        ),
      );
    }
    final id = '$gameId--$owner';
    if (!own) {
      // La pile en dernier : tant qu'elle manque, tout se recopie.
      if (!await File(p.join(saveDir, '$id.srm')).exists()) {
        for (final end in ['.srm.vu', '.srm.non', '.srm']) {
          await adoptSave(
            File(p.join(saveDir, '$gameId$end')),
            File(p.join(saveDir, '$id$end')),
          );
        }
      }
      return GamePilePlace._(saveDir, id, GamePileMark(saveDir, id));
    }
    // Le nom ne se choisit pas : un dossier par profil. Pas par jeu : la pile
    // suivrait son numéro, qui change quand le jeu est rajouté au serveur.
    final dir = p.join(saveDir, 'piles--$owner');
    await Directory(dir).create(recursive: true);
    final pile = File(p.join(dir, ownName));
    await adoptSave(File(p.join(saveDir, ownName)), pile);
    return GamePilePlace._(dir, id, GamePileMark(dir, id, pile: pile));
  }
}

/// La pile d'un jeu (`<jeu>.srm`, ce que le joueur sauvegarde dans le jeu
/// lui-même), comparée à ce qu'elle était quand VJOD a repris ou enregistré une
/// sauvegarde pour la dernière fois sur cet appareil.
///
/// Reprendre une sauvegarde VJOD remet aussi la pile comme elle était alors. Si
/// le joueur a sauvegardé dans le jeu depuis, ce serait effacer sa partie la
/// plus récente sans le lui dire.
class GamePileMark {
  /// [pile] : le fichier du jeu quand l'émulateur l'écrit lui-même (voir
  /// [writesOwnPile]), sinon celui que VJOD écrit pour lui. [cards] : la pile,
  /// ce sont les cartes mémoire Dreamcast rangées dans [saveDir].
  GamePileMark(String saveDir, String gameId, {File? pile, bool cards = false})
    : _cards = cards ? Directory(saveDir) : null,
      _pile = pile ?? File(p.join(saveDir, '$gameId.srm')),
      _mark = File(p.join(saveDir, '$gameId.srm.vu')),
      _refusal = File(p.join(saveDir, '$gameId.srm.non'));

  final Directory? _cards;
  final File _pile;
  final File _mark;
  final File _refusal;

  /// Ce que reprendre la sauvegarde VJOD ferait perdre de la pile. Dans le
  /// doute, on le demande au joueur : elle n'existe nulle part ailleurs.
  Future<GamePileNews> news() async {
    try {
      final pile = await _read();
      if (pile == null || _isBlank(pile)) return GamePileNews.none;
      // Jamais retenue ici : la sauvegarde VJOD vient d'un autre appareil, ou
      // d'une version de VJOD qui ne retenait rien.
      if (!await _mark.exists()) return GamePileNews.unknown;
      return await _mark.readAsString() == _sha1(pile)
          ? GamePileNews.none
          : GamePileNews.changed;
    } catch (_) {
      return GamePileNews.unknown;
    }
  }

  /// Une cartouche neuve : le jeu n'y a encore rien écrit.
  static bool _isBlank(Uint8List pile) =>
      pile.isEmpty || pile.every((byte) => byte == pile.first);

  /// La pile et la sauvegarde VJOD vont ensemble : l'une vient d'être reprise
  /// ou enregistrée avec l'autre. [seen] : la pile d'alors (voir [current]),
  /// quand le jeu a pu continuer entre-temps.
  Future<void> remember({String? seen}) async {
    try {
      await _mark.writeAsString(seen ?? await _fingerprint(), flush: true);
      if (await _refusal.exists()) await _refusal.delete();
    } catch (_) {
      // Au pire, la question est posée pour rien au prochain lancement.
    }
  }

  /// Quand la pile a été écrite. Null sans pile, ou si on ne peut pas le savoir.
  Future<DateTime?> writtenAt() async {
    try {
      return await _pile.exists() ? await _pile.lastModified() : null;
    } catch (_) {
      return null;
    }
  }

  /// L'empreinte de la pile à cet instant, pour [remember]. Null si elle ne se
  /// lit pas.
  Future<String?> current() async {
    try {
      return await _fingerprint();
    } catch (_) {
      return null;
    }
  }

  /// Le joueur a préféré la pile du jeu à [save], la sauvegarde VJOD. La marque,
  /// elle, ne bouge pas : la retenir ferait reprendre [save] au lancement
  /// suivant, par-dessus la pile qu'il vient de choisir.
  Future<void> refuse(Uint8List save) async {
    try {
      await _refusal.writeAsString(await _digest(save), flush: true);
    } catch (_) {
      // Au pire, la question revient.
    }
  }

  /// Il a déjà répondu pour cette sauvegarde-là. Une autre (faite ici ou sur un
  /// autre appareil) mérite une nouvelle question.
  Future<bool> hasRefused(Uint8List save) async {
    try {
      return await _refusal.exists() &&
          await _refusal.readAsString() == await _digest(save);
    } catch (_) {
      return false;
    }
  }

  /// Une sauvegarde de Nintendo 64 pèse 16 Mo : pas sur le fil de l'écran.
  static Future<String> _digest(Uint8List save) async =>
      save.length > 512 * 1024 ? compute(_sha1, save) : _sha1(save);

  static String _sha1(Uint8List bytes) => sha1.convert(bytes).toString();

  /// Vide quand le jeu n'a pas de pile.
  Future<String> _fingerprint() async {
    final pile = await _read();
    return pile == null ? '' : _sha1(pile);
  }

  /// Null quand le jeu n'a pas de pile.
  Future<Uint8List?> _read() async {
    final cards = _cards;
    if (cards != null) return readGameCards(cards);
    return await _pile.exists() ? await _pile.readAsBytes() : null;
  }
}
