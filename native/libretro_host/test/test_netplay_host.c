// Partie à deux de bout en bout, avec le vrai hôte libretro et le cœur
// d'essai : deux processus (un seul hôte par processus), reliés en TCP
// local. Chacun appuie sur ses propres touches ; à la fin, les deux cœurs
// doivent avoir vu exactement les mêmes manettes. Affiche PASS ou FAIL.

#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#include "../libretro_host.h"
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
    fflush(stdout);                   \
  } while (0)

static void msleep(int ms) {
  struct timespec ts = {ms / 1000, (long)(ms % 1000) * 1000000L};
  nanosleep(&ts, NULL);
}

static void on_frame(void *user) { (void)user; }
static int on_count(void *user) {
  (void)user;
  return 1;
}

static lh_callbacks callbacks(void) {
  lh_callbacks cb;
  memset(&cb, 0, sizeof(cb));
  cb.frame_ready = on_frame;
  cb.controller_count = on_count;
  return cb;
}

// Joue jusqu'à l'image [until] et écrit l'état final (6 entiers du cœur
// d'essai) dans [out]. 0 si réussi.
static int play_side(int is_host, const char *core, const char *rom,
                     const char *dir, int port, unsigned until,
                     int32_t out[6], lh_netplay_info *info) {
  lh_host *h = lh_create(LH_FORMAT_RGBA8888, callbacks());
  lh_av_info av;
  if (lh_load(h, core, rom, dir, dir, is_host ? "np_hote" : "np_invite", NULL,
              NULL, 0, &av) != 0) {
    lh_destroy(h);
    return -1;
  }
  int rc = is_host ? lh_netplay_host(h, port, 3)
                   : lh_netplay_join(h, "127.0.0.1", port);
  if (rc != 0) {
    lh_destroy(h);
    return -2;
  }
  // L'invité a déjà joué un peu seul avant : l'état de l'hôte le remet au
  // même point.
  lh_start(h);
  uint16_t seed = is_host ? 0x1111 : 0x2222;
  for (int i = 0; i < 4000; i++) {
    seed = (uint16_t)(seed * 25173u + 13849u);
    lh_set_pad_state(h, 0, (uint16_t)(seed & 0x0fff), (int16_t)seed, 0, 0, 0,
                     0, 0);
    lh_netplay_status(h, info);
    if (info->state == LH_NP_PLAYING && info->frame >= until) break;
    if (info->state == LH_NP_ENDED) break;
    msleep(2);
  }
  // Arrête la partie à deux puis fige le cœur pour lire son état.
  lh_pause(h);
  msleep(50);
  lh_netplay_status(h, info);
  size_t size = lh_serialize_size(h);
  int32_t state[16] = {0};
  int ok = size >= sizeof(int32_t) * 6 && size <= sizeof(state) &&
           lh_serialize(h, state, size) == 0;
  memcpy(out, state, sizeof(int32_t) * 6);
  lh_stop(h);
  lh_destroy(h);
  return ok ? 0 : -3;
}

// ---------------------------------------------------------------------------
// La pile du joueur (le fichier .srm).
// ---------------------------------------------------------------------------

#define PAD_START (1 << 3)

// Premier octet d'une pile rangée ; -1 si le fichier manque.
static int first_byte(const char *path) {
  FILE *f = fopen(path, "rb");
  if (!f) return -1;
  int c = fgetc(f);
  fclose(f);
  return c;
}

static void write_sram(const char *path, int first) {
  unsigned char bytes[64] = {0};
  bytes[0] = (unsigned char)first;
  FILE *f = fopen(path, "wb");
  if (!f) return;
  fwrite(bytes, 1, sizeof(bytes), f);
  fclose(f);
}

// Un appui sur START : le cœur d'essai avance le premier octet de la pile.
static void press_start(lh_host *h) {
  lh_set_pad_state(h, 0, PAD_START, 0, 0, 0, 0, 0, 0);
  msleep(100);
  lh_set_pad_state(h, 0, 0, 0, 0, 0, 0, 0, 0);
  msleep(100);
}

// Premier octet de la pile dans le cœur, lu dans un état (derrière ses six
// entiers) ; -1 en cas d'échec.
static int core_byte(lh_host *h) {
  uint8_t state[256] = {0};
  const size_t size = lh_serialize_size(h);
  if (size <= 24 || size > sizeof(state)) return -1;
  return lh_serialize(h, state, size) == 0 ? state[24] : -1;
}

// Attend que la partie à deux en soit à [state] (et à l'image [frame]).
static int wait_netplay(lh_host *h, int state, unsigned frame) {
  lh_netplay_info info;
  memset(&info, 0, sizeof(info));
  for (int i = 0; i < 5000; i++) {
    lh_netplay_status(h, &info);
    if (info.state == state && info.frame >= frame) return 1;
    msleep(2);
  }
  return 0;
}

static lh_host *open_game(const char *core, const char *rom, const char *dir,
                          const char *id) {
  lh_host *h = lh_create(LH_FORMAT_RGBA8888, callbacks());
  lh_av_info av;
  if (lh_load(h, core, rom, dir, dir, id, NULL, NULL, 0, &av) != 0) {
    lh_destroy(h);
    return NULL;
  }
  return h;
}

// Personne n'écoute sur [port] : l'invité joue seul, chez lui.
static void test_guest_left_outside(const char *core, const char *rom,
                                    const char *dir, int port) {
  printf("Un invité qui n'a pas pu entrer garde sa pile\n");
  char srm[1024];
  snprintf(srm, sizeof(srm), "%s/np_dehors.srm", dir);
  write_sram(srm, 5);
  lh_host *h = open_game(core, rom, dir, "np_dehors");
  CHECK(h != NULL, "le jeu se charge");
  if (!h) return;
  CHECK(lh_netplay_join(h, "127.0.0.1", port) == 0, "il tente de rejoindre");
  lh_start(h);
  CHECK(wait_netplay(h, LH_NP_ENDED, 0), "personne ne répond");
  press_start(h);
  lh_stop(h);
  lh_destroy(h);
  CHECK(first_byte(srm) == 6, "ce qu'il a joué seul est enregistré");
  remove(srm);
}

// L'invité : [0] la pile vue pendant la partie, [1] son fichier une fois
// l'hôte parti puis le jeu recommencé, [2] sa pile après ce redémarrage,
// [3] son fichier après un appui et la sortie.
static void play_guest_sram(const char *core, const char *rom,
                            const char *dir, int port, int32_t out[4]) {
  char srm[1024];
  snprintf(srm, sizeof(srm), "%s/np_pile_invite.srm", dir);
  write_sram(srm, 5);
  lh_host *h = open_game(core, rom, dir, "np_pile_invite");
  if (!h) return;
  if (lh_netplay_join(h, "127.0.0.1", port) == 0) {
    lh_start(h);
    if (wait_netplay(h, LH_NP_PLAYING, 120)) out[0] = core_byte(h);
    if (wait_netplay(h, LH_NP_ENDED, 0)) {
      press_start(h);
      if (lh_restart(h) == 0) {
        out[1] = first_byte(srm);
        out[2] = core_byte(h);
        press_start(h);
      }
    }
  }
  lh_stop(h);
  lh_destroy(h);
  out[3] = first_byte(srm);
  remove(srm);
}

static void test_guest_inside(const char *core, const char *rom,
                              const char *dir, int port) {
  printf("Un invité dans la partie d'un ami ne touche pas à sa pile\n");
  fflush(stdout);
  int fds[2];
  if (pipe(fds) != 0) return;
  pid_t child = fork();
  if (child == 0) {
    close(fds[0]);
    msleep(100);
    int32_t seen[4] = {-9, -9, -9, -9};
    play_guest_sram(core, rom, dir, port, seen);
    if (write(fds[1], seen, sizeof(seen)) != (ssize_t)sizeof(seen)) _exit(3);
    _exit(0);
  }
  close(fds[1]);
  char srm[1024];
  snprintf(srm, sizeof(srm), "%s/np_pile_hote.srm", dir);
  write_sram(srm, 9);
  lh_host *h = open_game(core, rom, dir, "np_pile_hote");
  int played = 0;
  int sound = 0;
  if (h) {
    // L'avance rapide laissée allumée ne compte pas à deux, son compris.
    lh_set_fast_forward(h, 4);
    if (lh_netplay_host(h, port, 3) == 0) {
      lh_start(h);
      if (wait_netplay(h, LH_NP_PLAYING, 40)) press_start(h);
      int16_t pcm[2 * 64];
      // Vide ce qui date d'avant la partie, puis écoute la partie elle-même.
      while (lh_read_audio(h, pcm, 64) > 0) {
      }
      played = wait_netplay(h, LH_NP_PLAYING, 300);
      sound = lh_read_audio(h, pcm, 64) > 0;
    }
    lh_stop(h);
    lh_destroy(h);
  }
  int32_t seen[4] = {-9, -9, -9, -9};
  ssize_t got = read(fds[0], seen, sizeof(seen));
  close(fds[0]);
  int status = 0;
  waitpid(child, &status, 0);
  CHECK(played && got == (ssize_t)sizeof(seen), "les deux jouent ensemble");
  CHECK(sound, "le son passe, même avec l'avance rapide restée allumée");
  CHECK(first_byte(srm) == 10, "la pile de l'hôte est enregistrée");
  CHECK(seen[0] == 10, "l'invité joue avec celle de l'hôte");
  CHECK(seen[1] == 5, "le fichier de l'invité n'a pas bougé");
  CHECK(seen[2] == 5, "en recommençant, il retrouve sa pile");
  CHECK(seen[3] == 6, "et elle s'enregistre de nouveau");
  remove(srm);
}

int main(int argc, char **argv) {
  if (argc < 3) {
    fprintf(stderr, "usage: %s <stub_core> <dossier>\n", argv[0]);
    return 2;
  }
  const char *core = argv[1];
  const char *dir = argv[2];
  char rom[1024];
  snprintf(rom, sizeof(rom), "%s/netplay_jeu.rom", dir);
  FILE *f = fopen(rom, "wb");
  if (!f) return 2;
  fputs("jeu d'essai pour la partie à deux", f);
  fclose(f);

  printf("Partie à deux avec le vrai hôte\n");
  // Sous 32768, hors des ports que Linux prête aux connexions sortantes.
  int port = 18000 + (int)(getpid() % 2000);
  int pipefd[2];
  if (pipe(pipefd) != 0) return 2;
  const unsigned until = 240;

  pid_t child = fork();
  if (child == 0) {
    close(pipefd[0]);
    msleep(100);  // l'hôte écoute d'abord
    int32_t st[6] = {0};
    lh_netplay_info info;
    memset(&info, 0, sizeof(info));
    int rc = play_side(0, core, rom, dir, port, until, st, &info);
    int32_t msg[8] = {rc, st[0], st[4], info.state, info.is_host,
                      (int32_t)info.frame, info.end_reason, st[5]};
    if (write(pipefd[1], msg, sizeof(msg)) != (ssize_t)sizeof(msg)) _exit(3);
    _exit(0);
  }
  close(pipefd[1]);
  int32_t hs[6] = {0};
  lh_netplay_info hinfo;
  memset(&hinfo, 0, sizeof(hinfo));
  int hrc = play_side(1, core, rom, dir, port, until, hs, &hinfo);
  int32_t g[8] = {-9, 0, 0, 0, 0, 0, 0, 0};
  ssize_t got = read(pipefd[0], g, sizeof(g));
  int status = 0;
  waitpid(child, &status, 0);

  CHECK(hrc == 0, "l'hôte charge, joue et sauvegarde");
  CHECK(got == (ssize_t)sizeof(g) && g[0] == 0, "l'invité aussi");
  CHECK(hinfo.is_host == 1 && g[4] == 0, "les rôles sont bons");
  CHECK(hinfo.frame >= until && (unsigned)g[5] >= until,
        "les deux ont fait tourner les images à deux");
  CHECK(hs[0] >= 120 && g[1] >= 120, "les cœurs ont dépassé l'image 120");
  CHECK(hs[5] != 0, "les manettes arrivent au cœur");
  CHECK(hs[5] == g[7],
        "à l'image 120, les deux cœurs ont vu exactement les mêmes manettes");
  int diff = hs[0] - g[1];
  CHECK(diff >= -(LH_NP_MAX_DELAY) && diff <= LH_NP_MAX_DELAY,
        "les deux cœurs avancent au même pas");
  remove(rom);

  snprintf(rom, sizeof(rom), "%s/netplay_pile.rom", dir);
  f = fopen(rom, "wb");
  if (!f) return 2;
  fputs("jeu d'essai avec une pile", f);
  fclose(f);
  test_guest_left_outside(core, rom, dir, port + 2);
  test_guest_inside(core, rom, dir, port + 4);
  remove(rom);
  printf(g_failures ? "FAIL (%d)\n" : "PASS\n", g_failures);
  return g_failures ? 1 : 0;
}
