// Tests des limites du jeu en réseau : face à un appareil qui envoie n'importe
// quoi, la partie ne se fige pas et la mémoire ne gonfle pas. L'autre bout de
// la liaison est écrit à la main, message par message. Affiche PASS ou FAIL.

#include "../lh_netplay.c"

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

#define STATE_BYTES (1u << 20)
#define SMALL (1u << 20)  // aucune file ne devrait dépasser ça

static uint8_t g_state[STATE_BYTES];

static size_t state_size(void *user) {
  (void)user;
  return STATE_BYTES;
}
static int save_state(void *user, void *dst, size_t size) {
  (void)user;
  memcpy(dst, g_state, size < STATE_BYTES ? size : STATE_BYTES);
  return 0;
}
static int load_state(void *user, const void *src, size_t size) {
  (void)user;
  (void)src;
  return size == STATE_BYTES ? 0 : -1;
}

// L'appareil testé, et l'autre bout de sa liaison.
typedef struct {
  lh_np *np;
  int fd;
} bench;

static bench open_bench(int is_host) {
  lh_np_ops ops = {NULL, state_size, save_state, load_state, NULL, NULL};
  int sv[2];
  bench b = {NULL, -1};
  if (socketpair(AF_UNIX, SOCK_STREAM, 0, sv) != 0) return b;
  set_nonblocking(sv[1]);
  b.np = lh_np_from_socket(sv[0], is_host, "jeu", 3, ops);
  b.fd = sv[1];
  return b;
}

static void close_bench(bench *b) {
  lh_np_destroy(b->np);
  close(b->fd);
}

// Une image de l'appareil testé, manette au repos.
static int pump(bench *b) {
  lh_np_pad pad, out[LH_NP_MAX_PLAYERS];
  memset(&pad, 0, sizeof(pad));
  return lh_np_frame(b->np, &pad, out);
}

// Envoie tout, en faisant tourner l'appareil testé quand la liaison est pleine.
static void put_raw(bench *b, const uint8_t *data, size_t size) {
  for (int tries = 0; size > 0 && tries < 4000;) {
    ssize_t n = send(b->fd, data, size, MSG_NOSIGNAL);
    if (n > 0) {
      data += n;
      size -= (size_t)n;
      continue;
    }
    if (errno != EAGAIN && errno != EWOULDBLOCK) return;
    pump(b);
    tries++;
  }
}

static void put(bench *b, uint8_t type, const void *data, uint32_t size) {
  uint8_t head[5] = {type};
  put_u32(head + 1, size);
  put_raw(b, head, sizeof(head));
  put_raw(b, (const uint8_t *)data, size);
}

static void put_input(bench *b, uint32_t frame, int port) {
  uint8_t buf[5 + PAD_BYTES] = {0};
  put_u32(buf, frame);
  buf[4] = (uint8_t)port;
  put(b, MSG_INPUT, buf, sizeof(buf));
}

// Compte les messages de [type] reçus de l'appareil testé ; [last] reçoit le
// contenu du dernier s'il tient en 64 octets.
static int count(bench *b, uint8_t type, uint8_t last[64]) {
  static uint8_t in[8u << 20];
  size_t len = 0;
  for (int quiet = 0; quiet < 3 && len < sizeof(in);) {
    ssize_t n = recv(b->fd, in + len, sizeof(in) - len, 0);
    if (n > 0) {
      len += (size_t)n;
      quiet = 0;
    } else {
      quiet++;
      pump(b);
    }
  }
  int found = 0;
  for (size_t off = 0; len - off >= 5;) {
    uint32_t size = get_u32(in + off + 1);
    if (len - off - 5 < size) break;
    if (in[off] == type) {
      found++;
      if (last && size <= 64) memcpy(last, in + off + 5, size);
    }
    off += 5 + (size_t)size;
  }
  return found;
}

static void say_hello(bench *b) {
  uint8_t hello[] = {'V', 'J', 'N', 'P', LH_NP_VERSION, 0, 1, 'j', 'e', 'u'};
  put(b, MSG_HELLO, hello, sizeof(hello));
  for (int i = 0; i < 3; i++) pump(b);
}

static size_t waiting_out(const bench *b) {
  return b->np->links[0].out_len - b->np->links[0].out_off;
}

// --- L'hôte -------------------------------------------------------------------

static void test_host_messages(void) {
  printf("L'hôte et des messages inattendus\n");
  uint8_t stamp[8] = {1, 2, 3, 4, 5, 6, 7, 8}, back[64] = {0}, big[400] = {0};
  bench b = open_bench(1);
  put(&b, MSG_PING, stamp, sizeof(stamp));
  CHECK(count(&b, MSG_PONG, back) == 1 && memcmp(back, stamp, 8) == 0,
        "un horodatage revient tel quel");
  put(&b, MSG_PING, big, sizeof(big));
  CHECK(count(&b, MSG_PONG, NULL) == 0, "un horodatage trop long reste sans réponse");

  uint8_t head[5] = {MSG_HELLO};
  put_u32(head + 1, 90u << 20);
  put_raw(&b, head, sizeof(head));
  for (int i = 0; i < 3; i++) pump(&b);
  CHECK(b.np->links[0].stage != LINK_HELLO, "un message démesuré ferme la liaison");
  CHECK(b.np->st.state == LH_NP_WAITING, "l'hôte attend toujours un invité");
  close_bench(&b);
}

static void test_host_flood(void) {
  printf("L'hôte et un appareil qui parle sans écouter\n");
  static uint8_t pings[13 * 4096], states[5 * 8192];
  for (size_t i = 0; i < sizeof(pings); i += 13) {
    pings[i] = MSG_PING;
    pings[i + 1] = 8;
  }
  for (size_t i = 0; i < sizeof(states); i += 5) states[i] = MSG_STATE;
  bench b = open_bench(1);
  for (int i = 0; i < 600; i++) put_raw(&b, pings, sizeof(pings));
  CHECK(b.np->links[0].out_cap <= SMALL, "les réponses ne s'entassent pas");
  close_bench(&b);

  b = open_bench(1);
  for (int i = 0; i < 2000; i++) {
    (void)!send(b.fd, states, sizeof(states), MSG_NOSIGNAL);
    pump(&b);
  }
  CHECK(b.np->links[0].in_cap <= SMALL, "les messages reçus ne s'entassent pas");
  close_bench(&b);
}

static void test_host_states(void) {
  printf("L'hôte et des recalages demandés sans arrêt\n");
  bench b = open_bench(1);
  say_hello(&b);
  CHECK(b.np->st.state == LH_NP_PLAYING, "un invité ordinaire est accueilli");
  uint8_t seat[64] = {0};
  CHECK(count(&b, MSG_SEAT, seat) == 1, "il reçoit une place");
  // L'invité joue jusqu'à la première image comparée.
  uint32_t next = get_u32(seat + 1);
  while (b.np->st.state == LH_NP_PLAYING && b.np->frame <= LH_NP_CHECK_EVERY) {
    put_input(&b, next++, seat[0]);
    pump(&b);
    count(&b, MSG_INPUT, NULL);
  }
  CHECK(b.np->frame > LH_NP_CHECK_EVERY, "la partie avance");
  // Puis il n'écoute plus, et ses empreintes changent sans cesse.
  const check_slot *mine = find_check(b.np->mine, LH_NP_CHECK_EVERY);
  uint32_t good = mine ? mine->crc : 0;
  for (int i = 0; i < 40; i++) {
    uint8_t check[8];
    put_u32(check, LH_NP_CHECK_EVERY);
    put_u32(check + 4, i % 2 ? good : good + 1);
    put(&b, MSG_CHECK, check, sizeof(check));
    pump(&b);
  }
  CHECK(b.np->st.resyncs >= 1, "l'hôte recale l'invité");
  CHECK(waiting_out(&b) <= STATE_BYTES + 2 * BUSY_BYTES, "un seul état attend de partir");
  close_bench(&b);
}

// --- L'invité -----------------------------------------------------------------

#define START 5000u

static void put_state(bench *b, uint32_t frame) {
  static uint8_t buf[4 + STATE_BYTES];
  put_u32(buf, frame);
  put(b, MSG_STATE, buf, sizeof(buf));
  for (int i = 0; i < 3; i++) pump(b);
}

static void put_seat(bench *b, int port, uint32_t first) {
  uint8_t buf[5] = {(uint8_t)port};
  put_u32(buf + 1, first);
  put(b, MSG_SEAT, buf, sizeof(buf));
  for (int i = 0; i < 3; i++) pump(b);
}

// Un invité en pleine partie, à l'image START, qui tient la place 1.
static bench playing_guest(void) {
  bench b = open_bench(0);
  uint8_t welcome[5] = {0, 0, 0, 0, 3};
  put_u32(welcome, START);
  put(&b, MSG_WELCOME, welcome, sizeof(welcome));
  put_state(&b, START);
  put_seat(&b, 1, START + 3);
  return b;
}

static void test_guest_messages(void) {
  printf("L'invité et des messages inattendus\n");
  uint8_t stamp[8] = {8, 7, 6, 5, 4, 3, 2, 1}, back[64] = {0}, big[400] = {0};
  bench b = playing_guest();
  CHECK(b.np->st.state == LH_NP_PLAYING && b.np->frame == START, "la partie commence");
  CHECK(b.np->st.my_ports == 2, "il tient sa place");
  count(&b, MSG_INPUT, NULL);
  put(&b, MSG_PING, stamp, sizeof(stamp));
  CHECK(count(&b, MSG_PONG, back) == 1 && memcmp(back, stamp, 8) == 0,
        "un horodatage revient tel quel");
  put(&b, MSG_PING, big, sizeof(big));
  CHECK(count(&b, MSG_PONG, NULL) == 0, "un horodatage trop long reste sans réponse");

  put_state(&b, START + 30);
  CHECK(b.np->st.state == LH_NP_PLAYING && b.np->frame == START + 30,
        "un recalage vers l'avant est suivi");
  CHECK(count(&b, MSG_INPUT, NULL) == 30, "les images sautées reçoivent une manette");
  put_state(&b, START + 10);
  CHECK(b.np->st.state == LH_NP_PLAYING && b.np->frame == START + 10,
        "un recalage vers l'arrière est suivi");
  close_bench(&b);
}

static void test_guest_far(void) {
  printf("L'invité et une image impossible\n");
  const uint32_t far[] = {START + 1000000u, START - 4000u, START + 0x7FFFFFF0u,
                          START - 0x7FFFFFF0u};
  int ended = 0, small = 0;
  uint64_t t0 = now_ms();
  for (int i = 0; i < 8; i++) {
    bench b = playing_guest();
    if (i < 4) put_state(&b, far[i]);
    else put_seat(&b, 2, far[i - 4]);
    ended += b.np->st.state == LH_NP_ENDED && b.np->st.end_reason == LH_NP_END_PROTOCOL;
    small += b.np->links[0].out_cap <= SMALL;
    close_bench(&b);
  }
  CHECK(ended == 8, "la partie s'arrête proprement");
  CHECK(small == 8, "rien ne s'entasse");
  CHECK(now_ms() - t0 < 5000, "rien ne se fige");
}

static void test_guest_unread(void) {
  printf("L'invité et un hôte qui n'écoute plus\n");
  bench b = playing_guest();
  for (int i = 0; i < 4000 && b.np->st.state == LH_NP_PLAYING; i++) {
    put_seat(&b, 1, START - 100);
  }
  CHECK(b.np->links[0].out_cap <= 4 * SMALL, "les manettes ne s'entassent pas");
  CHECK(b.np->st.end_reason == LH_NP_END_PEER_LEFT, "l'hôte est tenu pour parti");
  close_bench(&b);
}

int main(void) {
  test_host_messages();
  test_host_flood();
  test_host_states();
  test_guest_messages();
  test_guest_far();
  test_guest_unread();
  printf("%s\n", g_failures ? "FAIL" : "PASS");
  return g_failures ? 1 : 0;
}
