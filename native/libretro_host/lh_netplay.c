// Jeu en réseau à plusieurs : voir lh_netplay.h pour le principe.
//
// Messages sur chaque liaison hôte ↔ invité : [type u8][longueur u32 LE]
// [contenu]. Entiers en petit-boutiste.
//   HELLO   (invité → hôte) : "VJNP", version u16, joueurs u8, identifiant
//           du jeu (texte)
//   REFUSE  (hôte → invité) : raison u8 (lh_np_end)
//   WELCOME (hôte → invité) : image de départ u32, délai u8
//   STATE   (hôte → invité) : image u32, état sauvegardé
//   INPUT   : image u32, place u8, manette (14 octets). L'hôte fait suivre
//           celles d'un invité aux autres.
//   CHECK   (invité → hôte) : image u32, empreinte u32
//   PING / PONG : horodatage u64 renvoyé tel quel
//   BYE     : départ volontaire
//   SEAT    (hôte → invité) : place u8, première image u32 dont l'invité
//           envoie la manette pour cette place
//   SEATS   (invité → hôte) : joueurs u8 (il en veut davantage)
//   PLAYERS (hôte → invités) : places tenues u8, appareils u8, pire
//           aller-retour u16, délai de l'hôte u8

#include "lh_netplay.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

uint32_t lh_np_crc32(uint32_t crc, const void *data, size_t size) {
  static uint32_t table[256];
  static int ready;
  if (!ready) {
    for (uint32_t i = 0; i < 256; i++) {
      uint32_t c = i;
      for (int k = 0; k < 8; k++) c = (c & 1) ? 0xEDB88320u ^ (c >> 1) : c >> 1;
      table[i] = c;
    }
    ready = 1;
  }
  const uint8_t *p = (const uint8_t *)data;
  crc = ~crc;
  for (size_t i = 0; i < size; i++) crc = table[(crc ^ p[i]) & 0xff] ^ (crc >> 8);
  return ~crc;
}

int lh_np_content_id(const char *path, char *out, size_t cap) {
  if (!path || !out || cap < 2) return -1;
  FILE *f = fopen(path, "rb");
  if (!f) return -1;
  if (fseek(f, 0, SEEK_END) != 0) {
    fclose(f);
    return -1;
  }
  long long size = (long long)ftell(f);
  if (size < 0) {
    fclose(f);
    return -1;
  }
  uint8_t *buf = (uint8_t *)malloc(1 << 16);
  if (!buf) {
    fclose(f);
    return -1;
  }
  uint32_t crc = 0;
  long long head = size < (4ll << 20) ? size : (4ll << 20);
  fseek(f, 0, SEEK_SET);
  for (long long done = 0; done < head;) {
    size_t want = (size_t)((head - done) < (1 << 16) ? (head - done) : (1 << 16));
    size_t got = fread(buf, 1, want, f);
    if (got == 0) break;
    crc = lh_np_crc32(crc, buf, got);
    done += (long long)got;
  }
  if (size > head) {
    long long tail_start = size - (1ll << 20);
    if (tail_start < head) tail_start = head;
    fseek(f, (long)tail_start, SEEK_SET);
    size_t got;
    while ((got = fread(buf, 1, 1 << 16, f)) > 0) crc = lh_np_crc32(crc, buf, got);
  }
  free(buf);
  fclose(f);
  snprintf(out, cap, "%lld-%08x", size, (unsigned)crc);
  return 0;
}

#ifdef _WIN32

// Pas encore de jeu en réseau sur Windows.
lh_np *lh_np_host(int port, const char *content_id, int delay, lh_np_ops ops) {
  (void)port; (void)content_id; (void)delay; (void)ops;
  return NULL;
}
lh_np *lh_np_join(const char *address, int port, const char *content_id,
                  lh_np_ops ops) {
  (void)address; (void)port; (void)content_id; (void)ops;
  return NULL;
}
lh_np *lh_np_from_socket(int fd, int is_host, const char *content_id,
                         int delay, lh_np_ops ops) {
  (void)fd; (void)is_host; (void)content_id; (void)delay; (void)ops;
  return NULL;
}
int lh_np_add_socket(lh_np *np, int fd) {
  (void)np; (void)fd;
  return -1;
}
void lh_np_set_players(lh_np *np, int players) { (void)np; (void)players; }
int lh_np_frame(lh_np *np, const lh_np_pad *local,
                lh_np_pad out[LH_NP_MAX_PLAYERS]) {
  (void)np; (void)local; (void)out;
  return -1;
}
void lh_np_get_status(const lh_np *np, lh_np_status *out) {
  (void)np;
  if (out) memset(out, 0, sizeof(*out));
}
void lh_np_set_predict(lh_np *np, int frames) { (void)np; (void)frames; }
double lh_np_drift(const lh_np *np) {
  (void)np;
  return 0;
}
void lh_np_destroy(lh_np *np) { (void)np; }

#else

#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <time.h>
#include <unistd.h>

#ifndef MSG_NOSIGNAL
#define MSG_NOSIGNAL 0
#endif

enum {
  MSG_HELLO = 1,
  MSG_REFUSE = 2,
  MSG_WELCOME = 3,
  MSG_STATE = 4,
  MSG_INPUT = 5,
  MSG_CHECK = 6,
  MSG_PING = 7,
  MSG_PONG = 8,
  MSG_BYE = 9,
  MSG_SEAT = 10,
  MSG_SEATS = 11,
  MSG_PLAYERS = 12,
};

#define RING 256
#define PAD_BYTES 14
#define MAX_MESSAGE (96u << 20)
// Un invité n'envoie que de petits messages : le plus long est son bonjour,
// avec l'identifiant du jeu.
#define MAX_GUEST_MESSAGE 512u
// Au-delà, un état est encore en route, ou l'autre ne lit plus.
#define BUSY_BYTES 65536u
// Un invité n'a jamais autant de manettes en attente d'envoi.
#define GUEST_OUT_MAX (1u << 20)
#define CONNECT_TIMEOUT_MS 15000
#define HANDSHAKE_TIMEOUT_MS 30000
#define SILENCE_TIMEOUT_MS 20000
#define PING_EVERY_MS 500
// Le délai suit le temps de trajet : les dernières mesures comptent.
#define PING_HISTORY 6
#define FRAME_MS 16.67
// Marge pour les à-coups du réseau, en millisecondes.
#define JITTER_MS 12
// On raccourcit le délai d'une image à la fois, pas plus souvent que ça.
#define DELAY_DOWN_MS 4000
// Une attente en pleine partie : le réseau a des à-coups que la mesure du
// trajet n'a pas vus. On garde des images d'avance en plus, et on les rend
// une par une quand tout va bien.
#define STALL_MS 8
#define STALL_MAX_MS 1000  // au-delà, l'autre est en pause ou parti
#define STALL_RAISE_MS 1000
#define STALL_CALM_MS 15000
#define EXTRA_MAX 4
// Quand on sait jouer sans attendre, un délai court suffit : les commandes
// répondent mieux, et la prédiction couvre le reste.
#define PREDICT_MAX_DELAY 5
#define SNAPS (LH_NP_MAX_PREDICT + 4)
#define PLAYERS_EVERY_MS 2000
#define CHECK_SLOTS 8
#define CLOSING_MS 3000
// Emplacements de liaison de l'hôte : trois invités, plus de quoi répondre
// « complet » à ceux qui arrivent en trop, et laisser partir proprement.
#define LINKS (LH_NP_MAX_GUESTS + 2)

// Place libre : l'hôte y met une manette au repos.
#define OWNER_IDLE (-1)

typedef struct {
  uint32_t frame;
  uint32_t crc;
  int used;
} check_slot;

// L'état du jeu au début d'une image jouée sans toutes les manettes.
typedef struct {
  uint32_t frame;
  uint8_t *data;
  size_t size, cap;
  int used;
  uint32_t crc;  // empreinte, pour les images à comparer
} snapshot;

// Étapes d'une liaison.
enum {
  LINK_FREE = 0,      // hôte : emplacement vide
  LINK_DIALING,       // invité : connexion TCP en cours
  LINK_HELLO,         // liaison ouverte, poignée de main en cours
  LINK_PENDING,       // hôte : invité accepté, à accueillir entre deux images
  LINK_PLAYING,
  LINK_CLOSING,       // hôte : fini, on laisse partir le dernier message
};

typedef struct {
  int stage;
  int id;  // hôte : 1 à LINKS ; invité : 0 (liaison vers l'hôte)
  int fd;
  int dead;  // à fermer après l'envoi de ce qui reste
  uint8_t *in;
  size_t in_len, in_cap;
  uint8_t *out;
  size_t out_len, out_off, out_cap;
  uint64_t phase_start_ms;
  uint64_t last_rx_ms;
  uint64_t last_ping_ms;
  int ping_ms;
  int ping_hist[PING_HISTORY];
  int ping_count;
  int wanted;  // hôte : joueurs demandés par cet invité

  // Hôte : empreintes de cet invité, et recalages.
  check_slot theirs[CHECK_SLOTS];
  int resync_pending;
  int has_resynced;
  int mismatch_after_resync;
  int checks_off;
  uint32_t last_resync_frame;
} np_link;

struct lh_np {
  lh_np_ops ops;
  int is_host;
  int listen_fd;
  char content_id[128];

  // Invité : adresses à essayer.
  struct addrinfo *addrs;
  struct addrinfo *addr_next;
  uint64_t attempt_start_ms;

  // Hôte : un emplacement par invité. Invité : links[0] mène à l'hôte.
  np_link links[LINKS];
  int had_guest;

  lh_np_status st;
  uint64_t wait_start_ms;
  int waiting;
  int players;     // joueurs sur cet appareil
  int base_delay;  // délai de départ : le délai ne descend jamais en dessous
  int far_ms;      // invité : pire aller-retour vers l'hôte, tous invités
  uint64_t delay_changed_ms;
  int extra;       // images d'avance ajoutées après des attentes
  uint64_t extra_changed_ms;
  uint32_t played; // images jouées depuis l'arrivée dans la partie
  int host_delay;  // invité : délai de l'hôte (0 tant qu'inconnu)
  double drift;    // invité : décalage lissé avec l'hôte, en images
  uint64_t last_players_ms;
  int seats_asked; // invité : joueurs déjà demandés à l'hôte

  // Invité : départ reçu.
  uint32_t welcome_frame;
  int has_welcome;

  uint32_t frame;
  // Hôte : qui tient chaque place (OWNER_IDLE, 0 = l'hôte, 1 à 3 = invité).
  int owner[LH_NP_MAX_PLAYERS];
  // Dernière image dont la manette de chaque place est connue. Pour
  // l'invité, n'a de sens que pour ses places.
  uint32_t known_upto[LH_NP_MAX_PLAYERS];
  uint8_t my_ports;  // invité : places reçues de l'hôte
  lh_np_pad pads[LH_NP_MAX_PLAYERS][RING];
  uint32_t pad_frame[LH_NP_MAX_PLAYERS][RING];

  check_slot mine[CHECK_SLOTS];

  // Prédiction : toutes les images avant [confirmed] ont été jouées avec les
  // vraies manettes ; de [confirmed] à [frame], certaines sont supposées.
  int predict;
  int predict_off;
  uint32_t confirmed;
  lh_np_pad played_pads[RING][LH_NP_MAX_PLAYERS];
  snapshot snaps[SNAPS];
};

static int worst_guest_ping(const lh_np *np);
static void adapt_delay(lh_np *np);

static uint64_t now_ms(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (uint64_t)ts.tv_sec * 1000u + (uint64_t)ts.tv_nsec / 1000000u;
}

static void put_u16(uint8_t *p, uint16_t v) {
  p[0] = (uint8_t)v;
  p[1] = (uint8_t)(v >> 8);
}
static void put_u32(uint8_t *p, uint32_t v) {
  for (int i = 0; i < 4; i++) p[i] = (uint8_t)(v >> (8 * i));
}
static uint16_t get_u16(const uint8_t *p) {
  return (uint16_t)(p[0] | (p[1] << 8));
}
static uint32_t get_u32(const uint8_t *p) {
  return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) |
         ((uint32_t)p[3] << 24);
}

static void pad_put(uint8_t *p, const lh_np_pad *pad) {
  put_u16(p, pad->buttons);
  put_u16(p + 2, (uint16_t)pad->lx);
  put_u16(p + 4, (uint16_t)pad->ly);
  put_u16(p + 6, (uint16_t)pad->rx);
  put_u16(p + 8, (uint16_t)pad->ry);
  put_u16(p + 10, pad->l2);
  put_u16(p + 12, pad->r2);
}
static void pad_get(const uint8_t *p, lh_np_pad *pad) {
  pad->buttons = get_u16(p);
  pad->lx = (int16_t)get_u16(p + 2);
  pad->ly = (int16_t)get_u16(p + 4);
  pad->rx = (int16_t)get_u16(p + 6);
  pad->ry = (int16_t)get_u16(p + 8);
  pad->l2 = get_u16(p + 10);
  pad->r2 = get_u16(p + 12);
}

static int after(uint32_t a, uint32_t b) { return (int32_t)(a - b) > 0; }

static void end_session(lh_np *np, int reason) {
  if (np->st.state == LH_NP_ENDED) return;
  np->st.state = LH_NP_ENDED;
  np->st.end_reason = reason;
}

static void set_nonblocking(int fd) {
  int flags = fcntl(fd, F_GETFL, 0);
  if (flags >= 0) fcntl(fd, F_SETFL, flags | O_NONBLOCK);
}

static void tune_socket(int fd) {
  set_nonblocking(fd);
  int one = 1;
  setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
#ifdef SO_NOSIGPIPE
  setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
#endif
}

static int count_bits(unsigned v) {
  int n = 0;
  for (; v; v &= v - 1) n++;
  return n;
}

// --- Liaisons ----------------------------------------------------------------

static void link_open(np_link *l, int fd, int stage) {
  uint64_t now = now_ms();
  l->fd = fd;
  l->stage = stage;
  l->dead = 0;
  l->in_len = l->out_len = l->out_off = 0;
  l->phase_start_ms = l->last_rx_ms = l->last_ping_ms = now;
  l->ping_ms = -1;
  l->ping_count = 0;
  l->wanted = 1;
  memset(l->theirs, 0, sizeof(l->theirs));
  l->resync_pending = l->has_resynced = l->mismatch_after_resync = 0;
  l->checks_off = 0;
  l->last_resync_frame = 0;
}

static void link_close(np_link *l) {
  if (l->fd >= 0) close(l->fd);
  l->fd = -1;
  l->stage = LINK_FREE;
  l->dead = 0;
  l->in_len = l->out_len = l->out_off = 0;
}

static int out_reserve(np_link *l, size_t extra) {
  if (l->out_off > 0 && l->out_off == l->out_len) l->out_off = l->out_len = 0;
  if (l->out_len + extra <= l->out_cap) return 0;
  if (l->out_off > 0) {
    memmove(l->out, l->out + l->out_off, l->out_len - l->out_off);
    l->out_len -= l->out_off;
    l->out_off = 0;
    if (l->out_len + extra <= l->out_cap) return 0;
  }
  size_t cap = l->out_cap ? l->out_cap : 4096;
  while (cap < l->out_len + extra) cap *= 2;
  uint8_t *p = (uint8_t *)realloc(l->out, cap);
  if (!p) return -1;
  l->out = p;
  l->out_cap = cap;
  return 0;
}

static void send_msg2(np_link *l, uint8_t type, const void *a, size_t alen,
                      const void *b, size_t blen) {
  if (l->fd < 0 || l->stage == LINK_FREE || l->stage == LINK_DIALING ||
      l->stage == LINK_CLOSING) {
    return;
  }
  if (l->dead && type != MSG_BYE && type != MSG_REFUSE) return;
  if (out_reserve(l, 5 + alen + blen) != 0) {
    l->dead = 1;
    return;
  }
  uint8_t *p = l->out + l->out_len;
  p[0] = type;
  put_u32(p + 1, (uint32_t)(alen + blen));
  if (alen) memcpy(p + 5, a, alen);
  if (blen) memcpy(p + 5 + alen, b, blen);
  l->out_len += 5 + alen + blen;
}

static void send_msg(np_link *l, uint8_t type, const void *data, size_t len) {
  send_msg2(l, type, data, len, NULL, 0);
}

// 0 si la liaison tient toujours.
static int flush_out(np_link *l) {
  if (l->fd < 0 || l->stage == LINK_FREE || l->stage == LINK_DIALING ||
      l->stage == LINK_CLOSING) {
    return 0;
  }
  while (l->out_off < l->out_len) {
    ssize_t n = send(l->fd, l->out + l->out_off, l->out_len - l->out_off,
                     MSG_NOSIGNAL);
    if (n > 0) {
      l->out_off += (size_t)n;
      continue;
    }
    if (n < 0 && errno == EINTR) continue;
    if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) return 0;
    return -1;
  }
  l->out_off = l->out_len = 0;
  return 0;
}

static int is_busy(const np_link *l) {
  return l->out_len - l->out_off > BUSY_BYTES;
}

// --- Manettes ------------------------------------------------------------------

static void store_pad(lh_np *np, int port, uint32_t frame, const lh_np_pad *pad) {
  np->pads[port][frame % RING] = *pad;
  np->pad_frame[port][frame % RING] = frame;
  np->known_upto[port] = frame;
}

static int has_pad(const lh_np *np, int port, uint32_t frame) {
  return np->pad_frame[port][frame % RING] == frame;
}

static void send_input(np_link *l, const lh_np *np, int port, uint32_t frame) {
  uint8_t buf[5 + PAD_BYTES];
  put_u32(buf, frame);
  buf[4] = (uint8_t)port;
  pad_put(buf + 5, &np->pads[port][frame % RING]);
  send_msg(l, MSG_INPUT, buf, sizeof(buf));
}

// Hôte : fait suivre une manette à tous les invités en jeu, sauf [except].
static void broadcast_input(lh_np *np, int port, uint32_t frame, int except) {
  for (int i = 0; i < LINKS; i++) {
    np_link *l = &np->links[i];
    if (l->stage == LINK_PLAYING && !l->dead && l->id != except) {
      send_input(l, np, port, frame);
    }
  }
}

static void clear_pads(lh_np *np) {
  for (int p = 0; p < LH_NP_MAX_PLAYERS; p++) {
    for (int i = 0; i < RING; i++) np->pad_frame[p][i] = UINT32_MAX;
  }
}

// Places de cet appareil (bit p = place p).
static unsigned my_ports(const lh_np *np) {
  if (!np->is_host) return np->my_ports;
  unsigned mask = 0;
  for (int p = 0; p < LH_NP_MAX_PLAYERS; p++) {
    if (np->owner[p] == 0) mask |= 1u << p;
  }
  return mask;
}

// Manette locale de la place [port] : le joueur local i tient la i-ème place
// de l'appareil. Au repos s'il n'y a pas (ou plus) de joueur pour elle.
static lh_np_pad local_pad(const lh_np *np, unsigned mine, int port,
                           const lh_np_pad *local) {
  lh_np_pad idle;
  memset(&idle, 0, sizeof(idle));
  int rank = count_bits(mine & ((1u << port) - 1u));
  if (!local || rank >= np->players) return idle;
  return local[rank];
}

// Sauvegarde l'état actuel (début de l'image np->frame). NULL si impossible.
static uint8_t *save_now(lh_np *np, size_t *size) {
  *size = np->ops.state_size ? np->ops.state_size(np->ops.user) : 0;
  if (*size == 0) return NULL;
  uint8_t *buf = (uint8_t *)malloc(*size);
  if (!buf) return NULL;
  if (np->ops.save_state(np->ops.user, buf, *size) != 0) {
    free(buf);
    return NULL;
  }
  return buf;
}

static snapshot *find_snap(lh_np *np, uint32_t frame) {
  snapshot *s = &np->snaps[frame % SNAPS];
  return s->used && s->frame == frame ? s : NULL;
}

// L'état envoyé est toujours sûr : celui d'avant la première image jouée avec
// une manette supposée.
static void host_send_state(lh_np *np, np_link *l) {
  uint8_t head[4];
  put_u32(head, np->confirmed);
  if (np->confirmed != np->frame) {
    const snapshot *s = find_snap(np, np->confirmed);
    if (s) send_msg2(l, MSG_STATE, head, 4, s->data, s->size);
    else l->dead = 1;
    return;
  }
  size_t size = 0;
  uint8_t *state = save_now(np, &size);
  // Un cœur sans sauvegarde d'état : on envoie un état vide, l'invité part
  // de zéro lui aussi (ça ne marche que pour un tout début de partie).
  send_msg2(l, MSG_STATE, head, 4, state, state ? size : 0);
  free(state);
}

// --- Empreintes --------------------------------------------------------------

static void remember_check(check_slot *slots, uint32_t frame, uint32_t crc) {
  check_slot *slot = &slots[(frame / LH_NP_CHECK_EVERY) % CHECK_SLOTS];
  slot->frame = frame;
  slot->crc = crc;
  slot->used = 1;
}

static const check_slot *find_check(const check_slot *slots, uint32_t frame) {
  const check_slot *slot = &slots[(frame / LH_NP_CHECK_EVERY) % CHECK_SLOTS];
  return slot->used && slot->frame == frame ? slot : NULL;
}

// Hôte : compare son empreinte de [frame] à celle de l'invité [l].
static void host_compare(lh_np *np, np_link *l, uint32_t frame) {
  if (l->checks_off || l->stage != LINK_PLAYING) return;
  const check_slot *a = find_check(np->mine, frame);
  const check_slot *b = find_check(l->theirs, frame);
  if (!a || !b) return;
  if (a->crc == b->crc) {
    l->mismatch_after_resync = 0;
    return;
  }
  // Une divergence juste après un recalage : l'état de ce cœur contient
  // des choses propres à chaque appareil, les empreintes ne veulent rien
  // dire. On arrête de comparer plutôt que de recaler sans fin.
  if (l->has_resynced && l->last_resync_frame + LH_NP_CHECK_EVERY >= frame) {
    if (++l->mismatch_after_resync >= 2) {
      l->checks_off = 1;
      np->st.checks_off = 1;
      return;
    }
  }
  l->resync_pending = 1;
}

static int is_check_frame(const lh_np *np, uint32_t frame) {
  if (np->st.checks_off && !np->is_host) return 0;
  return frame != 0 && frame % LH_NP_CHECK_EVERY == 0;
}

// Empreinte du jeu tel qu'il est maintenant.
static uint32_t game_print(const lh_np *np) {
  return np->ops.fingerprint ? np->ops.fingerprint(np->ops.user) : 0;
}

static void publish_check(lh_np *np, uint32_t frame, uint32_t crc) {
  if (np->is_host) {
    remember_check(np->mine, frame, crc);
    for (int i = 0; i < LINKS; i++) {
      host_compare(np, &np->links[i], frame);
    }
  } else {
    uint8_t buf[8];
    put_u32(buf, frame);
    put_u32(buf + 4, crc);
    send_msg(&np->links[0], MSG_CHECK, buf, sizeof(buf));
  }
}

static void take_check(lh_np *np) {
  if (!is_check_frame(np, np->frame)) return;
  uint32_t crc = game_print(np);
  if (crc == 0) {
    size_t size = 0;
    uint8_t *state = save_now(np, &size);
    if (!state) return;
    crc = lh_np_crc32(0, state, size);
    free(state);
  }
  publish_check(np, np->frame, crc);
}

// --- Prédiction ----------------------------------------------------------------

static int all_pads(const lh_np *np, uint32_t frame) {
  for (int p = 0; p < LH_NP_MAX_PLAYERS; p++) {
    if (!has_pad(np, p, frame)) return 0;
  }
  return 1;
}

// Manettes de [frame] : les vraies, sinon la dernière connue de chaque place.
static void guess_pads(const lh_np *np, uint32_t frame,
                       lh_np_pad out[LH_NP_MAX_PLAYERS]) {
  memset(out, 0, sizeof(lh_np_pad) * LH_NP_MAX_PLAYERS);
  for (int p = 0; p < LH_NP_MAX_PLAYERS; p++) {
    if (has_pad(np, p, frame)) {
      out[p] = np->pads[p][frame % RING];
    } else if (has_pad(np, p, np->known_upto[p])) {
      out[p] = np->pads[p][np->known_upto[p] % RING];
    }
  }
}

// Garde l'état du début de [frame] (l'état actuel). 0 si réussi.
static int take_snap(lh_np *np, uint32_t frame) {
  snapshot *s = &np->snaps[frame % SNAPS];
  s->used = 0;
  size_t size = np->ops.state_size(np->ops.user);
  if (size == 0) return -1;
  if (size > s->cap) {
    uint8_t *data = (uint8_t *)realloc(s->data, size);
    if (!data) return -1;
    s->data = data;
    s->cap = size;
  }
  if (np->ops.save_state(np->ops.user, s->data, size) != 0) return -1;
  s->size = size;
  s->crc = 0;
  if (is_check_frame(np, frame)) {
    s->crc = game_print(np);
    if (s->crc == 0) s->crc = lh_np_crc32(0, s->data, size);
  }
  s->frame = frame;
  s->used = 1;
  return 0;
}

// Oublie les suppositions : l'état actuel est le bon.
static void settle(lh_np *np) {
  np->confirmed = np->frame;
  for (int i = 0; i < SNAPS; i++) np->snaps[i].used = 0;
}

// Avance [confirmed] tant que les images ont été jouées avec les vraies
// manettes.
static void confirm(lh_np *np) {
  while (np->confirmed != np->frame) {
    uint32_t f = np->confirmed;
    // L'état d'une image à comparer n'est sûr que maintenant.
    if (is_check_frame(np, f)) {
      snapshot *s = find_snap(np, f);
      if (s && s->used == 1) {
        s->used = 2;  // empreinte faite
        publish_check(np, f, s->crc);
      }
    }
    if (!all_pads(np, f)) return;
    for (int p = 0; p < LH_NP_MAX_PLAYERS; p++) {
      if (memcmp(&np->pads[p][f % RING], &np->played_pads[f % RING][p],
                 sizeof(lh_np_pad)) != 0) {
        return;
      }
    }
    np->confirmed++;
  }
}

// De vraies manettes sont arrivées : si une supposition était fausse, revient
// à l'état d'avant et rejoue jusqu'à l'image actuelle.
static void correct(lh_np *np) {
  confirm(np);
  if (np->confirmed == np->frame || !all_pads(np, np->confirmed)) return;
  const snapshot *from = find_snap(np, np->confirmed);
  if (!from ||
      np->ops.load_state(np->ops.user, from->data, from->size) != 0) {
    // Impossible de revenir en arrière : la prochaine empreinte verra la
    // différence, et l'hôte enverra son état.
    np->predict_off = 1;
    settle(np);
    return;
  }
  for (uint32_t f = np->confirmed; f != np->frame; f++) {
    if (f != np->confirmed && take_snap(np, f) != 0) np->predict_off = 1;
    guess_pads(np, f, np->played_pads[f % RING]);
    np->ops.replay(np->ops.user, np->played_pads[f % RING]);
  }
  confirm(np);
}

// --- Places (hôte) -------------------------------------------------------------

static int playing_guests(const lh_np *np) {
  int n = 0;
  for (int i = 0; i < LINKS; i++) {
    if (np->links[i].stage == LINK_PLAYING && !np->links[i].dead) n++;
  }
  return n;
}

static int free_ports(const lh_np *np) {
  int n = 0;
  for (int p = 0; p < LH_NP_MAX_PLAYERS; p++) {
    if (np->owner[p] == OWNER_IDLE) n++;
  }
  return n;
}

static int owned_by(const lh_np *np, int id) {
  int n = 0;
  for (int p = 0; p < LH_NP_MAX_PLAYERS; p++) {
    if (np->owner[p] == id) n++;
  }
  return n;
}

static void host_publish_players(lh_np *np) {
  unsigned used = 0;
  for (int p = 0; p < LH_NP_MAX_PLAYERS; p++) {
    if (np->owner[p] != OWNER_IDLE) used |= 1u << p;
  }
  int devices = 1 + playing_guests(np);
  np->st.used_ports = (int)used;
  np->st.devices = devices;
  np->st.my_ports = (int)my_ports(np);
  int worst = worst_guest_ping(np);
  if (worst < 0) worst = 0;
  if (worst > 65535) worst = 65535;
  uint8_t buf[5] = {(uint8_t)used, (uint8_t)devices, 0, 0,
                    (uint8_t)np->st.delay};
  put_u16(buf + 2, (uint16_t)worst);
  np->last_players_ms = now_ms();
  for (int i = 0; i < LINKS; i++) {
    np_link *l = &np->links[i];
    if (l->stage == LINK_PLAYING && !l->dead) send_msg(l, MSG_PLAYERS, buf, 5);
  }
}

// Donne à l'invité [l] des places libres, jusqu'à ce qu'il en ait autant que
// demandé. Il envoie ses manettes pour une place à partir de l'image qui suit
// la dernière manette au repos déjà partie : rien ne se chevauche.
static int host_give_seats(lh_np *np, np_link *l) {
  int given = 0;
  while (owned_by(np, l->id) < l->wanted) {
    int port = -1;
    for (int p = 0; p < LH_NP_MAX_PLAYERS && port < 0; p++) {
      if (np->owner[p] == OWNER_IDLE) port = p;
    }
    if (port < 0) break;
    np->owner[port] = l->id;
    uint8_t buf[5];
    buf[0] = (uint8_t)port;
    put_u32(buf + 1, np->known_upto[port] + 1u);
    send_msg(l, MSG_SEAT, buf, sizeof(buf));
    given++;
  }
  return given;
}

// L'hôte prend des places libres pour ses propres joueurs.
static int host_take_seats(lh_np *np) {
  int taken = 0;
  while (owned_by(np, 0) < np->players) {
    int port = -1;
    for (int p = 0; p < LH_NP_MAX_PLAYERS && port < 0; p++) {
      if (np->owner[p] == OWNER_IDLE) port = p;
    }
    if (port < 0) break;
    np->owner[port] = 0;
    taken++;
  }
  return taken;
}

// Un invité s'en va : ses places reviennent au repos à partir de sa dernière
// manette reçue, et la partie continue.
static void host_drop(lh_np *np, np_link *l) {
  int was_playing = l->stage == LINK_PLAYING;
  for (int p = 0; p < LH_NP_MAX_PLAYERS; p++) {
    if (np->owner[p] == l->id) np->owner[p] = OWNER_IDLE;
  }
  // Fermer tout de suite, avec des données pas encore lues, ferait perdre
  // au loin le dernier message (un refus…) : on ferme d'abord l'envoi.
  if (l->fd >= 0) {
    shutdown(l->fd, SHUT_WR);
    l->stage = LINK_CLOSING;
    l->dead = 0;
    l->phase_start_ms = now_ms();
  } else {
    link_close(l);
  }
  if (was_playing) {
    if (np->had_guest && playing_guests(np) == 0) {
      end_session(np, LH_NP_END_PEER_LEFT);
    } else {
      host_publish_players(np);
    }
  }
}

// Le premier invité arrive : la partie démarre à l'image actuelle, avec des
// manettes au repos pendant le délai.
static void host_start(lh_np *np) {
  clear_pads(np);
  lh_np_pad idle;
  memset(&idle, 0, sizeof(idle));
  for (int p = 0; p < LH_NP_MAX_PLAYERS; p++) {
    for (int i = 0; i < np->st.delay; i++) {
      store_pad(np, p, np->frame + (uint32_t)i, &idle);
    }
  }
  memset(np->mine, 0, sizeof(np->mine));
  settle(np);
  np->st.state = LH_NP_PLAYING;
  np->st.frame = np->frame;
}

// Accueille un invité entre deux images : départ, état, manettes déjà
// connues à partir de maintenant, puis ses places.
static void host_welcome(lh_np *np, np_link *l) {
  if (free_ports(np) == 0) {
    uint8_t reason = LH_NP_END_FULL;
    send_msg(l, MSG_REFUSE, &reason, 1);
    l->dead = 1;
    return;
  }
  if (np->st.state == LH_NP_WAITING) host_start(np);
  uint8_t buf[5];
  put_u32(buf, np->confirmed);
  buf[4] = (uint8_t)np->st.delay;
  send_msg(l, MSG_WELCOME, buf, sizeof(buf));
  host_send_state(np, l);
  for (int p = 0; p < LH_NP_MAX_PLAYERS; p++) {
    for (uint32_t f = np->confirmed; !after(f, np->known_upto[p]); f++) {
      if (has_pad(np, p, f)) send_input(l, np, p, f);
    }
  }
  l->stage = LINK_PLAYING;
  np->had_guest = 1;
  host_give_seats(np, l);
  host_publish_players(np);
}

// Hôte : envoie ses manettes (et celles des places libres) jusqu'à l'image
// « maintenant + délai ».
static void host_fill(lh_np *np, const lh_np_pad *local) {
  uint32_t target = np->frame + (uint32_t)np->st.delay;
  unsigned mine = my_ports(np);
  for (int p = 0; p < LH_NP_MAX_PLAYERS; p++) {
    if (np->owner[p] != 0 && np->owner[p] != OWNER_IDLE) continue;
    lh_np_pad pad;
    if (np->owner[p] == 0) {
      pad = local_pad(np, mine, p, local);
    } else {
      memset(&pad, 0, sizeof(pad));
    }
    while (after(target, np->known_upto[p])) {
      uint32_t f = np->known_upto[p] + 1u;
      store_pad(np, p, f, &pad);
      broadcast_input(np, p, f, -1);
    }
  }
}

// Invité : envoie les manettes de ses places jusqu'à « maintenant + délai ».
// Après un recalage vers l'avant, les images sautées reçoivent la même
// manette.
static void guest_fill(lh_np *np, const lh_np_pad *local) {
  uint32_t target = np->frame + (uint32_t)np->st.delay;
  unsigned mine = np->my_ports;
  for (int p = 0; p < LH_NP_MAX_PLAYERS; p++) {
    if (!(mine & (1u << p))) continue;
    lh_np_pad pad = local_pad(np, mine, p, local);
    while (after(target, np->known_upto[p])) {
      uint32_t f = np->known_upto[p] + 1u;
      store_pad(np, p, f, &pad);
      send_input(&np->links[0], np, p, f);
    }
  }
}

// --- Délai ---------------------------------------------------------------------

// Aller-retour retenu pour [l] : le pire des dernières mesures, pour que les
// à-coups du réseau ne fassent pas attendre.
static void record_ping(np_link *l, int ms) {
  l->ping_hist[l->ping_count % PING_HISTORY] = ms;
  l->ping_count++;
  int n = l->ping_count < PING_HISTORY ? l->ping_count : PING_HISTORY;
  int worst = 0;
  for (int i = 0; i < n; i++) {
    if (l->ping_hist[i] > worst) worst = l->ping_hist[i];
  }
  l->ping_ms = worst;
}

static int worst_guest_ping(const lh_np *np) {
  int worst = -1;
  for (int i = 0; i < LINKS; i++) {
    const np_link *l = &np->links[i];
    if (l->stage == LINK_PLAYING && !l->dead && l->ping_ms > worst) {
      worst = l->ping_ms;
    }
  }
  return worst;
}

// Images d'avance qu'il faut pour un trajet de [ms] en sens unique.
static int frames_for(int ms) {
  int frames = (int)((ms + JITTER_MS) / FRAME_MS + 0.999) + 1;
  return frames;
}

// Chaque appareil envoie ses manettes assez tôt pour qu'elles arrivent chez
// tous les autres avant d'être jouées. Le délai peut changer en pleine
// partie sans rien casser : plus long, les images en plus reçoivent la même
// manette ; plus court, on attend simplement que l'image rattrape ce qui est
// déjà parti. Il monte tout de suite, et redescend doucement.
static void adapt_delay(lh_np *np) {
  int one_way;
  if (np->is_host) {
    int worst = worst_guest_ping(np);
    if (worst < 0) return;
    one_way = worst / 2;
  } else {
    int mine = np->links[0].ping_ms;
    if (mine < 0) return;
    // Vers un autre invité, ça passe par l'hôte : les deux trajets.
    // À deux appareils, il n'y a que le trajet jusqu'à l'hôte.
    int far = np->far_ms > mine ? np->far_ms : mine;
    one_way = np->st.devices > 2 ? mine / 2 + far / 2 : mine / 2;
  }
  uint64_t now = now_ms();
  if (np->extra > 0 && now - np->extra_changed_ms > STALL_CALM_MS) {
    np->extra--;
    np->extra_changed_ms = now;
  }
  int want = frames_for(one_way);
  if (np->predict > 0 && want > PREDICT_MAX_DELAY) want = PREDICT_MAX_DELAY;
  want += np->extra;
  if (want < np->base_delay) want = np->base_delay;
  if (want > LH_NP_MAX_DELAY) want = LH_NP_MAX_DELAY;
  if (want > np->st.delay) {
    np->st.delay = want;
    np->delay_changed_ms = now;
  } else if (want < np->st.delay && now - np->delay_changed_ms > DELAY_DOWN_MS) {
    np->st.delay--;
    np->delay_changed_ms = now;
  }
}

// Une image vient enfin de pouvoir tourner après [ms] d'attente.
static void note_stall(lh_np *np, int ms) {
  if (ms < STALL_MS || ms > STALL_MAX_MS || np->played < 60) return;
  uint64_t now = now_ms();
  if (np->extra < EXTRA_MAX && now - np->extra_changed_ms > STALL_RAISE_MS) {
    np->extra++;
    np->extra_changed_ms = now;
  }
}

// Invité : compare les manettes de l'hôte reçues d'avance à ce qu'on aurait
// si les deux appareils jouaient la même image au même moment. La place 0 est
// toujours à l'hôte.
static void measure_drift(lh_np *np) {
  const np_link *l = &np->links[0];
  if (np->is_host || l->ping_count == 0 || np->played < 2) {
    np->drift = 0;
    return;
  }
  int n = l->ping_count < PING_HISTORY ? l->ping_count : PING_HISTORY;
  int best = l->ping_hist[0];
  for (int i = 1; i < n; i++) {
    if (l->ping_hist[i] < best) best = l->ping_hist[i];
  }
  double ahead = (double)(int32_t)(np->known_upto[0] - np->frame);
  // Un hôte plus ancien ne dit pas son délai : on le suppose comme le nôtre.
  int host_delay = np->host_delay > 0 ? np->host_delay : np->st.delay;
  double fair = (host_delay + np->st.delay) / 2.0 - best / 2.0 / FRAME_MS;
  double off = ahead - fair;
  // Un gros retard (recalage, appareil gelé) se rattrape tout de suite.
  if (off > 4) np->drift = off;
  else np->drift += (off - np->drift) / 16.0;
}

// --- Réception -------------------------------------------------------------

// Deux appareils d'une même partie restent à quelques images l'un de l'autre.
static int is_near(const lh_np *np, uint32_t frame) {
  return after(np->frame + RING / 2, frame) && !after(np->frame, frame + RING / 2);
}

static void host_handle(lh_np *np, np_link *l, uint8_t type, const uint8_t *p,
                        uint32_t len) {
  switch (type) {
    case MSG_HELLO: {
      if (l->stage != LINK_HELLO) break;
      if (len < 7 || memcmp(p, "VJNP", 4) != 0) {
        l->dead = 1;
        break;
      }
      uint8_t reason = 0;
      if (get_u16(p + 4) != LH_NP_VERSION) {
        reason = LH_NP_END_VERSION;
      } else {
        size_t id_len = len - 7;
        if (id_len != strlen(np->content_id) ||
            memcmp(p + 7, np->content_id, id_len) != 0) {
          reason = LH_NP_END_OTHER_GAME;
        } else if (free_ports(np) == 0) {
          reason = LH_NP_END_FULL;
        }
      }
      if (reason) {
        send_msg(l, MSG_REFUSE, &reason, 1);
        l->dead = 1;
        break;
      }
      int wanted = p[6];
      l->wanted = wanted < 1 ? 1 : wanted > LH_NP_MAX_PLAYERS ? LH_NP_MAX_PLAYERS
                                                             : wanted;
      l->stage = LINK_PENDING;
      break;
    }
    case MSG_INPUT: {
      if (l->stage != LINK_PLAYING || len < 5 + PAD_BYTES) break;
      uint32_t frame = get_u32(p);
      int port = p[4];
      if (port >= LH_NP_MAX_PLAYERS || np->owner[port] != l->id) break;
      // Les manettes d'une place arrivent dans l'ordre, sans trou.
      if (!after(frame, np->known_upto[port])) break;
      if (frame != np->known_upto[port] + 1u ||
          !after(np->frame + RING / 2, frame)) {
        l->dead = 1;
        break;
      }
      lh_np_pad pad;
      pad_get(p + 5, &pad);
      store_pad(np, port, frame, &pad);
      broadcast_input(np, port, frame, l->id);
      break;
    }
    case MSG_SEATS:
      if (l->stage != LINK_PLAYING || len < 1) break;
      if (p[0] > l->wanted) {
        l->wanted = p[0] > LH_NP_MAX_PLAYERS ? LH_NP_MAX_PLAYERS : p[0];
        if (host_give_seats(np, l)) host_publish_players(np);
      }
      break;
    case MSG_CHECK:
      if (l->stage != LINK_PLAYING || len < 8) break;
      remember_check(l->theirs, get_u32(p), get_u32(p + 4));
      host_compare(np, l, get_u32(p));
      break;
    case MSG_PING:
      if (len == 8 && !is_busy(l)) send_msg(l, MSG_PONG, p, len);
      break;
    case MSG_PONG:
      if (len >= 8) {
        uint64_t sent = (uint64_t)get_u32(p) | ((uint64_t)get_u32(p + 4) << 32);
        uint64_t now = now_ms();
        record_ping(l, now >= sent ? (int)(now - sent) : 0);
      }
      break;
    case MSG_BYE:
      l->dead = 1;
      break;
    default:
      break;
  }
}

static void guest_handle(lh_np *np, np_link *l, uint8_t type, const uint8_t *p,
                         uint32_t len) {
  switch (type) {
    case MSG_REFUSE:
      end_session(np, len >= 1 ? p[0] : LH_NP_END_PROTOCOL);
      break;
    case MSG_WELCOME:
      if (len < 5) break;
      np->welcome_frame = get_u32(p);
      np->st.delay = p[4] < 1 ? 1 : p[4] > LH_NP_MAX_DELAY ? LH_NP_MAX_DELAY : p[4];
      np->base_delay = np->st.delay;
      np->has_welcome = 1;
      break;
    case MSG_STATE: {
      if (len < 4) break;
      uint32_t frame = get_u32(p);
      if (np->st.state == LH_NP_PLAYING && !is_near(np, frame)) {
        end_session(np, LH_NP_END_PROTOCOL);
        break;
      }
      if (len > 4 && np->ops.load_state(np->ops.user, p + 4, len - 4) != 0) {
        uint8_t bye = 0;
        send_msg(l, MSG_BYE, &bye, 1);
        end_session(np, LH_NP_END_STATE_FAILED);
        break;
      }
      if (np->st.state == LH_NP_PLAYING) {
        // Recalage : on reprend à l'image de l'hôte. Les manettes déjà
        // connues restent valables, celles qui manquent seront envoyées.
        np->frame = frame;
        settle(np);
        np->predict_off = 1;
        np->st.resyncs++;
      } else if (np->has_welcome) {
        clear_pads(np);
        np->frame = frame;
        settle(np);
        np->my_ports = 0;
        np->st.state = LH_NP_PLAYING;
        np->st.frame = frame;
        l->stage = LINK_PLAYING;
      }
      break;
    }
    case MSG_INPUT: {
      if (np->st.state != LH_NP_PLAYING || len < 5 + PAD_BYTES) break;
      uint32_t frame = get_u32(p);
      int port = p[4];
      if (port >= LH_NP_MAX_PLAYERS || (np->my_ports & (1u << port))) break;
      // Trop vieux (déjà joué et recyclé) : ignoré.
      if (after(np->frame, frame + RING / 2)) break;
      if (!after(np->frame + RING / 2, frame)) {
        end_session(np, LH_NP_END_PROTOCOL);
        break;
      }
      lh_np_pad pad;
      pad_get(p + 5, &pad);
      store_pad(np, port, frame, &pad);
      break;
    }
    case MSG_SEAT: {
      if (np->st.state != LH_NP_PLAYING || len < 5 || p[0] >= LH_NP_MAX_PLAYERS) {
        break;
      }
      int port = p[0];
      uint32_t first = get_u32(p + 1);
      if (!is_near(np, first)) {
        end_session(np, LH_NP_END_PROTOCOL);
        break;
      }
      np->my_ports |= (uint8_t)(1u << port);
      np->known_upto[port] = first - 1u;
      np->st.my_ports = np->my_ports;
      break;
    }
    case MSG_PLAYERS:
      if (len < 2) break;
      np->st.used_ports = p[0];
      np->st.devices = p[1];
      if (len >= 4) np->far_ms = get_u16(p + 2);
      if (len >= 5) np->host_delay = p[4];
      break;
    case MSG_PING:
      if (len == 8) send_msg(l, MSG_PONG, p, len);
      break;
    case MSG_PONG:
      if (len >= 8) {
        uint64_t sent = (uint64_t)get_u32(p) | ((uint64_t)get_u32(p + 4) << 32);
        uint64_t now = now_ms();
        record_ping(l, now >= sent ? (int)(now - sent) : 0);
        np->st.ping_ms = l->ping_ms;
      }
      break;
    case MSG_BYE:
      end_session(np, LH_NP_END_PEER_LEFT);
      break;
    default:
      break;
  }
}

// Lit ce qui est arrivé sur [l]. -1 si la liaison est coupée ou illisible.
static int read_in(lh_np *np, np_link *l) {
  const uint32_t longest = np->is_host ? MAX_GUEST_MESSAGE : MAX_MESSAGE;
  int broken = 0;
  for (int round = 0; round < 64; round++) {
    // De quoi tenir un message entier : la suite attendra l'image suivante.
    if (l->in_len > longest + 65536u) break;
    if (l->in_cap - l->in_len < 65536) {
      size_t cap = l->in_cap ? l->in_cap * 2 : 131072;
      uint8_t *p = (uint8_t *)realloc(l->in, cap);
      if (!p) return -1;
      l->in = p;
      l->in_cap = cap;
    }
    ssize_t n = recv(l->fd, l->in + l->in_len, l->in_cap - l->in_len, 0);
    if (n > 0) {
      l->in_len += (size_t)n;
      l->last_rx_ms = now_ms();
      continue;
    }
    if (n < 0 && errno == EINTR) continue;
    if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) break;
    // Coupée : on traite quand même ce qui est déjà arrivé (un refus…).
    broken = 1;
    break;
  }
  size_t off = 0;
  while (l->in_len - off >= 5) {
    uint8_t type = l->in[off];
    uint32_t len = get_u32(l->in + off + 1);
    if (len > longest) {
      broken = 1;
      if (!np->is_host) end_session(np, LH_NP_END_PROTOCOL);
      break;
    }
    if (l->in_len - off < 5 + (size_t)len) break;
    if (np->is_host) {
      host_handle(np, l, type, l->in + off + 5, len);
    } else {
      guest_handle(np, l, type, l->in + off + 5, len);
    }
    off += 5 + (size_t)len;
    // Un état reçu se traite seul : il change l'image courante.
    if (type == MSG_STATE && !broken) break;
    if (np->st.state == LH_NP_ENDED || l->dead) break;
  }
  if (off > 0) {
    memmove(l->in, l->in + off, l->in_len - off);
    l->in_len -= off;
  }
  return broken ? -1 : 0;
}

// --- Connexion -------------------------------------------------------------

static void send_hello(lh_np *np) {
  uint8_t head[7];
  memcpy(head, "VJNP", 4);
  put_u16(head + 4, LH_NP_VERSION);
  head[6] = (uint8_t)np->players;
  np->seats_asked = np->players;
  send_msg2(&np->links[0], MSG_HELLO, head, 7, np->content_id,
            strlen(np->content_id));
}

static void guest_connected(lh_np *np) {
  np_link *l = &np->links[0];
  link_open(l, l->fd, LINK_HELLO);
  np->st.state = LH_NP_CONNECTING;
  send_hello(np);
}

static void try_next_address(lh_np *np) {
  np_link *l = &np->links[0];
  while (np->addr_next) {
    struct addrinfo *ai = np->addr_next;
    np->addr_next = ai->ai_next;
    int fd = socket(ai->ai_family, ai->ai_socktype, ai->ai_protocol);
    if (fd < 0) continue;
    tune_socket(fd);
    int rc = connect(fd, ai->ai_addr, ai->ai_addrlen);
    if (rc == 0 || errno == EINPROGRESS) {
      l->fd = fd;
      l->stage = LINK_DIALING;
      np->attempt_start_ms = now_ms();
      if (rc == 0) guest_connected(np);
      return;
    }
    close(fd);
  }
  end_session(np, LH_NP_END_UNREACHABLE);
}

static void guest_dial(lh_np *np) {
  np_link *l = &np->links[0];
  if (l->stage != LINK_DIALING && l->stage != LINK_FREE) return;
  if (l->fd < 0) {
    try_next_address(np);
    return;
  }
  struct pollfd pfd = {l->fd, POLLOUT, 0};
  if (poll(&pfd, 1, 0) > 0) {
    int err = 0;
    socklen_t len = sizeof(err);
    getsockopt(l->fd, SOL_SOCKET, SO_ERROR, &err, &len);
    if (err == 0) {
      guest_connected(np);
      return;
    }
    close(l->fd);
    l->fd = -1;
    try_next_address(np);
    return;
  }
  uint64_t now = now_ms();
  if (now - np->attempt_start_ms > CONNECT_TIMEOUT_MS / 2 && np->addr_next) {
    close(l->fd);
    l->fd = -1;
    try_next_address(np);
  } else if (now - l->phase_start_ms > CONNECT_TIMEOUT_MS) {
    end_session(np, LH_NP_END_UNREACHABLE);
  }
}

// Hôte : range une nouvelle liaison. -1 s'il n'y a plus d'emplacement.
static int host_adopt(lh_np *np, int fd) {
  for (int i = 0; i < LINKS; i++) {
    np_link *l = &np->links[i];
    if (l->stage != LINK_FREE) continue;
    tune_socket(fd);
    link_open(l, fd, LINK_HELLO);
    return 0;
  }
  return -1;
}

static void host_accept(lh_np *np) {
  if (np->listen_fd < 0) return;
  for (int round = 0; round < 4; round++) {
    int fd = accept(np->listen_fd, NULL, NULL);
    if (fd < 0) return;
    if (host_adopt(np, fd) != 0) {
      // Plus d'emplacement : on le dit, sans attendre.
      uint8_t msg[6] = {MSG_REFUSE, 1, 0, 0, 0, LH_NP_END_FULL};
      set_nonblocking(fd);
      (void)!send(fd, msg, sizeof(msg), MSG_NOSIGNAL);
      close(fd);
    }
  }
}

static void ping_link(np_link *l, uint64_t now) {
  if (now - l->last_ping_ms < PING_EVERY_MS) return;
  l->last_ping_ms = now;
  uint8_t buf[8];
  put_u32(buf, (uint32_t)now);
  put_u32(buf + 4, (uint32_t)(now >> 32));
  send_msg(l, MSG_PING, buf, sizeof(buf));
}

static void host_pump(lh_np *np) {
  host_accept(np);
  for (int i = 0; i < LINKS; i++) {
    np_link *l = &np->links[i];
    if (l->stage == LINK_FREE) continue;
    if (l->stage == LINK_CLOSING) {
      uint8_t junk[4096];
      ssize_t n;
      while ((n = recv(l->fd, junk, sizeof(junk), 0)) > 0) {
      }
      if (n == 0 || (n < 0 && errno != EAGAIN && errno != EWOULDBLOCK &&
                     errno != EINTR) ||
          now_ms() - l->phase_start_ms > CLOSING_MS) {
        link_close(l);
      }
      continue;
    }
    int broken = flush_out(l) != 0;
    if (!broken && !l->dead) broken = read_in(np, l) != 0;
    if (!broken && !l->dead) {
      uint64_t now = now_ms();
      ping_link(l, now);
      if (l->stage != LINK_PLAYING &&
          now - l->phase_start_ms > HANDSHAKE_TIMEOUT_MS) {
        l->dead = 1;
      } else if (now - l->last_rx_ms > SILENCE_TIMEOUT_MS) {
        l->dead = 1;
      }
    }
    if (l->dead && !broken) flush_out(l);  // un refus ou un adieu part
    if (broken || l->dead) host_drop(np, l);
  }
}

static void guest_pump(lh_np *np) {
  if (np->st.state == LH_NP_ENDED) return;
  np_link *l = &np->links[0];
  guest_dial(np);
  if (np->st.state == LH_NP_ENDED || l->stage == LINK_DIALING ||
      l->stage == LINK_FREE) {
    return;
  }
  if (flush_out(l) != 0) {
    end_session(np, LH_NP_END_PEER_LEFT);
    return;
  }
  if (l->out_len - l->out_off > GUEST_OUT_MAX) {
    end_session(np, LH_NP_END_PEER_LEFT);
    return;
  }
  if (read_in(np, l) != 0) end_session(np, LH_NP_END_PEER_LEFT);
  if (np->st.state == LH_NP_ENDED) {
    // Un adieu préparé en lisant (état illisible…) part quand même.
    flush_out(l);
    return;
  }
  uint64_t now = now_ms();
  ping_link(l, now);
  if (np->st.state == LH_NP_CONNECTING &&
      now - l->phase_start_ms > HANDSHAKE_TIMEOUT_MS) {
    end_session(np, LH_NP_END_UNREACHABLE);
  } else if (now - l->last_rx_ms > SILENCE_TIMEOUT_MS) {
    end_session(np, LH_NP_END_PEER_LEFT);
  }
}

static void flush_all(lh_np *np) {
  for (int i = 0; i < LINKS; i++) {
    np_link *l = &np->links[i];
    if (l->stage == LINK_FREE || l->stage == LINK_DIALING ||
        l->stage == LINK_CLOSING) {
      continue;
    }
    if (flush_out(l) != 0) {
      if (np->is_host) {
        host_drop(np, l);
      } else {
        end_session(np, LH_NP_END_PEER_LEFT);
      }
    }
    if (!np->is_host) break;
  }
}

// Entre deux images : arrivées, places, recalages.
static void host_between_frames(lh_np *np, const lh_np_pad *local) {
  if (np->st.state == LH_NP_PLAYING && local) host_fill(np, local);
  if (host_take_seats(np) && np->st.state == LH_NP_PLAYING) {
    host_publish_players(np);
  }
  for (int i = 0; i < LINKS; i++) {
    np_link *l = &np->links[i];
    if (l->stage == LINK_PENDING && !l->dead) host_welcome(np, l);
  }
  for (int i = 0; i < LINKS; i++) {
    np_link *l = &np->links[i];
    // Un seul état à la fois : le suivant part quand celui d'avant est arrivé.
    if (l->stage == LINK_PLAYING && !l->dead && l->resync_pending && !is_busy(l)) {
      l->resync_pending = 0;
      l->has_resynced = 1;
      l->last_resync_frame = np->frame;
      np->predict_off = 1;
      np->st.resyncs++;
      host_send_state(np, l);
    }
  }
  np->st.ping_ms = worst_guest_ping(np);
  np->st.my_ports = (int)my_ports(np);
  if (np->st.state == LH_NP_PLAYING) {
    // Les invités apprennent régulièrement le pire trajet, pour leur délai.
    if (now_ms() - np->last_players_ms >= PLAYERS_EVERY_MS) {
      host_publish_players(np);
    }
    adapt_delay(np);
  }
}

// --- API -------------------------------------------------------------------

static lh_np *alloc_np(int is_host, const char *content_id, int delay,
                       lh_np_ops ops) {
  if (!ops.save_state || !ops.load_state || !ops.state_size) return NULL;
  lh_np *np = (lh_np *)calloc(1, sizeof(*np));
  if (!np) return NULL;
  np->ops = ops;
  np->is_host = is_host;
  np->listen_fd = -1;
  for (int i = 0; i < LINKS; i++) {
    np->links[i].fd = -1;
    np->links[i].id = is_host ? i + 1 : 0;
  }
  snprintf(np->content_id, sizeof(np->content_id), "%s",
           content_id ? content_id : "");
  if (delay < 1) delay = LH_NP_DEFAULT_DELAY;
  if (delay > LH_NP_MAX_DELAY) delay = LH_NP_MAX_DELAY;
  np->st.delay = delay;
  np->base_delay = delay;
  np->st.is_host = is_host;
  np->st.ping_ms = -1;
  np->st.devices = 1;
  np->st.state = is_host ? LH_NP_WAITING : LH_NP_CONNECTING;
  np->players = 1;
  for (int p = 0; p < LH_NP_MAX_PLAYERS; p++) {
    np->owner[p] = OWNER_IDLE;
    np->known_upto[p] = UINT32_MAX;  // = image -1
  }
  if (is_host) {
    np->owner[0] = 0;
    np->st.my_ports = 1;
    np->st.used_ports = 1;
  }
  clear_pads(np);
  np->links[0].phase_start_ms = now_ms();
  return np;
}

static int listen_on(int port) {
  int fd = socket(AF_INET6, SOCK_STREAM, 0);
  int one = 1, zero = 0;
  if (fd >= 0) {
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
    setsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &zero, sizeof(zero));
    struct sockaddr_in6 a;
    memset(&a, 0, sizeof(a));
    a.sin6_family = AF_INET6;
    a.sin6_addr = in6addr_any;
    a.sin6_port = htons((uint16_t)port);
    if (bind(fd, (struct sockaddr *)&a, sizeof(a)) == 0 && listen(fd, 4) == 0) {
      set_nonblocking(fd);
      return fd;
    }
    close(fd);
  }
  fd = socket(AF_INET, SOCK_STREAM, 0);
  if (fd < 0) return -1;
  setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
  struct sockaddr_in a4;
  memset(&a4, 0, sizeof(a4));
  a4.sin_family = AF_INET;
  a4.sin_addr.s_addr = htonl(INADDR_ANY);
  a4.sin_port = htons((uint16_t)port);
  if (bind(fd, (struct sockaddr *)&a4, sizeof(a4)) != 0 || listen(fd, 4) != 0) {
    close(fd);
    return -1;
  }
  set_nonblocking(fd);
  return fd;
}

lh_np *lh_np_host(int port, const char *content_id, int delay, lh_np_ops ops) {
  lh_np *np = alloc_np(1, content_id, delay, ops);
  if (!np) return NULL;
  np->listen_fd = listen_on(port > 0 ? port : LH_NP_DEFAULT_PORT);
  if (np->listen_fd < 0) {
    free(np);
    return NULL;
  }
  return np;
}

lh_np *lh_np_join(const char *address, int port, const char *content_id,
                  lh_np_ops ops) {
  if (!address || !*address) return NULL;
  lh_np *np = alloc_np(0, content_id, LH_NP_DEFAULT_DELAY, ops);
  if (!np) return NULL;
  char service[16];
  snprintf(service, sizeof(service), "%d", port > 0 ? port : LH_NP_DEFAULT_PORT);
  struct addrinfo hints;
  memset(&hints, 0, sizeof(hints));
  hints.ai_family = AF_UNSPEC;
  hints.ai_socktype = SOCK_STREAM;
  hints.ai_flags = AI_NUMERICSERV;
  if (getaddrinfo(address, service, &hints, &np->addrs) != 0 || !np->addrs) {
    // L'adresse ne mène nulle part : on le dira au premier appel.
    np->addrs = NULL;
  }
  np->addr_next = np->addrs;
  return np;
}

lh_np *lh_np_from_socket(int fd, int is_host, const char *content_id,
                         int delay, lh_np_ops ops) {
  if (fd < 0) return NULL;
  lh_np *np = alloc_np(is_host, content_id, delay, ops);
  if (!np) return NULL;
  if (is_host) {
    host_adopt(np, fd);
  } else {
    tune_socket(fd);
    np->links[0].fd = fd;
    guest_connected(np);
  }
  return np;
}

int lh_np_add_socket(lh_np *np, int fd) {
  if (!np || !np->is_host || fd < 0 || np->st.state == LH_NP_ENDED) return -1;
  return host_adopt(np, fd);
}

void lh_np_set_players(lh_np *np, int players) {
  if (!np) return;
  if (players < 1) players = 1;
  if (players > LH_NP_MAX_PLAYERS) players = LH_NP_MAX_PLAYERS;
  np->players = players;
}

int lh_np_frame(lh_np *np, const lh_np_pad *local,
                lh_np_pad out[LH_NP_MAX_PLAYERS]) {
  if (!np) return -1;
  if (np->st.state == LH_NP_ENDED) return -1;
  if (np->is_host) {
    host_pump(np);
    if (np->st.state != LH_NP_ENDED) host_between_frames(np, local);
  } else {
    guest_pump(np);
    if (np->st.state == LH_NP_PLAYING) {
      adapt_delay(np);
      if (local) guest_fill(np, local);
      if (np->players > np->seats_asked) {
        np->seats_asked = np->players;
        uint8_t n = (uint8_t)np->players;
        send_msg(&np->links[0], MSG_SEATS, &n, 1);
      }
    }
  }
  flush_all(np);
  if (np->st.state == LH_NP_ENDED) return -1;
  if (np->st.state != LH_NP_PLAYING || !local) return 0;

  correct(np);
  const int known = all_pads(np, np->frame);
  int guessed = 0;
  if (!known && np->predict > 0 && !np->predict_off &&
      np->frame - np->confirmed < (uint32_t)np->predict) {
    if (take_snap(np, np->frame) == 0) guessed = 1;
    else np->predict_off = 1;
  }
  if (!known && !guessed) {
    uint64_t now = now_ms();
    if (!np->waiting) {
      np->waiting = 1;
      np->wait_start_ms = now;
    }
    np->st.waiting_ms = (int)(now - np->wait_start_ms);
    return 0;
  }
  if (np->waiting) note_stall(np, (int)(now_ms() - np->wait_start_ms));
  np->waiting = 0;
  np->st.waiting_ms = 0;
  np->played++;
  measure_drift(np);

  if (known) take_check(np);
  guess_pads(np, np->frame, out);
  memcpy(np->played_pads[np->frame % RING], out,
         sizeof(lh_np_pad) * LH_NP_MAX_PLAYERS);
  np->frame++;
  if (known) np->confirmed = np->frame;
  np->st.frame = np->frame;
  // Une divergence vue ici fait partir le recalage au prochain appel, au
  // début de l'image suivante.
  return 1;
}

void lh_np_get_status(const lh_np *np, lh_np_status *out) {
  if (!out) return;
  if (!np) {
    memset(out, 0, sizeof(*out));
    out->state = LH_NP_ENDED;
    return;
  }
  *out = np->st;
}

void lh_np_set_predict(lh_np *np, int frames) {
  if (!np) return;
  if (!np->ops.replay || np->predict_off || frames < 0) frames = 0;
  if (frames > LH_NP_MAX_PREDICT) frames = LH_NP_MAX_PREDICT;
  np->predict = frames;
}

double lh_np_drift(const lh_np *np) {
  return np && np->st.state == LH_NP_PLAYING ? np->drift : 0;
}

void lh_np_destroy(lh_np *np) {
  if (!np) return;
  for (int i = 0; i < LINKS; i++) {
    np_link *l = &np->links[i];
    if (l->fd < 0) continue;
    if (l->stage != LINK_DIALING && l->stage != LINK_FREE &&
        l->stage != LINK_CLOSING && np->st.state != LH_NP_ENDED) {
      uint8_t bye = 0;
      send_msg(l, MSG_BYE, &bye, 1);
      flush_out(l);
    }
    close(l->fd);
    free(l->in);
    free(l->out);
  }
  for (int i = 0; i < LINKS; i++) {
    if (np->links[i].fd < 0) {
      free(np->links[i].in);
      free(np->links[i].out);
    }
  }
  for (int i = 0; i < SNAPS; i++) free(np->snaps[i].data);
  if (np->listen_fd >= 0) close(np->listen_fd);
  if (np->addrs) freeaddrinfo(np->addrs);
  free(np);
}

#endif
