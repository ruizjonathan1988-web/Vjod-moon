// Tests du jeu en réseau (lh_netplay) avec un faux émulateur : deux à quatre
// fils jouent la même partie à travers de vraies liaisons TCP locales, et
// leurs états doivent être identiques à la fin. Affiche PASS ou FAIL.

#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <sys/socket.h>

#include "../lh_netplay.h"

static int g_failures;

static int count_ports(int mask) {
  int n = 0;
  for (; mask; mask &= mask - 1) n++;
  return n;
}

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
static void fe_run(fake_emu *e, const lh_np_pad pads[LH_NP_MAX_PLAYERS]) {
  e->s.acc = lh_np_crc32(e->s.acc, pads, sizeof(lh_np_pad) * LH_NP_MAX_PLAYERS);
  e->s.frame++;
}

static lh_np_ops ops_for(fake_emu *e) {
  lh_np_ops ops = {e, fe_size, fe_save, fe_load, NULL, NULL};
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
  int players;          // joueurs sur cet appareil (0 = 1)
  uint32_t more_at;     // à cette image, un joueur de plus (0 = jamais)
  int ran;              // images jouées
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
    if (p->more_at && st.state == LH_NP_PLAYING && st.frame >= p->more_at) {
      p->players = (p->players ? p->players : 1) + 1;
      p->more_at = 0;
    }
    int n = p->players ? p->players : 1;
    lh_np_set_players(p->np, n);
    lh_np_pad local[LH_NP_MAX_PLAYERS];
    memset(local, 0, sizeof(local));
    for (int i = 0; i < n; i++) {
      seed = seed * 1103515245u + 12345u;
      local[i].buttons = (uint16_t)(seed >> 16);
      local[i].lx = (int16_t)(seed >> 8);
      local[i].r2 = (uint16_t)(seed & 0x7fff);
    }
    lh_np_pad out[LH_NP_MAX_PLAYERS];
    int r = lh_np_frame(p->np, local, out);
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
    p->ran++;
    if (p->corrupt_at && p->emu->s.frame == p->corrupt_at) {
      p->emu->s.acc ^= 0xdeadbeef;
      p->corrupt_at = 0;
    }
  }
  p->result = 0;
  return NULL;
}

// Sous 32768 : au-dessus, Linux prête les ports aux connexions sortantes, et
// l'hôte trouvait parfois le sien déjà pris.
static int next_port(void) {
  static int port;
  if (!port) port = 20000 + (int)(getpid() % 600) * 20;
  return port++;
}

static void run_pair(player *host, player *guest) {
  pthread_t a, b;
  pthread_create(&a, NULL, play, host);
  pthread_create(&b, NULL, play, guest);
  pthread_join(a, NULL);
  pthread_join(b, NULL);
}

static void run_all(player **players, int n) {
  pthread_t t[LH_NP_MAX_PLAYERS];
  for (int i = 0; i < n; i++) pthread_create(&t[i], NULL, play, players[i]);
  for (int i = 0; i < n; i++) pthread_join(t[i], NULL);
}

// Fait tourner l'hôte en pause (sans manette) jusqu'à ce que [g] finisse.
static int pump_until_end(lh_np *h, lh_np *g) {
  lh_np_pad pad[LH_NP_MAX_PLAYERS], out[LH_NP_MAX_PLAYERS];
  memset(pad, 0, sizeof(pad));
  for (int i = 0; i < 40000; i++) {
    lh_np_frame(h, NULL, out);
    if (lh_np_frame(g, pad, out) < 0) return 1;
    msleep_frac(250);
  }
  return 0;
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
  player hp = {h, &he, 2000, 0, 0, 0, 0, 0, 0, 0, 0};
  player gp = {g, &ge, 2000, 1, 0, 0, 0, 0, 0, 0, 0};
  run_pair(&hp, &gp);
  if (hp.result != 1 || gp.result != 1) {
    lh_np_status x, y;
    lh_np_get_status(h, &x);
    lh_np_get_status(g, &y);
    printf("  résultats %d %d, images %u %u, raisons %d %d\n", hp.result,
           gp.result, he.s.frame, ge.s.frame, x.end_reason, y.end_reason);
  }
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
  player hp = {h, &he, until, 0, 0, 0, 0, 0, 0, 0, 0};
  player gp = {g, &ge, until, 1, LH_NP_CHECK_EVERY + 50, 0, 0, 0, 0, 0, 0};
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
  int ended = pump_until_end(h, g);
  // L'hôte, lui, reste ouvert : quelques tours pour voir qu'il attend.
  int host_frames = 0;
  for (int i = 0; i < 200; i++) {
    lh_np_pad pad[LH_NP_MAX_PLAYERS], out[LH_NP_MAX_PLAYERS];
    memset(pad, 0, sizeof(pad));
    if (lh_np_frame(h, pad, out) != 0) host_frames++;
    msleep_frac(500);
  }
  lh_np_status hs, gs;
  lh_np_get_status(h, &hs);
  lh_np_get_status(g, &gs);
  CHECK(ended, "la partie en réseau ne démarre pas");
  CHECK(gs.end_reason == LH_NP_END_OTHER_GAME, "l'invité sait que c'est un autre jeu");
  CHECK(host_frames == 0 && hs.state == LH_NP_WAITING,
        "l'hôte attend toujours un invité du bon jeu");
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
  player hp = {h, &he, 100000, 0, 0, 0, 0, 0, 0, 0, 0};
  player gp = {g, &ge, 100000, 1, 0, 300, 0, 0, 0, 0, 0};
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
  player hp = {h, &he, 100, 0, 0, 0, 0, 0, 0, 0, 0};
  player gp = {g, &ge, 100, 1, 0, 0, 0, 0, 0, 0, 0};
  run_pair(&hp, &gp);
  lh_np_status hs, gs;
  lh_np_get_status(h, &hs);
  lh_np_get_status(g, &gs);
  CHECK(gs.end_reason == LH_NP_END_STATE_FAILED, "l'invité le signale");
  CHECK(hp.result == -1 && hs.end_reason == LH_NP_END_PEER_LEFT,
        "l'hôte apprend que la partie en réseau est finie");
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
  lh_np_pad pad, out[LH_NP_MAX_PLAYERS];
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

static void test_four_players(void) {
  printf("Quatre joueurs sur trois appareils, puis un de trop\n");
  fake_emu he = {{0, 0}, 0}, ae = {{0, 0}, 0}, be = {{0, 0}, 0};
  int port = next_port();
  lh_np *h = lh_np_host(port, "jeu4", 3, ops_for(&he));
  lh_np *a = lh_np_join("127.0.0.1", port, "jeu4", ops_for(&ae));
  lh_np *b = lh_np_join("127.0.0.1", port, "jeu4", ops_for(&be));
  if (!h || !a || !b) {
    CHECK(0, "liaisons ouvertes");
    return;
  }
  uint32_t until = 3000;
  player hp = {h, &he, until, 0, 0, 0, 0, 0, 1, 0, 0};
  player ap = {a, &ae, until, 1, 0, 0, 0, 0, 2, 0, 0};  // deux joueurs chez lui
  player bp = {b, &be, until, 2, 0, 0, 0, 0, 1, 0, 0};
  player *all[] = {&hp, &ap, &bp};
  run_all(all, 3);
  CHECK(hp.result == 1 && ap.result == 1 && bp.result == 1,
        "les trois appareils vont au bout");
  CHECK(he.s.acc == ae.s.acc && he.s.acc == be.s.acc,
        "les trois parties sont identiques");
  CHECK(he.s.frame == until && ae.s.frame == until && be.s.frame == until,
        "les émulateurs sont à la même image");
  CHECK(hp.frame_mismatch == 0 && ap.frame_mismatch == 0 &&
            bp.frame_mismatch == 0,
        "chaque image tourne une seule fois, dans l'ordre");
  lh_np_status hs, as, bs;
  lh_np_get_status(h, &hs);
  lh_np_get_status(a, &as);
  lh_np_get_status(b, &bs);
  CHECK(hs.my_ports == 1, "l'hôte est le joueur 1");
  CHECK(count_ports(as.my_ports) == 2 && count_ports(bs.my_ports) == 1,
        "chacun a autant de places que de joueurs");
  CHECK((hs.my_ports | as.my_ports | bs.my_ports) == 0xF &&
            (hs.my_ports & as.my_ports) == 0 && (hs.my_ports & bs.my_ports) == 0 &&
            (as.my_ports & bs.my_ports) == 0,
        "les quatre places sont distribuées sans doublon");
  CHECK(hs.used_ports == 0xF && as.used_ports == 0xF && bs.used_ports == 0xF,
        "tout le monde voit quatre joueurs");
  CHECK(hs.devices == 3 && as.devices == 3, "trois appareils dans la partie");

  fake_emu ce = {{0, 0}, 0};
  lh_np *c = lh_np_join("127.0.0.1", port, "jeu4", ops_for(&ce));
  CHECK(c && pump_until_end(h, c), "un appareil de trop ne rentre pas");
  lh_np_status cs;
  lh_np_get_status(c, &cs);
  CHECK(cs.end_reason == LH_NP_END_FULL, "il apprend que la partie est complète");
  lh_np_get_status(h, &hs);
  CHECK(hs.state == LH_NP_PLAYING, "la partie des autres continue");
  lh_np_destroy(c);
  lh_np_destroy(b);
  lh_np_destroy(a);
  lh_np_destroy(h);
}

static void test_one_leaves(void) {
  printf("Un invité quitte, les autres continuent\n");
  fake_emu he = {{0, 0}, 0}, ae = {{0, 0}, 0}, be = {{0, 0}, 0};
  int port = next_port();
  lh_np *h = lh_np_host(port, "jeu", 3, ops_for(&he));
  lh_np *a = lh_np_join("127.0.0.1", port, "jeu", ops_for(&ae));
  lh_np *b = lh_np_join("127.0.0.1", port, "jeu", ops_for(&be));
  if (!h || !a || !b) {
    CHECK(0, "liaisons ouvertes");
    return;
  }
  player hp = {h, &he, 2000, 0, 0, 0, 0, 0, 0, 0, 0};
  player ap = {a, &ae, 2000, 1, 0, 0, 0, 0, 0, 0, 0};
  player bp = {b, &be, 2000, 2, 0, 500, 0, 0, 0, 0, 0};
  pthread_t t[2];
  pthread_create(&t[0], NULL, play, &hp);
  pthread_create(&t[1], NULL, play, &ap);
  play(&bp);
  CHECK(bp.result == 2, "le troisième joue puis s'en va");
  lh_np_destroy(b);
  pthread_join(t[0], NULL);
  pthread_join(t[1], NULL);
  CHECK(hp.result == 1 && ap.result == 1, "l'hôte et l'autre invité vont au bout");
  CHECK(he.s.acc == ae.s.acc && he.s.frame == ae.s.frame,
        "leurs parties restent identiques");
  lh_np_status hs, as;
  lh_np_get_status(h, &hs);
  lh_np_get_status(a, &as);
  CHECK(hs.devices == 2 && as.devices == 2, "il reste deux appareils");
  CHECK(count_ports(hs.used_ports) == 2, "la place du parti est libre");
  lh_np_destroy(a);
  lh_np_destroy(h);
}

static void test_player_added(void) {
  printf("Un joueur de plus en cours de partie\n");
  fake_emu he = {{0, 0}, 0}, ge = {{0, 0}, 0};
  int port = next_port();
  lh_np *h = lh_np_host(port, "jeu", 3, ops_for(&he));
  lh_np *g = lh_np_join("127.0.0.1", port, "jeu", ops_for(&ge));
  if (!h || !g) {
    CHECK(0, "liaisons ouvertes");
    return;
  }
  player hp = {h, &he, 1500, 0, 0, 0, 0, 0, 0, 700, 0};
  player gp = {g, &ge, 1500, 1, 0, 0, 0, 0, 0, 400, 0};
  run_pair(&hp, &gp);
  CHECK(hp.result == 1 && gp.result == 1, "les deux vont au bout");
  CHECK(he.s.acc == ge.s.acc, "les deux parties sont identiques");
  CHECK(hp.frame_mismatch == 0 && gp.frame_mismatch == 0,
        "aucune image sautée ni rejouée");
  lh_np_status hs, gs;
  lh_np_get_status(h, &hs);
  lh_np_get_status(g, &gs);
  CHECK(count_ports(hs.my_ports) == 2 && count_ports(gs.my_ports) == 2,
        "chacun a reçu une deuxième place");
  CHECK(hs.used_ports == 0xF && gs.used_ports == 0xF, "quatre joueurs en tout");
  lh_np_destroy(g);
  lh_np_destroy(h);
}

static void test_late_join(void) {
  printf("Un invité arrive en cours de partie\n");
  fake_emu he = {{0, 0}, 0}, ae = {{0, 0}, 0}, be = {{0, 0}, 0};
  // Le retardataire a déjà joué seul : l'état de l'hôte doit le recaler.
  be.s.acc = 42;
  be.s.frame = 7;
  int port = next_port();
  lh_np *h = lh_np_host(port, "jeu", 3, ops_for(&he));
  lh_np *a = lh_np_join("127.0.0.1", port, "jeu", ops_for(&ae));
  if (!h || !a) {
    CHECK(0, "liaisons ouvertes");
    return;
  }
  player hp = {h, &he, 2500, 0, 0, 0, 0, 0, 0, 0, 0};
  player ap = {a, &ae, 2500, 1, 0, 0, 0, 0, 0, 0, 0};
  pthread_t t[2];
  pthread_create(&t[0], NULL, play, &hp);
  pthread_create(&t[1], NULL, play, &ap);
  for (int i = 0; i < 100000; i++) {
    lh_np_status st;
    lh_np_get_status(h, &st);
    if (st.frame >= 400) break;
    msleep_frac(200);
  }
  lh_np *b = lh_np_join("127.0.0.1", port, "jeu", ops_for(&be));
  player bp = {b, &be, 2500, 2, 0, 0, 0, 0, 0, 0, 0};
  play(&bp);
  pthread_join(t[0], NULL);
  pthread_join(t[1], NULL);
  CHECK(hp.result == 1 && ap.result == 1 && bp.result == 1,
        "les trois vont au bout");
  CHECK(bp.ran < 2400, "le retardataire a pris la partie en route");
  CHECK(he.s.acc == ae.s.acc && he.s.acc == be.s.acc,
        "les trois parties sont identiques");
  CHECK(bp.frame_mismatch == 0, "son émulateur suit l'image de la partie");
  lh_np_status bs;
  lh_np_get_status(b, &bs);
  CHECK(bs.my_ports == 4, "il prend la place libre suivante (joueur 3)");
  lh_np_destroy(b);
  lh_np_destroy(a);
  lh_np_destroy(h);
}

// Un lien lent : recopie les octets d'une liaison vers l'autre avec un
// retard fixe dans chaque sens, comme un trajet par un serveur lointain.
typedef struct {
  int a, b;        // les deux bouts du relais
  atomic_int delay_ms;
  atomic_int stop;
} slow_link;

typedef struct {
  uint8_t data[4096];
  size_t len;
  uint64_t due;
} chunk;

static uint64_t mono_ms(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (uint64_t)ts.tv_sec * 1000u + (uint64_t)ts.tv_nsec / 1000000u;
}

static void *slow_pump(void *arg) {
  slow_link *s = (slow_link *)arg;
  enum { MAXQ = 8192 };
  chunk *q[2];
  size_t head[2] = {0, 0}, tail[2] = {0, 0};
  q[0] = calloc(MAXQ, sizeof(chunk));
  q[1] = calloc(MAXQ, sizeof(chunk));
  int from[2] = {s->a, s->b}, to[2] = {s->b, s->a};
  while (!atomic_load(&s->stop)) {
    uint64_t now = mono_ms();
    for (int d = 0; d < 2; d++) {
      chunk *c = &q[d][tail[d] % MAXQ];
      ssize_t n = recv(from[d], c->data, sizeof(c->data), MSG_DONTWAIT);
      if (n > 0 && tail[d] - head[d] < MAXQ) {
        c->len = (size_t)n;
        c->due = now + (uint64_t)atomic_load(&s->delay_ms);
        tail[d]++;
      }
      while (head[d] < tail[d] && q[d][head[d] % MAXQ].due <= now) {
        chunk *out = &q[d][head[d] % MAXQ];
        size_t off = 0;
        while (off < out->len) {
          ssize_t w = send(to[d], out->data + off, out->len - off, MSG_NOSIGNAL);
          if (w > 0) off += (size_t)w;
          else msleep_frac(50);
        }
        head[d]++;
      }
    }
    msleep_frac(200);
  }
  free(q[0]);
  free(q[1]);
  return NULL;
}

// Un joueur qui va à la vitesse d'un vrai jeu (60 images par seconde) et
// compte les images où il a dû attendre les autres.
typedef struct {
  lh_np *np;
  fake_emu *emu;
  uint32_t until;
  int waits;          // attentes après la première seconde
  int result;
} paced_player;

static void *play_paced(void *arg) {
  paced_player *p = (paced_player *)arg;
  uint64_t next = mono_ms();
  int was_waiting = 0;
  for (long iter = 0; iter < 2000000L; iter++) {
    lh_np_status st;
    lh_np_get_status(p->np, &st);
    if (st.state == LH_NP_PLAYING && st.frame >= p->until) {
      p->result = 1;
      return NULL;
    }
    lh_np_pad local[LH_NP_MAX_PLAYERS], out[LH_NP_MAX_PLAYERS];
    memset(local, 0, sizeof(local));
    local[0].buttons = (uint16_t)iter;
    int r = lh_np_frame(p->np, local, out);
    if (r < 0) {
      p->result = -1;
      return NULL;
    }
    if (r == 0) {
      if (!was_waiting && st.state == LH_NP_PLAYING && st.frame > 60) p->waits++;
      was_waiting = 1;
      msleep_frac(1000);
      next = mono_ms();
      continue;
    }
    was_waiting = 0;
    fe_run(p->emu, out);
    next += 16;
    uint64_t now = mono_ms();
    if (next > now) msleep_frac((int)(next - now) * 1000);
    else next = now;
  }
  return NULL;
}

static void test_slow_link(void) {
  printf("Liaison lente (60 ms dans chaque sens) : le délai s'adapte\n");
  int hs[2], gs[2];
  if (socketpair(AF_UNIX, SOCK_STREAM, 0, hs) != 0 ||
      socketpair(AF_UNIX, SOCK_STREAM, 0, gs) != 0) {
    CHECK(0, "liaisons ouvertes");
    return;
  }
  slow_link link = {hs[1], gs[1], 60, 0};
  pthread_t pump;
  pthread_create(&pump, NULL, slow_pump, &link);
  fake_emu he = {{0, 0}, 0}, ge = {{0, 0}, 0};
  lh_np *h = lh_np_from_socket(hs[0], 1, "jeu", 3, ops_for(&he));
  lh_np *g = lh_np_from_socket(gs[0], 0, "jeu", 3, ops_for(&ge));
  paced_player hp = {h, &he, 600, 0, 0}, gp = {g, &ge, 600, 0, 0};
  pthread_t a, b;
  pthread_create(&a, NULL, play_paced, &hp);
  pthread_create(&b, NULL, play_paced, &gp);
  pthread_join(a, NULL);
  pthread_join(b, NULL);
  atomic_store(&link.stop, 1);
  pthread_join(pump, NULL);
  lh_np_status hst, gst;
  lh_np_get_status(h, &hst);
  lh_np_get_status(g, &gst);
  printf("  délais %d %d, attentes %d %d, ping %d %d\n", hst.delay, gst.delay,
         hp.waits, gp.waits, hst.ping_ms, gst.ping_ms);
  CHECK(hp.result == 1 && gp.result == 1, "les deux vont au bout");
  CHECK(he.s.acc == ge.s.acc, "les deux parties sont identiques");
  CHECK(hst.delay >= 6 && gst.delay >= 6,
        "le délai couvre le trajet (120 ms aller-retour)");
  CHECK(hp.waits + gp.waits <= 12, "presque plus d'attente une fois réglé");
  lh_np_destroy(g);
  lh_np_destroy(h);
  close(hs[1]);
  close(gs[1]);
}

// Un joueur qui devine les manettes en retard. Il note le cumul après chaque
// image : à la fin, les deux appareils doivent avoir la même histoire.
#define GUESS_FRAMES 1400
typedef struct {
  fake_emu emu;  // en premier : les opérations du faux émulateur s'en servent
  uint32_t history[GUESS_FRAMES + 64];
  int replays;
  int bad_replay;  // défaut simulé : le retour en arrière n'est pas exact
  lh_np *np;
  int side;
  int waits;
  int result;
} guesser;

static void guess_run(guesser *g, const lh_np_pad pads[LH_NP_MAX_PLAYERS]) {
  uint32_t frame = g->emu.s.frame;
  fe_run(&g->emu, pads);
  if (frame < GUESS_FRAMES + 64) g->history[frame] = g->emu.s.acc;
}

static void guess_replay(void *user, const lh_np_pad pads[LH_NP_MAX_PLAYERS]) {
  guesser *g = (guesser *)user;
  g->replays++;
  guess_run(g, pads);
  if (g->bad_replay) g->emu.s.acc ^= 1u;
}

static void *play_guessing(void *arg) {
  guesser *g = (guesser *)arg;
  uint32_t seed = 99u + (uint32_t)g->side * 7u;
  int was_waiting = 0;
  uint64_t give_up = mono_ms() + 60000;
  while (mono_ms() < give_up) {
    lh_np_status st;
    lh_np_get_status(g->np, &st);
    if (st.state == LH_NP_PLAYING && st.frame >= GUESS_FRAMES) {
      g->result = 1;
      return NULL;
    }
    lh_np_set_predict(g->np, LH_NP_MAX_PREDICT);
    lh_np_pad local[LH_NP_MAX_PLAYERS], out[LH_NP_MAX_PLAYERS];
    memset(local, 0, sizeof(local));
    // Un bouton tenu quelques images, comme un vrai joueur.
    if (st.frame % 7 == 0) seed = seed * 1103515245u + 12345u;
    local[0].buttons = (uint16_t)(seed >> 16);
    int r = lh_np_frame(g->np, local, out);
    if (r < 0) return NULL;
    if (r == 0) {
      if (!was_waiting && st.state == LH_NP_PLAYING && st.frame > 60) g->waits++;
      was_waiting = 1;
      msleep_frac(500);
      continue;
    }
    was_waiting = 0;
    guess_run(g, out);
    msleep_frac(4000);
  }
  return NULL;
}

static void guess_pair(guesser *h, guesser *g, lh_np_status *hst,
                       lh_np_status *gst) {
  int hs[2], gs[2];
  if (socketpair(AF_UNIX, SOCK_STREAM, 0, hs) != 0 ||
      socketpair(AF_UNIX, SOCK_STREAM, 0, gs) != 0) {
    CHECK(0, "liaisons ouvertes");
    return;
  }
  slow_link link = {hs[1], gs[1], 10, 0};
  pthread_t pump, a, b;
  pthread_create(&pump, NULL, slow_pump, &link);
  lh_np_ops ho = {h, fe_size, fe_save, fe_load, guess_replay, NULL};
  lh_np_ops go = {g, fe_size, fe_save, fe_load, guess_replay, NULL};
  h->np = lh_np_from_socket(hs[0], 1, "jeu", 3, ho);
  g->np = lh_np_from_socket(gs[0], 0, "jeu", 3, go);
  g->side = 1;
  pthread_create(&a, NULL, play_guessing, h);
  pthread_create(&b, NULL, play_guessing, g);
  // Un trajet qui change sans arrêt : 10 ms, puis 30, puis 45…
  for (int i = 0; i < 60; i++) {
    static const int trips[] = {10, 30, 12, 45, 20};
    atomic_store(&link.delay_ms, trips[i % 5]);
    msleep_frac(100000);
  }
  pthread_join(a, NULL);
  pthread_join(b, NULL);
  atomic_store(&link.stop, 1);
  pthread_join(pump, NULL);
  lh_np_get_status(h->np, hst);
  lh_np_get_status(g->np, gst);
  lh_np_destroy(g->np);
  lh_np_destroy(h->np);
  close(hs[1]);
  close(gs[1]);
}

static int same_history(const guesser *h, const guesser *g, uint32_t from,
                        uint32_t to) {
  for (uint32_t f = from; f < to; f++) {
    if (h->history[f] != g->history[f]) return 0;
  }
  return 1;
}

static void test_guessing(void) {
  printf("Liaison à à-coups : on devine, puis on corrige\n");
  static guesser h, g;
  lh_np_status hst, gst;
  guess_pair(&h, &g, &hst, &gst);
  printf("  images rejouées %d %d, attentes %d %d, recalages %d\n", h.replays,
         g.replays, h.waits, g.waits, hst.resyncs);
  CHECK(h.result == 1 && g.result == 1, "les deux vont au bout");
  CHECK(h.replays > 0 && g.replays > 0, "des suppositions ont été corrigées");
  // Les toutes dernières images peuvent encore être des suppositions.
  CHECK(same_history(&h, &g, 0, GUESS_FRAMES - 2 * LH_NP_MAX_PREDICT),
        "les deux parties sont identiques, image par image");
  CHECK(hst.resyncs == 0 && gst.resyncs == 0,
        "les empreintes concordent : aucun recalage");

  printf("Un jeu qui revient mal en arrière : on arrête de deviner\n");
  static guesser bh, bg;
  bg.bad_replay = 1;
  guess_pair(&bh, &bg, &hst, &gst);
  CHECK(bh.result == 1 && bg.result == 1, "les deux vont au bout");
  CHECK(hst.resyncs == 1, "l'hôte a renvoyé son état une fois");
  CHECK(same_history(&bh, &bg, GUESS_FRAMES - 400,
                     GUESS_FRAMES - 2 * LH_NP_MAX_PREDICT),
        "ensuite, les deux parties restent identiques");
}

// Comme le cœur PlayStation : la sauvegarde d'état contient un compteur propre
// à l'appareil, et n'est jamais deux fois la même.
typedef struct {
  fake_emu emu;  // en premier, comme pour le faux émulateur
  uint32_t saves;
} salted_emu;

static size_t salted_size(void *user) {
  return fe_size(user) + sizeof(uint32_t);
}
static int salted_save(void *user, void *dst, size_t size) {
  salted_emu *e = (salted_emu *)user;
  if (size < salted_size(user) || fe_save(user, dst, size) != 0) return -1;
  e->saves++;
  memcpy((uint8_t *)dst + sizeof(fake_state), &e->saves, sizeof(e->saves));
  return 0;
}
static int salted_load(void *user, const void *src, size_t size) {
  return size == salted_size(user) ? fe_load(user, src, sizeof(fake_state)) : -1;
}
static uint32_t salted_print(void *user) {
  return ((fake_emu *)user)->s.acc | 1u;
}

static int salted_resyncs(int with_print, uint32_t corrupt_at) {
  int fds[2];
  if (socketpair(AF_UNIX, SOCK_STREAM, 0, fds) != 0) return -1;
  salted_emu he = {{{0, 0}, 0}, 0}, ge = {{{0, 0}, 0}, 100};
  uint32_t (*print)(void *) = with_print ? salted_print : NULL;
  lh_np_ops ho = {&he, salted_size, salted_save, salted_load, NULL, print};
  lh_np_ops go = {&ge, salted_size, salted_save, salted_load, NULL, print};
  lh_np *h = lh_np_from_socket(fds[0], 1, "jeu", 3, ho);
  lh_np *g = lh_np_from_socket(fds[1], 0, "jeu", 3, go);
  player hp = {.np = h, .emu = &he.emu, .until = 2000};
  player gp = {.np = g, .emu = &ge.emu, .until = 2000, .side = 1,
               .corrupt_at = corrupt_at};
  run_pair(&hp, &gp);
  lh_np_status st;
  lh_np_get_status(h, &st);
  lh_np_destroy(g);
  lh_np_destroy(h);
  return hp.result == 1 && gp.result == 1 && he.emu.s.acc == ge.emu.s.acc
             ? st.resyncs
             : -1;
}

static void test_unstable_state(void) {
  printf("Un état jamais deux fois le même (PlayStation)\n");
  CHECK(salted_resyncs(0, 0) > 0, "sans empreinte du jeu : recalages inutiles");
  CHECK(salted_resyncs(1, 0) == 0, "avec elle : aucun");
  CHECK(salted_resyncs(1, 700) == 1, "une vraie différence est toujours vue");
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
  // Un seul test si on le nomme (pour chercher une panne).
  const char *only = argc > 2 ? argv[2] : NULL;
#define RUN(name, call) \
  if (!only || strcmp(only, name) == 0) call
  RUN("empreinte", test_content_id(dir));
  RUN("deux", test_same_game());
  RUN("recalage", test_resync());
  RUN("autre_jeu", test_other_game());
  RUN("depart", test_peer_left());
  RUN("etat", test_state_refused());
  RUN("injoignable", test_unreachable());
  RUN("quatre", test_four_players());
  RUN("un_part", test_one_leaves());
  RUN("joueur_de_plus", test_player_added());
  RUN("en_route", test_late_join());
  RUN("lente", test_slow_link());
  RUN("devine", test_guessing());
  RUN("etat_instable", test_unstable_state());
  printf(g_failures ? "FAIL (%d)\n" : "PASS\n", g_failures);
  return g_failures ? 1 : 0;
}
