// VJOD : saut d'images automatique pour les petits appareils (box Android).
//
// Quand l'appareil n'arrive plus à calculer une image dans le temps d'une
// image (16,7 ms à 60 images par seconde), la boucle prend du retard : le son
// grésille et le jeu ralentit. Plutôt que de ralentir, on saute l'affichage
// d'une image de temps en temps : le cœur calcule toujours la partie (rien
// n'est perdu, le son reste continu), mais ne dessine pas l'image. Les cœurs
// qui lisent RETRO_ENVIRONMENT_GET_AUDIO_VIDEO_ENABLE économisent alors tout
// le dessin ; pour les autres, l'hôte économise au moins la copie de l'image.
//
// Tout est ici sans horloge ni fil, pour être testé seul
// (test/test_frameskip.c).

#ifndef LH_FRAMESKIP_H
#define LH_FRAMESKIP_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
  // Retard accumulé, en nanosecondes, plafonné à quelques images.
  uint64_t debt_ns;
  // Images sautées d'affilée.
  int consecutive;
} lh_frameskip_state;

// Après une image qui a demandé [work_ns] de calcul pour un budget de
// [frame_ns], dit si la suivante doit être sautée (1) ou affichée (0).
// [max_skips] est le nombre maximal d'images sautées d'affilée ; 0 coupe le
// saut d'images. Une image sur (max_skips + 1) au moins reste toujours
// affichée, pour que le jeu ne se fige jamais à l'écran.
static inline int lh_frameskip_step(lh_frameskip_state *s, uint64_t work_ns,
                                    uint64_t frame_ns, int max_skips) {
  if (!s || frame_ns == 0) return 0;
  if (work_ns > frame_ns) {
    s->debt_ns += work_ns - frame_ns;
  } else {
    uint64_t spare = frame_ns - work_ns;
    s->debt_ns = s->debt_ns > spare ? s->debt_ns - spare : 0;
  }
  // Un gros à-coup isolé (chargement, sauvegarde) ne doit pas faire sauter
  // une rafale d'images : le retard compte au plus quatre images.
  if (s->debt_ns > 4 * frame_ns) s->debt_ns = 4 * frame_ns;
  if (max_skips <= 0) {
    s->consecutive = 0;
    return 0;
  }
  // En retard d'au moins une demi-image : on saute la suivante.
  if (s->debt_ns * 2 > frame_ns && s->consecutive < max_skips) {
    s->consecutive++;
    return 1;
  }
  s->consecutive = 0;
  return 0;
}

// Remet l'état à zéro (pause, avance rapide, partie à deux, rechargement).
static inline void lh_frameskip_reset(lh_frameskip_state *s) {
  if (!s) return;
  s->debt_ns = 0;
  s->consecutive = 0;
}

#ifdef __cplusplus
}
#endif

#endif  // LH_FRAMESKIP_H
