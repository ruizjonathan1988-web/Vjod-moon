// Tests du saut d'images automatique (lh_frameskip.h). Affiche PASS ou FAIL.

#include <stdio.h>

#include "../lh_frameskip.h"

static int g_failures;

#define CHECK(cond, msg)          \
  do {                            \
    if (cond) {                   \
      printf("  ok   %s\n", msg); \
    } else {                      \
      printf("  FAIL %s\n", msg); \
      g_failures++;               \
    }                             \
  } while (0)

#define FRAME 16666667ull

int main(void) {
  lh_frameskip_state s = {0};

  // 1. Un appareil qui tient la cadence ne saute jamais d'image.
  int skipped = 0;
  for (int i = 0; i < 600; i++) skipped += lh_frameskip_step(&s, FRAME / 2, FRAME, 3);
  CHECK(skipped == 0, "1. a l'heure : aucune image sautee");

  // 2. Saut coupe (0) : jamais de saut, meme tres en retard.
  lh_frameskip_reset(&s);
  skipped = 0;
  for (int i = 0; i < 100; i++) skipped += lh_frameskip_step(&s, FRAME * 3, FRAME, 0);
  CHECK(skipped == 0, "2. saut coupe : aucune image sautee");

  // 3. Tres en retard : jamais plus de max images sautees d'affilee, et une
  // image affichee entre deux rafales.
  lh_frameskip_reset(&s);
  int run = 0, worst = 0, shown = 0;
  for (int i = 0; i < 300; i++) {
    if (lh_frameskip_step(&s, FRAME * 2, FRAME, 3)) {
      run++;
      if (run > worst) worst = run;
    } else {
      run = 0;
      shown++;
    }
  }
  CHECK(worst == 3, "3. au plus 3 images sautees d'affilee");
  CHECK(shown >= 300 / 4, "3. au moins une image sur quatre affichee");

  // 4. Un a-coup isole (chargement de 1 s) ne declenche qu'une courte rafale.
  lh_frameskip_reset(&s);
  lh_frameskip_step(&s, 1000000000ull, FRAME, 3);
  skipped = 0;
  for (int i = 0; i < 60; i++) skipped += lh_frameskip_step(&s, FRAME / 2, FRAME, 3);
  CHECK(skipped > 0 && skipped <= 8, "4. a-coup isole : rafale courte puis plus rien");

  // 5. Un peu lent (10 % de trop) : on saute de temps en temps, sans plus.
  lh_frameskip_reset(&s);
  skipped = 0;
  int skip_now = 0;
  for (int i = 0; i < 600; i++) {
    // Une image sautee coute moins cher a calculer (pas de dessin).
    uint64_t work = skip_now ? (FRAME * 6) / 10 : (FRAME * 11) / 10;
    skip_now = lh_frameskip_step(&s, work, FRAME, 3);
    skipped += skip_now;
  }
  CHECK(skipped > 0 && skipped < 600 / 2, "5. un peu lent : quelques sauts");

  // 6. Sans etat ou budget nul : rien ne casse.
  CHECK(lh_frameskip_step(NULL, FRAME, FRAME, 3) == 0, "6. etat absent");
  CHECK(lh_frameskip_step(&s, FRAME, 0, 3) == 0, "6. budget nul");

  printf(g_failures ? "FAIL (%d)\n" : "PASS\n", g_failures);
  return g_failures ? 1 : 0;
}
