import 'dart:io';

import 'package:crypto/crypto.dart';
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
      _mark = File(p.join(saveDir, '$gameId.srm.vu'));

  final File _pile;
  final File _mark;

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
  /// ou enregistrée avec l'autre.
  Future<void> remember() async {
    try {
      await _mark.writeAsString(await _fingerprint(), flush: true);
    } catch (_) {
      // Au pire, la question est posée pour rien au prochain lancement.
    }
  }

  /// Vide quand le jeu n'a pas de pile.
  Future<String> _fingerprint() async => await _pile.exists()
      ? sha1.convert(await _pile.readAsBytes()).toString()
      : '';
}
