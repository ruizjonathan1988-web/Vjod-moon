import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

/// La pile d'un jeu (`<jeu>.srm`, ce que le joueur sauvegarde dans le jeu
/// lui-même), comparée à ce qu'elle était quand VJOD a repris ou enregistré une
/// sauvegarde pour la dernière fois sur cet appareil.
///
/// Reprendre une sauvegarde VJOD remet aussi la pile comme elle était alors. Si
/// le joueur a sauvegardé dans le jeu depuis, ce serait effacer sa partie la
/// plus récente sans le lui dire.
class GamePileMark {
  GamePileMark(String saveDir, String gameId)
    : _pile = File(p.join(saveDir, '$gameId.srm')),
      _mark = File(p.join(saveDir, '$gameId.srm.vu')),
      _refusal = File(p.join(saveDir, '$gameId.srm.non'));

  final File _pile;
  final File _mark;
  final File _refusal;

  /// La pile a changé depuis [remember]. Faux sans pile, ou si rien n'a encore
  /// été retenu : on ne sait pas laquelle est la plus récente.
  Future<bool> changed() async {
    try {
      final pile = await _fingerprint();
      if (pile.isEmpty || !await _mark.exists()) return false;
      return await _mark.readAsString() != pile;
    } catch (_) {
      return false;
    }
  }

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
  Future<String> _fingerprint() async => await _pile.exists()
      ? sha1.convert(await _pile.readAsBytes()).toString()
      : '';
}
