// Jeu en réseau à deux (une partie, deux appareils, chacun chez soi).
//
// Principe : les deux appareils font tourner la même partie, image par image.
// Chacun envoie à l'autre l'état de sa manette pour l'image « maintenant +
// délai » ; une image ne tourne que lorsque les deux manettes sont connues.
// Le délai (quelques images) absorbe le temps de trajet. Au départ, l'hôte
// envoie sa sauvegarde d'état : les deux partent exactement du même point.
// Ensuite, une empreinte de l'état est comparée régulièrement ; si les deux
// parties divergent, l'hôte renvoie son état et l'invité s'y recale.
//
// Le transport est un flux TCP (fiable et ordonné, comme le jeu en réseau de
// RetroArch). Tout tourne sur le fil d'émulation : lh_np_frame ne bloque
// jamais, il dit seulement si l'image peut tourner.
//
// Indépendant de l'hôte libretro : il ne connaît que les trois opérations de
// lh_np_ops, ce qui permet de le tester avec un faux émulateur.

#ifndef LH_NETPLAY_H
#define LH_NETPLAY_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define LH_NP_VERSION 1
#define LH_NP_DEFAULT_PORT 55436
#define LH_NP_DEFAULT_DELAY 3
#define LH_NP_MAX_DELAY 15
// Une empreinte de l'état est comparée toutes les LH_NP_CHECK_EVERY images.
#define LH_NP_CHECK_EVERY 600

typedef struct lh_np lh_np;

// Une manette, telle qu'elle est envoyée pour une image.
typedef struct {
  uint16_t buttons;  // masque RETRO_DEVICE_ID_JOYPAD_*
  int16_t lx, ly, rx, ry;
  uint16_t l2, r2;
} lh_np_pad;

typedef struct {
  void *user;
  size_t (*state_size)(void *user);
  // 0 si réussi.
  int (*save_state)(void *user, void *dst, size_t size);
  int (*load_state)(void *user, const void *src, size_t size);
} lh_np_ops;

typedef enum {
  LH_NP_WAITING = 0,     // hôte : attend son ami
  LH_NP_CONNECTING = 1,  // invité : se connecte, ou poignée de main en cours
  LH_NP_PLAYING = 2,
  LH_NP_ENDED = 3,
} lh_np_state;

typedef enum {
  LH_NP_END_NONE = 0,
  LH_NP_END_PEER_LEFT = 1,       // l'autre a quitté ou la liaison est coupée
  LH_NP_END_UNREACHABLE = 2,     // impossible de joindre l'hôte
  LH_NP_END_OTHER_GAME = 3,      // pas le même jeu (fichier différent)
  LH_NP_END_VERSION = 4,         // versions de VJOD incompatibles
  LH_NP_END_STATE_FAILED = 5,    // l'état de l'hôte n'a pas pu être chargé
  LH_NP_END_PROTOCOL = 6,        // message illisible
  LH_NP_END_LISTEN_FAILED = 7,   // l'hôte n'a pas pu ouvrir son port
} lh_np_end;

typedef struct {
  int state;       // lh_np_state
  int end_reason;  // lh_np_end
  int is_host;
  int delay;       // images
  int ping_ms;     // aller-retour mesuré, -1 tant qu'inconnu
  int resyncs;     // recalages faits depuis le début
  int checks_off;  // 1 si les empreintes ont été abandonnées (état instable)
  uint32_t frame;  // prochaine image à faire tourner
  int waiting_ms;  // depuis quand l'image attend la manette de l'autre
} lh_np_status;

// Hôte : écoute sur [port] (0 = LH_NP_DEFAULT_PORT). [content_id] identifie le
// jeu (le même fichier doit donner le même identifiant des deux côtés).
// [delay] en images, borné à 1..LH_NP_MAX_DELAY. NULL si le port n'a pas pu
// être ouvert ou si la plateforme ne sait pas faire.
lh_np *lh_np_host(int port, const char *content_id, int delay, lh_np_ops ops);

// Invité : se connecte à [address] (nom ou adresse IPv4/IPv6) sur [port].
// La connexion avance pendant les appels à lh_np_frame. NULL seulement si
// l'adresse est illisible ou la plateforme ne sait pas faire.
lh_np *lh_np_join(const char *address, int port, const char *content_id,
                  lh_np_ops ops);

// Pour les tests : une liaison déjà ouverte (par exemple socketpair).
lh_np *lh_np_from_socket(int fd, int is_host, const char *content_id,
                         int delay, lh_np_ops ops);

// À appeler avant chaque image, sur le fil d'émulation. [local] est la manette
// de ce joueur, lue une seule fois par image (les appels suivants pour la même
// image l'ignorent). Remplit out[0] (joueur 1, l'hôte) et out[1] (joueur 2,
// l'invité).
// Retourne 1 : l'image peut tourner. 0 : attendre un peu et rappeler.
// -1 : la partie à deux est finie (voir lh_np_get_status), jouer seul.
int lh_np_frame(lh_np *np, const lh_np_pad *local, lh_np_pad out[2]);

void lh_np_get_status(const lh_np *np, lh_np_status *out);

// Prévient l'autre (si possible) et ferme.
void lh_np_destroy(lh_np *np);

// Empreinte d'un fichier de jeu : taille + CRC-32 des 4 premiers Mo et du
// dernier. Écrit au plus [cap] octets dans [out]. 0 si réussi.
int lh_np_content_id(const char *path, char *out, size_t cap);

uint32_t lh_np_crc32(uint32_t crc, const void *data, size_t size);

#ifdef __cplusplus
}
#endif

#endif
