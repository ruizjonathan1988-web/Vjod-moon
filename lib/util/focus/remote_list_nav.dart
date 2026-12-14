// VJOD 5.33 : la télécommande dans les listes de Ma TV (chaînes, catégories,
// guide), comme sur une vraie télé.
//
// - Un appui sur Bas depuis la dernière ligne ramène à la première, et Haut
//   depuis la première va à la dernière.
// - Une touche gardée enfoncée défile sans s'arrêter, mais s'arrête au bout
//   de la liste au lieu de repartir du début (on ne se perd pas).
// - CH+ / CH− avancent d'une page, comme Avance / Retour rapide.
import 'package:flutter/services.dart';

import 'dpad_keys.dart';

/// Lignes sautées par une page dans les listes de Ma TV.
const remoteListPage = 8;

/// 1 pour une page vers le bas, -1 vers le haut, 0 si la touche ne pagine
/// pas. CH+ descend dans la liste (vers les numéros plus grands), comme il
/// passe à la chaîne suivante dans le lecteur.
int remoteListPageDirection(LogicalKeyboardKey key) {
  if (key == LogicalKeyboardKey.channelUp) return 1;
  if (key == LogicalKeyboardKey.channelDown) return -1;
  return key.pageDirection;
}

/// De combien de lignes bouge la touche [key] : ±1 pour Haut / Bas,
/// ±[remoteListPage] pour une touche de page, 0 sinon.
int remoteListDelta(LogicalKeyboardKey key) {
  if (key.isDownKey) return 1;
  if (key.isUpKey) return -1;
  return remoteListPageDirection(key) * remoteListPage;
}

/// La ligne où arrive la sélection, partie de [index], dans une liste de
/// [length] lignes. [held] : la touche est gardée enfoncée (répétition).
int remoteListStep(int index, int delta, int length, {required bool held}) {
  if (length <= 0) return 0;
  final last = length - 1;
  final from = index.clamp(0, last);
  final to = from + delta;
  // Un seul appui au bout de la liste : on fait le tour.
  if (!held && (delta == 1 || delta == -1)) {
    if (to > last) return 0;
    if (to < 0) return last;
  }
  return to.clamp(0, last);
}

/// Raccourci pour un évènement clavier : la nouvelle ligne, ou null si la
/// touche ne déplace pas la sélection.
int? remoteListMove(KeyEvent event, int index, int length) {
  final delta = remoteListDelta(event.logicalKey);
  if (delta == 0) return null;
  return remoteListStep(index, delta, length, held: event is KeyRepeatEvent);
}
