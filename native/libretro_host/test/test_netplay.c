// Tests du jeu en réseau à deux (lh_netplay) avec un faux émulateur : deux
// fils jouent la même partie à travers une vraie liaison TCP locale, et leurs
// états doivent être identiques à la fin. Affiche PASS ou FAIL.

#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#include "../lh_netplay.h"

static int g_failures;

#define CHECK(cond, msg)              \
  do {                                \
    if (cond) {                       \
      printf("  ok   %s\n", msg);     \
    } else {                          \
      printf("  FAIL %s\n", msg);     \
      g_failures++;                   \
    }                                 \
  } while (0)

static void msleep_frac(int us) {
  struct timespec ts = {0, (long)us * 1000L};
  nanosleep(&ts, NULL);
}

// L'état du faux émulateur : l'image et un cumul de toutes les manettes.
typedef struct {
  uint32_t frame;
  uint32_t acc;
} fake_state;

typedef struct {
  fake_state s;
  int fail_load;
} fake_emu;

static size_t fe_size(void *user) {
  (void)user;
  return sizeof(fake_state);
}
static int fe_save(void *user, void *dst, size_t size) {
  if (size < sizeof(fake_state)) return -1;
  memcpy(dst, &((fake_emu *)user)->s, sizeof(fake_state));
  return 0;
}
static int fe_load(void *user, const void *src, size_t size) {
  fake_emu *e = (fake_emu *)user;
  if (e->fail_load || size != sizeof(fake_state)) return -1;
  memcpy(&e->s, src, sizeof(fake_state));
  return 0;
}
static void fe_run(fake_emu *e, const lh_np_pad pads[2]) {
  e->s.acc = lh_np_crc32(e->s.acc, pads, sizeof(lh_np_pad) * 2);
  e->s.frame++;
}

static lh_np_ops ops_for(fake_emu *e) {
  lh_np_ops ops = {e, fe_size, fe_save, fe_load};
  return ops;
}

typedef struct {
  lh_np *np;
  fake_emu *emu;
  uint32_t until;
  int side;
  uint32_t corrupt_at;  // 0 = jamais
  int quit_at;          // 0 = jamais : quitte à cette image
  int result;           // 1 fini, -1 fin de partie
  int frame_mismatch;
} player;

static void *play(void *arg) {
  player *p = (player *)arg;
  uint32_t seed = 1234u + (uint32_t)p->side * 77u;
  for (long iter = 0; iter < 50000000L; iter++) {
    lh_np_status st;
    lh_np_get_status(p->np, &st);
    if (st.state == LH_NP_PLAYING && st.frame >= p->until) {
      p->result = 1;
      return NULL;
    }
    if (p->quit_at && st.state == LH_NP_PLAYING &&
        st.frame >= (uint32_t)p->quit_at) {
      p->result = 2;
      return NULL;
    }
    seed = seed * 1103515245u + 12345u;
    lh_np_pad local;
    memset(&local, 0, sizeof(local));
    local.buttons = (uint16_t)(seed >> 16);
    local.lx = (int16_t)(seed >> 8);
    local.r2 = (uint16_t)(seed & 0x7fff);
    lh_np_pad out[2];
    int r = lh_np_frame(p->np, &local, out);
    if (r < 0) {
      p->result = -1;
      return NULL;
    }
    if (r == 0) {
      msleep_frac(100);
      continue;
    }
    // L'émulateur doit être exactement à l'image que la partie fait tourner,
    // y compris juste après un recalage.
    lh_np_status after;
    lh_np_get_status(p->np, &after);
    if (p->emu->s.frame + 1 != after.frame) p->frame_mismatch++;
    fe_run(p->emu, out);
    if (p->corrupt_at && p->emu->s.frame == p->corrupt_at) {
      p->emu->s.acc ^= 0xdeadbeef;
      p->corrupt_at = 0;
    }
  }
  p->result = 0;
  return NULL;
}

static int next_port(void) {
  static int port;
  if (!port) port = 41000 + (int)(getpid() % 2000) * 3;
  return port++;
}

static void run_pair(player *host, player *guest) {
  pthread_t a, b;
  pthread_create(&a, NULL, play, host);
  pthread_create(&b, NULL, play, guest);
  pthread_join(a, NULL);
  pthread_join(b, NULL);
}

static void test_same_game(void) {
  printf("Partie à deux, même jeu\n");
  fake_emu he = {{0, 0}, 0}, ge = {{0, 0}, 0};
  // L'invité a déjà joué seul : l'état de l'hôte doit le remettre à zéro.
  ge.s.acc = 99;
  ge.s.frame = 0;
  int port = next_port();
  lh_np *h = lh_np_host(port, "123-abcd", 3, ops_for(&he));
  CHECK(h != NULL, "l'hôte ouvre son port");
  if (!h) return;
  lh_np *g = lh_np_join("127.0.0.1", port, "123-abcd", ops_for(&ge));
  CHECK(g != NULL, "l'invité se prépare");
  player hp = {h, &he, 2000, 0, 0, 0, 0, 0};
  player gp = {g, &ge, 2000, 1, 0, 0, 0, 0};
  run_pair(&hp, &gp);
  CHECK(hp.result == 1 && gp.result == 1, "les deux arrivent à l'image 2000");
  CHECK(he.s.frame == 2000 && ge.s.frame == 2000, "les émulateurs sont à 2000");
  CHECK(he.s.acc == ge.s.acc, "les deux parties sont identiques");
  CHECK(hp.frame_mismatch == 0 && gp.frame_mismatch == 0,
        "chaque image tourne une seule fois, dans l'ordre");
  lh_np_status hs, gs;
  lh_np_get_status(h, &hs);
  lh_np_get_status(g, &gs);
  CHECK(hs.is_host == 1 && gs.is_host == 0, "les rôles sont bons");
  CHECK(gs.delay == 3, "l'invité prend le délai de l'hôte");
  CHECK(hs.resyncs == 0 && gs.resyncs == 0, "aucun recalage nécessaire");
  lh_np_destroy(g);
  lh_np_destroy(h);
}

static void test_resync(void) {
  printf("Divergence puis recalage\n");
  fake_emu he = {{0, 0}, 0}, ge = {{0, 0}, 0};
  int port = next_port();
  lh_np *h = lh_np_host(port, "jeu", 2, ops_for(&he));
  lh_np *g = lh_np_join("127.0.0.1", port, "jeu", ops_for(&ge));
  if (!h || !g) {
    CHECK(0, "liaison ouverte");
    return;
  }
  uint32_t until = LH_NP_CHECK_EVERY * 4;
  player hp = {h, &he, until, 0, 0, 0, 0, 0};
  player gp = {g, &ge, until, 1, LH_NP_CHECK_EVERY + 50, 0, 0, 0};
  run_pair(&hp, &gp);
  lh_np_status hs, gs;
  lh_np_get_status(h, &hs);
  lh_np_get_status(g, &gs);
  CHECK(hp.result == 1 && gp.result == 1, "les deux vont au bout");
  CHECK(hs.resyncs >= 1 && gs.resyncs >= 1, "la divergence est recalée");
  CHECK(hs.checks_off == 0, "les empreintes restent actives");
  CHECK(he.s.acc == ge.s.acc && he.s.frame == ge.s.frame,
        "les deux parties sont de nouveau identiques");
  CHECK(hp.frame_mismatch == 0 && gp.frame_mismatch == 0,
        "après le recalage, l'émulateur est à la bonne image");
  lh_np_destroy(g);
  lh_np_destroy(h);
}

static void test_other_game(void) {
  printf("Pas le même jeu\n");
  fake_emu he = {{0, 0}, 0}, ge = {{0, 0}, 0};
  int port = next_port();
  lh_np *h = lh_np_host(port, "100-aaaa", 3, ops_for(&he));
  lh_np *g = lh_np_join("127.0.0.1", port, "100-bbbb", ops_for(&ge));
  player hp = {h, &he, 100, 0, 0, 0, 0, 0};
  player gp = {g, &ge, 100, 1, 0, 0, 0, 0};
  run_pair(&hp, &gp);
  lh_np_status hs, gs;
  lh_np_get_status(h, &hs);
  lh_np_get_status(g, &gs);
  CHECK(hp.result == -1 && gp.result == -1, "la partie à deux ne démarre pas");
  CHECK(gs.end_reason == LH_NP_END_OTHER_GAME, "l'invité sait que c'est un autre jeu");
  CHECK(hs.end_reason == LH_NP_END_OTHER_GAME, "l'hôte aussi");
  CHECK(he.s.frame == 0 && ge.s.frame == 0, "aucune image n'a tourné");
  lh_np_destroy(g);
  lh_np_destroy(h);
}

static void test_peer_left(void) {
  printf("L'ami quitte\n");
  fake_emu he = {{0, 0}, 0}, ge = {{0, 0}, 0};
  int port = next_port();
  lh_np *h = lh_np_host(port, "jeu", 3, ops_for(&he));
  lh_np *g = lh_np_join("127.0.0.1", port, "jeu", ops_for(&ge));
  player hp = {h, &he, 100000, 0, 0, 0, 0, 0};
  player gp = {g, &ge, 100000, 1, 0, 300, 0, 0};
  pthread_t a;
  pthread_create(&a, NULL, play, &hp);
  play(&gp);
  CHECK(gp.result == 2, "l'invité joue puis quitte");
  lh_np_destroy(g);
  pthread_join(a, NULL);
  lh_np_status hs;
  lh_np_get_status(h, &hs);
  CHECK(hp.result == -1 && hs.end_reason == LH_NP_END_PEER_LEFT,
        "l'hôte apprend que son ami est parti");
  lh_np_destroy(h);
}

static void test_state_refused(void) {
  printf("État de l'hôte illisible\n");
  fake_emu he = {{0, 0}, 0}, ge = {{0, 0}, 1};
  int port = next_port();
  lh_np *h = lh_np_host(port, "jeu", 3, ops_for(&he));
  lh_np *g = lh_np_join("127.0.0.1", port, "jeu", ops_for(&ge));
  player hp = {h, &he, 100, 0, 0, 0, 0, 0};
  player gp = {g, &ge, 100, 1, 0, 0, 0, 0};
  run_pair(&hp, &gp);
  lh_np_status hs, gs;
  lh_np_get_status(h, &hs);
  lh_np_get_status(g, &gs);
  CHECK(gs.end_reason == LH_NP_END_STATE_FAILED, "l'invité le signale");
  CHECK(hp.result == -1 && hs.end_reason == LH_NP_END_PEER_LEFT,
        "l'hôte apprend que la partie à deux est finie");
  lh_np_destroy(g);
  lh_np_destroy(h);
}

static void test_unreachable(void) {
  printf("Hôte injoignable\n");
  fake_emu ge = {{0, 0}, 0};
  int port = next_port();  // personne n'écoute
  lh_np *g = lh_np_join("127.0.0.1", port, "jeu", ops_for(&ge));
  CHECK(g != NULL, "l'invité se prépare");
  int r = 0;
  lh_np_pad pad, out[2];
  memset(&pad, 0, sizeof(pad));
  for (int i = 0; i < 20000 && r == 0; i++) {
    r = lh_np_frame(g, &pad, out);
    if (r == 0) msleep_frac(500);
  }
  lh_np_status gs;
  lh_np_get_status(g, &gs);
  CHECK(r == -1 && gs.end_reason == LH_NP_END_UNREACHABLE, "« injoignable »");
  lh_np_destroy(g);

  lh_np *bad = lh_np_join("adresse inexistante.invalid", port, "jeu", ops_for(&ge));
  r = bad ? lh_np_frame(bad, &pad, out) : -1;
  CHECK(r == -1, "une adresse inconnue échoue tout de suite");
  lh_np_destroy(bad);
}

static void test_content_id(const char *dir) {
  printf("Empreinte du fichier de jeu\n");
  char path[1024];
  snprintf(path, sizeof(path), "%s/np_jeu.bin", dir);
  FILE *f = fopen(path, "wb");
  if (!f) {
    CHECK(0, "fichier écrit");
    return;
  }
  for (int i = 0; i < 300000; i++) fputc(i * 7, f);
  fclose(f);
  char a[64], b[64], c[64];
  CHECK(lh_np_content_id(path, a, sizeof(a)) == 0, "empreinte calculée");
  lh_np_content_id(path, b, sizeof(b));
  CHECK(strcmp(a, b) == 0, "la même empreinte à chaque fois");
  CHECK(strncmp(a, "300000-", 7) == 0, "elle commence par la taille");
  f = fopen(path, "r+b");
  fseek(f, 1000, SEEK_SET);
  fputc(0x55, f);
  fclose(f);
  lh_np_content_id(path, c, sizeof(c));
  CHECK(strcmp(a, c) != 0, "un octet changé change l'empreinte");
  CHECK(lh_np_content_id("/chemin/inexistant", c, sizeof(c)) != 0,
        "un fichier absent échoue");
  remove(path);
}

int main(int argc, char **argv) {
  const char *dir = argc > 1 ? argv[1] : ".";
  test_content_id(dir);
  test_same_game();
  test_resync();
  test_other_game();
  test_peer_left();
  test_state_refused();
  test_unreachable();
  printf(g_failures ? "FAIL (%d)\n" : "PASS\n", g_failures);
  return g_failures ? 1 : 0;
}
