// Jeu en réseau à deux : voir lh_netplay.h pour le principe.
//
// Messages sur le flux : [type u8][longueur u32 LE][contenu]. Entiers en
// petit-boutiste.
//   HELLO   (invité → hôte) : "VJNP", version u16, identifiant du jeu (texte)
//   REFUSE  (hôte → invité) : raison u8 (lh_np_end)
//   WELCOME (hôte → invité) : image de départ u32, délai u8
//   STATE   (hôte → invité) : image u32, état sauvegardé
//   INPUT   : image u32, manette (14 octets)
//   CHECK   (invité → hôte) : image u32, empreinte u32
//   PING / PONG : horodatage u64 renvoyé tel quel
//   BYE     : départ volontaire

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
int lh_np_frame(lh_np *np, const lh_np_pad *local, lh_np_pad out[2]) {
  (void)np; (void)local; (void)out;
  return -1;
}
void lh_np_get_status(const lh_np *np, lh_np_status *out) {
  (void)np;
  if (out) memset(out, 0, sizeof(*out));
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
};

#define RING 256
#define PAD_BYTES 14
#define MAX_MESSAGE (96u << 20)
#define CONNECT_TIMEOUT_MS 15000
#define HANDSHAKE_TIMEOUT_MS 30000
#define SILENCE_TIMEOUT_MS 20000
#define PING_EVERY_MS 1000
#define CHECK_SLOTS 8

typedef struct {
  uint32_t frame;
  uint32_t crc;
  int used;
} check_slot;

struct lh_np {
  lh_np_ops ops;
  int is_host;
  int listen_fd;
  int fd;
  int connected;  // liaison TCP établie
  char content_id[128];

  // Invité : adresses à essayer.
  struct addrinfo *addrs;
  struct addrinfo *addr_next;
  uint64_t attempt_start_ms;

  lh_np_status st;
  uint64_t phase_start_ms;
  uint64_t last_rx_ms;
  uint64_t last_ping_ms;
  uint64_t wait_start_ms;
  int waiting;

  uint8_t *in;
  size_t in_len, in_cap;
  uint8_t *out;
  size_t out_len, out_off, out_cap;

  // Hôte : il faut envoyer l'état (départ ou recalage) dès que possible.
  int send_start;
  int resync_pending;
  // Invité : départ reçu.
  uint32_t welcome_frame;
  int has_welcome;

  uint32_t frame;
  uint32_t local_sent_upto;  // dernière image dont la manette locale est partie
  lh_np_pad local[RING];
  uint32_t local_frame[RING];
  lh_np_pad remote[RING];
  uint32_t remote_frame[RING];

  check_slot mine[CHECK_SLOTS];
  check_slot theirs[CHECK_SLOTS];
  uint32_t last_resync_frame;
  int has_resynced;
  int mismatch_after_resync;
};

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

// --- Envoi -----------------------------------------------------------------

static int out_reserve(lh_np *np, size_t extra) {
  if (np->out_off > 0 && np->out_off == np->out_len) {
    np->out_off = np->out_len = 0;
  }
  if (np->out_len + extra <= np->out_cap) return 0;
  // Récupère d'abord la place déjà envoyée.
  if (np->out_off > 0) {
    memmove(np->out, np->out + np->out_off, np->out_len - np->out_off);
    np->out_len -= np->out_off;
    np->out_off = 0;
    if (np->out_len + extra <= np->out_cap) return 0;
  }
  size_t cap = np->out_cap ? np->out_cap : 4096;
  while (cap < np->out_len + extra) cap *= 2;
  uint8_t *p = (uint8_t *)realloc(np->out, cap);
  if (!p) return -1;
  np->out = p;
  np->out_cap = cap;
  return 0;
}

static void send_msg2(lh_np *np, uint8_t type, const void *a, size_t alen,
                      const void *b, size_t blen) {
  if (np->st.state == LH_NP_ENDED && type != MSG_BYE && type != MSG_REFUSE) {
    return;
  }
  if (out_reserve(np, 5 + alen + blen) != 0) {
    end_session(np, LH_NP_END_PROTOCOL);
    return;
  }
  uint8_t *p = np->out + np->out_len;
  p[0] = type;
  put_u32(p + 1, (uint32_t)(alen + blen));
  if (alen) memcpy(p + 5, a, alen);
  if (blen) memcpy(p + 5 + alen, b, blen);
  np->out_len += 5 + alen + blen;
}

static void send_msg(lh_np *np, uint8_t type, const void *data, size_t len) {
  send_msg2(np, type, data, len, NULL, 0);
}

static void flush_out(lh_np *np) {
  if (np->fd < 0 || !np->connected) return;
  while (np->out_off < np->out_len) {
    ssize_t n = send(np->fd, np->out + np->out_off, np->out_len - np->out_off,
                     MSG_NOSIGNAL);
    if (n > 0) {
      np->out_off += (size_t)n;
      continue;
    }
    if (n < 0 && errno == EINTR) continue;
    if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) return;
    end_session(np, LH_NP_END_PEER_LEFT);
    return;
  }
  np->out_off = np->out_len = 0;
}

// --- Images ----------------------------------------------------------------

static void store_local(lh_np *np, uint32_t frame, const lh_np_pad *pad) {
  np->local[frame % RING] = *pad;
  np->local_frame[frame % RING] = frame;
}

static void store_remote(lh_np *np, uint32_t frame, const lh_np_pad *pad) {
  np->remote[frame % RING] = *pad;
  np->remote_frame[frame % RING] = frame;
}

static int has_remote(const lh_np *np, uint32_t frame) {
  return np->remote_frame[frame % RING] == frame;
}

static void send_input(lh_np *np, uint32_t frame) {
  uint8_t buf[4 + PAD_BYTES];
  put_u32(buf, frame);
  pad_put(buf + 4, &np->local[frame % RING]);
  send_msg(np, MSG_INPUT, buf, sizeof(buf));
}

// Les deux côtés partent de [frame] avec des manettes au repos pendant le
// délai.
static void start_playing(lh_np *np, uint32_t frame) {
  for (int i = 0; i < RING; i++) {
    np->local_frame[i] = UINT32_MAX;
    np->remote_frame[i] = UINT32_MAX;
  }
  lh_np_pad idle;
  memset(&idle, 0, sizeof(idle));
  for (int i = 0; i < np->st.delay; i++) {
    store_local(np, frame + (uint32_t)i, &idle);
    store_remote(np, frame + (uint32_t)i, &idle);
  }
  np->frame = frame;
  np->local_sent_upto = frame + (uint32_t)np->st.delay - 1;
  memset(np->mine, 0, sizeof(np->mine));
  memset(np->theirs, 0, sizeof(np->theirs));
  np->st.state = LH_NP_PLAYING;
  np->st.frame = frame;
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

static void host_send_state(lh_np *np) {
  size_t size = 0;
  uint8_t *state = save_now(np, &size);
  uint8_t head[4];
  put_u32(head, np->frame);
  // Un cœur sans sauvegarde d'état : on envoie un état vide, l'invité part
  // de zéro lui aussi (ça ne marche que pour un tout début de partie).
  send_msg2(np, MSG_STATE, head, 4, state, state ? size : 0);
  free(state);
}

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

// Hôte : compare les deux empreintes de [frame] si elles sont là.
static void host_compare(lh_np *np, uint32_t frame) {
  if (np->st.checks_off) return;
  const check_slot *a = find_check(np->mine, frame);
  const check_slot *b = find_check(np->theirs, frame);
  if (!a || !b) return;
  if (a->crc == b->crc) {
    np->mismatch_after_resync = 0;
    return;
  }
  // Une divergence juste après un recalage : l'état de ce cœur contient
  // des choses propres à chaque appareil, les empreintes ne veulent rien
  // dire. On arrête de comparer plutôt que de recaler sans fin.
  if (np->has_resynced && np->last_resync_frame + LH_NP_CHECK_EVERY >= frame) {
    if (++np->mismatch_after_resync >= 2) {
      np->st.checks_off = 1;
      return;
    }
  }
  np->resync_pending = 1;
}

static void take_check(lh_np *np) {
  if (np->st.checks_off || np->frame == 0 ||
      np->frame % LH_NP_CHECK_EVERY != 0) {
    return;
  }
  size_t size = 0;
  uint8_t *state = save_now(np, &size);
  if (!state) return;
  uint32_t crc = lh_np_crc32(0, state, size);
  free(state);
  if (np->is_host) {
    remember_check(np->mine, np->frame, crc);
    host_compare(np, np->frame);
  } else {
    uint8_t buf[8];
    put_u32(buf, np->frame);
    put_u32(buf + 4, crc);
    send_msg(np, MSG_CHECK, buf, sizeof(buf));
  }
}

// --- Réception -------------------------------------------------------------

static void handle_msg(lh_np *np, uint8_t type, const uint8_t *p, uint32_t len) {
  switch (type) {
    case MSG_HELLO: {
      if (!np->is_host || np->st.state != LH_NP_CONNECTING) break;
      if (len < 6 || memcmp(p, "VJNP", 4) != 0) {
        end_session(np, LH_NP_END_PROTOCOL);
        break;
      }
      uint8_t reason = 0;
      if (get_u16(p + 4) != LH_NP_VERSION) {
        reason = LH_NP_END_VERSION;
      } else {
        size_t id_len = len - 6;
        if (id_len != strlen(np->content_id) ||
            memcmp(p + 6, np->content_id, id_len) != 0) {
          reason = LH_NP_END_OTHER_GAME;
        }
      }
      if (reason) {
        send_msg(np, MSG_REFUSE, &reason, 1);
        flush_out(np);
        end_session(np, reason);
        break;
      }
      np->send_start = 1;
      break;
    }
    case MSG_REFUSE:
      end_session(np, len >= 1 ? p[0] : LH_NP_END_PROTOCOL);
      break;
    case MSG_WELCOME:
      if (np->is_host || len < 5) break;
      np->welcome_frame = get_u32(p);
      np->st.delay = p[4] < 1 ? 1 : p[4] > LH_NP_MAX_DELAY ? LH_NP_MAX_DELAY : p[4];
      np->has_welcome = 1;
      break;
    case MSG_STATE: {
      if (np->is_host || len < 4) break;
      uint32_t frame = get_u32(p);
      if (len > 4 && np->ops.load_state(np->ops.user, p + 4, len - 4) != 0) {
        uint8_t bye = 0;
        send_msg(np, MSG_BYE, &bye, 1);
        end_session(np, LH_NP_END_STATE_FAILED);
        break;
      }
      if (np->st.state == LH_NP_PLAYING) {
        // Recalage : on reprend à l'image de l'hôte. Les manettes déjà
        // connues restent valables, celles qui manquent seront envoyées.
        np->frame = frame;
        np->st.resyncs++;
      } else if (np->has_welcome) {
        start_playing(np, frame);
      }
      break;
    }
    case MSG_INPUT: {
      if (np->st.state != LH_NP_PLAYING || len < 4 + PAD_BYTES) break;
      uint32_t frame = get_u32(p);
      // Trop vieux (déjà joué et recyclé) ou dupliqué : ignoré.
      if (frame + RING / 2 < np->frame) break;
      if (frame >= np->frame + RING / 2) {
        end_session(np, LH_NP_END_PROTOCOL);
        break;
      }
      if (has_remote(np, frame)) break;
      lh_np_pad pad;
      pad_get(p + 4, &pad);
      store_remote(np, frame, &pad);
      break;
    }
    case MSG_CHECK:
      if (!np->is_host || len < 8) break;
      remember_check(np->theirs, get_u32(p), get_u32(p + 4));
      host_compare(np, get_u32(p));
      break;
    case MSG_PING:
      send_msg(np, MSG_PONG, p, len);
      break;
    case MSG_PONG:
      if (len >= 8) {
        uint64_t sent = (uint64_t)get_u32(p) | ((uint64_t)get_u32(p + 4) << 32);
        uint64_t now = now_ms();
        np->st.ping_ms = now >= sent ? (int)(now - sent) : 0;
      }
      break;
    case MSG_BYE:
      end_session(np, LH_NP_END_PEER_LEFT);
      break;
    default:
      break;
  }
}

static void read_in(lh_np *np) {
  for (int round = 0; round < 64 && np->st.state != LH_NP_ENDED; round++) {
    if (np->in_cap - np->in_len < 65536) {
      size_t cap = np->in_cap ? np->in_cap * 2 : 131072;
      uint8_t *p = (uint8_t *)realloc(np->in, cap);
      if (!p) {
        end_session(np, LH_NP_END_PROTOCOL);
        return;
      }
      np->in = p;
      np->in_cap = cap;
    }
    ssize_t n = recv(np->fd, np->in + np->in_len, np->in_cap - np->in_len, 0);
    if (n > 0) {
      np->in_len += (size_t)n;
      np->last_rx_ms = now_ms();
      continue;
    }
    if (n < 0 && errno == EINTR) continue;
    if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) break;
    end_session(np, LH_NP_END_PEER_LEFT);
    break;
  }
  size_t off = 0;
  while (np->in_len - off >= 5) {
    uint8_t type = np->in[off];
    uint32_t len = get_u32(np->in + off + 1);
    if (len > MAX_MESSAGE) {
      end_session(np, LH_NP_END_PROTOCOL);
      break;
    }
    if (np->in_len - off < 5 + (size_t)len) break;
    handle_msg(np, type, np->in + off + 5, len);
    off += 5 + (size_t)len;
    // Un état reçu se traite seul : il change l'image courante.
    if (type == MSG_STATE) break;
    if (np->st.state == LH_NP_ENDED) break;
  }
  if (off > 0) {
    memmove(np->in, np->in + off, np->in_len - off);
    np->in_len -= off;
  }
}

// --- Connexion -------------------------------------------------------------

static void send_hello(lh_np *np) {
  uint8_t head[6];
  memcpy(head, "VJNP", 4);
  put_u16(head + 4, LH_NP_VERSION);
  send_msg2(np, MSG_HELLO, head, 6, np->content_id, strlen(np->content_id));
}

static void on_connected(lh_np *np) {
  np->connected = 1;
  np->phase_start_ms = np->last_rx_ms = np->last_ping_ms = now_ms();
  np->st.state = LH_NP_CONNECTING;
  if (!np->is_host) send_hello(np);
}

static void try_next_address(lh_np *np) {
  while (np->addr_next) {
    struct addrinfo *ai = np->addr_next;
    np->addr_next = ai->ai_next;
    int fd = socket(ai->ai_family, ai->ai_socktype, ai->ai_protocol);
    if (fd < 0) continue;
    tune_socket(fd);
    int rc = connect(fd, ai->ai_addr, ai->ai_addrlen);
    if (rc == 0 || errno == EINPROGRESS) {
      np->fd = fd;
      np->attempt_start_ms = now_ms();
      if (rc == 0) on_connected(np);
      return;
    }
    close(fd);
  }
  end_session(np, LH_NP_END_UNREACHABLE);
}

static void advance_connection(lh_np *np) {
  if (np->is_host) {
    if (np->connected || np->listen_fd < 0) return;
    int fd = accept(np->listen_fd, NULL, NULL);
    if (fd < 0) return;
    tune_socket(fd);
    np->fd = fd;
    // Un seul ami : on n'écoute plus.
    close(np->listen_fd);
    np->listen_fd = -1;
    on_connected(np);
    return;
  }
  if (np->connected) return;
  if (np->fd < 0) {
    try_next_address(np);
    return;
  }
  struct pollfd pfd = {np->fd, POLLOUT, 0};
  if (poll(&pfd, 1, 0) > 0) {
    int err = 0;
    socklen_t len = sizeof(err);
    getsockopt(np->fd, SOL_SOCKET, SO_ERROR, &err, &len);
    if (err == 0) {
      on_connected(np);
      return;
    }
    close(np->fd);
    np->fd = -1;
    try_next_address(np);
    return;
  }
  uint64_t now = now_ms();
  if (now - np->attempt_start_ms > CONNECT_TIMEOUT_MS / 2 && np->addr_next) {
    close(np->fd);
    np->fd = -1;
    try_next_address(np);
  } else if (now - np->phase_start_ms > CONNECT_TIMEOUT_MS) {
    end_session(np, LH_NP_END_UNREACHABLE);
  }
}

static void pump(lh_np *np) {
  if (np->st.state == LH_NP_ENDED) return;
  advance_connection(np);
  if (!np->connected || np->st.state == LH_NP_ENDED) return;
  flush_out(np);
  read_in(np);
  if (np->st.state == LH_NP_ENDED) {
    // Un adieu préparé en lisant (état illisible…) part quand même.
    flush_out(np);
    return;
  }

  uint64_t now = now_ms();
  if (np->is_host && np->send_start) {
    np->send_start = 0;
    uint8_t buf[5];
    put_u32(buf, np->frame);
    buf[4] = (uint8_t)np->st.delay;
    send_msg(np, MSG_WELCOME, buf, sizeof(buf));
    host_send_state(np);
    start_playing(np, np->frame);
  }
  if (np->is_host && np->resync_pending && np->st.state == LH_NP_PLAYING) {
    np->resync_pending = 0;
    np->st.resyncs++;
    np->has_resynced = 1;
    np->last_resync_frame = np->frame;
    host_send_state(np);
  }
  if (now - np->last_ping_ms >= PING_EVERY_MS) {
    np->last_ping_ms = now;
    uint8_t buf[8];
    put_u32(buf, (uint32_t)now);
    put_u32(buf + 4, (uint32_t)(now >> 32));
    send_msg(np, MSG_PING, buf, sizeof(buf));
  }
  if (np->st.state == LH_NP_CONNECTING &&
      now - np->phase_start_ms > HANDSHAKE_TIMEOUT_MS) {
    end_session(np, LH_NP_END_UNREACHABLE);
  } else if (now - np->last_rx_ms > SILENCE_TIMEOUT_MS) {
    end_session(np, LH_NP_END_PEER_LEFT);
  }
  flush_out(np);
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
  np->fd = -1;
  snprintf(np->content_id, sizeof(np->content_id), "%s",
           content_id ? content_id : "");
  if (delay < 1) delay = LH_NP_DEFAULT_DELAY;
  if (delay > LH_NP_MAX_DELAY) delay = LH_NP_MAX_DELAY;
  np->st.delay = delay;
  np->st.is_host = is_host;
  np->st.ping_ms = -1;
  np->st.state = is_host ? LH_NP_WAITING : LH_NP_CONNECTING;
  np->phase_start_ms = np->last_rx_ms = np->last_ping_ms = now_ms();
  for (int i = 0; i < RING; i++) {
    np->local_frame[i] = UINT32_MAX;
    np->remote_frame[i] = UINT32_MAX;
  }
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
    if (bind(fd, (struct sockaddr *)&a, sizeof(a)) == 0 && listen(fd, 2) == 0) {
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
  if (bind(fd, (struct sockaddr *)&a4, sizeof(a4)) != 0 || listen(fd, 2) != 0) {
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
  tune_socket(fd);
  np->fd = fd;
  on_connected(np);
  return np;
}

int lh_np_frame(lh_np *np, const lh_np_pad *local, lh_np_pad out[2]) {
  if (!np) return -1;
  pump(np);
  if (np->st.state == LH_NP_ENDED) return -1;
  if (np->st.state != LH_NP_PLAYING || !local) return 0;

  // La manette locale part pour l'image « maintenant + délai ». Après un
  // recalage vers l'avant, les images sautées reçoivent la même manette.
  uint32_t target = np->frame + (uint32_t)np->st.delay;
  while ((int32_t)(target - np->local_sent_upto) > 0) {
    np->local_sent_upto++;
    store_local(np, np->local_sent_upto, local);
    send_input(np, np->local_sent_upto);
  }
  flush_out(np);
  if (np->st.state == LH_NP_ENDED) return -1;

  if (!has_remote(np, np->frame) ||
      np->local_frame[np->frame % RING] != np->frame) {
    uint64_t now = now_ms();
    if (!np->waiting) {
      np->waiting = 1;
      np->wait_start_ms = now;
    }
    np->st.waiting_ms = (int)(now - np->wait_start_ms);
    return 0;
  }
  np->waiting = 0;
  np->st.waiting_ms = 0;

  take_check(np);
  const lh_np_pad *mine = &np->local[np->frame % RING];
  const lh_np_pad *theirs = &np->remote[np->frame % RING];
  out[0] = np->is_host ? *mine : *theirs;
  out[1] = np->is_host ? *theirs : *mine;
  np->frame++;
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

void lh_np_destroy(lh_np *np) {
  if (!np) return;
  if (np->fd >= 0) {
    if (np->connected && np->st.state != LH_NP_ENDED) {
      uint8_t bye = 0;
      send_msg(np, MSG_BYE, &bye, 1);
      flush_out(np);
    }
    close(np->fd);
  }
  if (np->listen_fd >= 0) close(np->listen_fd);
  if (np->addrs) freeaddrinfo(np->addrs);
  free(np->in);
  free(np->out);
  free(np);
}

#endif
