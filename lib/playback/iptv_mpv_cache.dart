// La réserve de mpv en IPTV (films, séries, chaînes).
//
// Par défaut, mpv garde jusqu'à 150 Mo de film à venir et 50 Mo de déjà vu.
// Sur une télé (Philips, 19/12 : 2 Go de mémoire, dont une bonne part prise
// par le système de la télé), ces 200 Mo en plus du décodage suffisaient
// pour qu'Android ferme VJOD en pleine lecture, faute de mémoire.
//
// Sur une télé ou un appareil à moins de 4 Go, la réserve descend à 48 Mo
// devant et 8 Mo derrière : une vingtaine de secondes d'un film à 20 Mbit/s,
// largement de quoi passer un creux du réseau.

/// Les réglages mpv de la réserve, pour cet appareil : vide quand les
/// réglages de mpv suffisent.
List<(String, String)> iptvMpvCacheFor({required bool isTv, required Object? totalMem}) {
  if (!iptvMpvCacheSmall(isTv: isTv, totalMem: totalMem)) return const [];
  return const [
    ('demuxer-max-bytes', '48MiB'),
    ('demuxer-max-back-bytes', '8MiB'),
  ];
}

/// Sous cette mémoire, la réserve est réduite (4 Gio).
const iptvMpvSmallCacheBelowBytes = 4294967296;

/// Si la réserve doit être petite : toute télé, ou un appareil à moins de
/// [iptvMpvSmallCacheBelowBytes] de mémoire. Une mémoire inconnue hors télé
/// garde la réserve habituelle.
bool iptvMpvCacheSmall({required bool isTv, required Object? totalMem}) {
  if (isTv) return true;
  if (totalMem is! num || totalMem <= 0) return false;
  return totalMem < iptvMpvSmallCacheBelowBytes;
}
