// Jeu en réseau à plusieurs (une partie, jusqu'à quatre appareils, chacun
// chez soi, et plusieurs joueurs possibles sur un même appareil).
//
// Principe : tous les appareils font tourner la même partie, image par image.
// L'hôte est au centre : chaque invité lui envoie ses manettes, il les fait
// suivre aux autres invités, avec les siennes. Chaque manette part pour
// l'image « maintenant + délai » ; une image ne tourne que lorsque les quatre
// manettes de la partie sont connues (une place libre reçoit une manette au
// repos, envoyée par l'hôte). Le délai (quelques images) absorbe le temps de
// trajet. À l'arrivée d'un invité, même en cours de partie, l'hôte lui envoie
// sa sauvegarde d'état : il part exactement du même point.
//
// Quand une manette tarde malgré le délai (Wi-Fi ou 4G à à-coups), un appareil
// assez rapide n'attend pas : il joue l'image en supposant que l'autre tient
// les mêmes boutons, et garde l'état d'avant. Si la vraie manette est
// différente, il revient à cet état et rejoue les images, sans les montrer.
// Chaque appareil le fait pour lui : rien ne change dans les messages.
//
// Une
// empreinte de l'état est comparée régulièrement ; si un invité diverge,
// l'hôte lui renvoie son état et il s'y recale.
//
// Les places (joueurs 1 à 4) sont distribuées par l'hôte : il garde la
// première, chaque invité en demande autant qu'il a de joueurs chez lui.
// Quand un invité s'en va, ses places reviennent au repos et la partie
// continue pour les autres.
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

#define LH_NP_VERSION 2
#define LH_NP_DEFAULT_PORT 55436
#define LH_NP_DEFAULT_DELAY 3
#define LH_NP_MAX_DELAY 15
// Joueurs dans une partie (ports 0 à 3), et invités autour de l'hôte.
#define LH_NP_MAX_PLAYERS 4
#define LH_NP_MAX_GUESTS 3
// Une empreinte de l'état est comparée toutes les LH_NP_CHECK_EVERY images.
#define LH_NP_CHECK_EVERY 600
#define LH_NP_MAX_PREDICT 12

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
  // Rejoue une image avec ces manettes, sans image ni son. Peut être NULL :
  // alors on attend toujours les manettes des autres.
  void (*replay)(void *user, const lh_np_pad pads[LH_NP_MAX_PLAYERS]);
  // Empreinte de ce que voit le jeu (sa mémoire vive). Peut être NULL, ou
  // rendre 0 si elle n'existe pas : on prend alors celle de l'état. L'état de
  // certains cœurs (PlayStation) contient des choses propres à l'appareil et
  // n'est jamais deux fois le même.
  uint32_t (*fingerprint)(void *user);
} lh_np_ops;

typedef enum {
  LH_NP_WAITING = 0,     // hôte : attend son premier invité
  LH_NP_CONNECTING = 1,  // invité : se connecte, ou poignée de main en cours
  LH_NP_PLAYING = 2,
  LH_NP_ENDED = 3,
} lh_np_state;

typedef enum {
  LH_NP_END_NONE = 0,
  LH_NP_END_PEER_LEFT = 1,       // l'hôte (ou le dernier invité) est parti
  LH_NP_END_UNREACHABLE = 2,     // impossible de joindre l'hôte
  LH_NP_END_OTHER_GAME = 3,      // pas le même jeu (fichier différent)
  LH_NP_END_VERSION = 4,         // versions de VJOD incompatibles
  LH_NP_END_STATE_FAILED = 5,    // l'état de l'hôte n'a pas pu être chargé
  LH_NP_END_PROTOCOL = 6,        // message illisible
  LH_NP_END_LISTEN_FAILED = 7,   // l'hôte n'a pas pu ouvrir son port
  LH_NP_END_FULL = 8,            // plus de place libre dans la partie
} lh_np_end;

typedef struct {
  int state;       // lh_np_state
  int end_reason;  // lh_np_end
  int is_host;
  int delay;       // images
  int ping_ms;     // aller-retour mesuré (le pire des invités pour
                   // l'hôte), -1 tant qu'inconnu
  int resyncs;     // recalages faits depuis le début
  int checks_off;  // 1 si les empreintes ont été abandonnées (état instable)
  uint32_t frame;  // prochaine image à faire tourner
  int waiting_ms;  // depuis quand l'image attend une manette d'un autre
  int devices;     // appareils dans la partie, celui-ci compris
  int my_ports;    // places tenues par cet appareil (bit 0 = joueur 1)
  int used_ports;  // places tenues par un vrai joueur, tous appareils
} lh_np_status;

// Hôte : écoute sur [port] (0 = LH_NP_DEFAULT_PORT) et accepte jusqu'à trois
// invités, même en cours de partie. [content_id] identifie le jeu (le même
// fichier doit donner le même identifiant partout).
// [delay] en images, borné à 1..LH_NP_MAX_DELAY. NULL si le port n'a pas pu
// être ouvert ou si la plateforme ne sait pas faire.
lh_np *lh_np_host(int port, const char *content_id, int delay, lh_np_ops ops);

// Invité : se connecte à [address] (nom ou adresse IPv4/IPv6) sur [port].
// La connexion avance pendant les appels à lh_np_frame. NULL seulement si
// l'adresse est illisible ou la plateforme ne sait pas faire.
lh_np *lh_np_join(const char *address, int port, const char *content_id,
                  lh_np_ops ops);

// Une liaison déjà ouverte (par exemple socketpair, ou un relais). Pour un
// hôte, d'autres invités s'ajoutent avec lh_np_add_socket.
lh_np *lh_np_from_socket(int fd, int is_host, const char *content_id,
                         int delay, lh_np_ops ops);

// Hôte : un invité de plus sur une liaison déjà ouverte. 0 si accepté.
int lh_np_add_socket(lh_np *np, int fd);

// Joueurs sur cet appareil (1 à 4, 1 par défaut). Une hausse demande des
// places de plus à l'hôte ; une baisse garde les places, avec une manette
// au repos.
void lh_np_set_players(lh_np *np, int players);

// Images que cet appareil peut jouer sans attendre les manettes des autres
// (0 à LH_NP_MAX_PREDICT, 0 par défaut), d'après sa vitesse. Coupé pour de bon
// dès qu'un recalage a lieu : ce cœur ne revient pas exactement en arrière.
void lh_np_set_predict(lh_np *np, int frames);

// À appeler avant chaque image, sur le fil d'émulation. [local] contient les
// manettes des joueurs de cet appareil (autant que lh_np_set_players), ou
// NULL en pause. Le joueur local i tient la i-ème place de cet appareil (par
// ordre croissant, voir status.my_ports). Chaque manette est lue une seule
// fois par image. Remplit out[0..3] (joueurs 1 à 4).
// Retourne 1 : l'image peut tourner. 0 : attendre un peu et rappeler.
// -1 : la partie en réseau est finie (voir lh_np_get_status), jouer seul.
int lh_np_frame(lh_np *np, const lh_np_pad *local,
                lh_np_pad out[LH_NP_MAX_PLAYERS]);

void lh_np_get_status(const lh_np *np, lh_np_status *out);

// Décalage de cet appareil avec l'hôte, en images : positif, il est en retard
// (il peut accélérer un peu) ; négatif, il est en avance (il doit ralentir un
// peu) ; toujours 0 chez l'hôte, qui donne le rythme. Sans ce réglage, celui
// qui est en avance joue chaque image à la seconde où elle devient possible,
// et le moindre à-coup du réseau se voit. À lire après chaque image.
double lh_np_drift(const lh_np *np);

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
