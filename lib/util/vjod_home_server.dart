// VJOD's own Jellyfin: offered by itself on the first launch, so a new
// viewer lands straight on its sign-in page instead of a blank server
// choice. « Choisir un serveur » on that page still leads to any other
// server, for people who are not on this one.

/// The house Jellyfin. Its address is not written in the code (the code is
/// public) : the build gives it from the GitHub secret VJOD_SERVEUR. Empty
/// when the secret is missing, and then nothing is offered.
const vjodHomeServerUrl = String.fromEnvironment('VJOD_SERVEUR');

/// Whether the server choice should open the house server by itself: only
/// while no server is saved on the device, and only once, so someone who
/// removed it to use another server is never sent back to it.
bool shouldOfferHomeServer({required bool hasServers, required bool alreadyOffered}) =>
    !hasServers && !alreadyOffered;

/// VJOD : l'adresse d'un service installé à côté de Jellyfin sur la même
/// seedbox (RomM, SeerrNG…) : `/jellyfin` remplacé par `/[service]`.
/// '' si [jellyfin] n'est pas une adresse http(s) utilisable.
String siblingServiceAddress(String jellyfin, String service) {
  final raw = jellyfin.trim();
  if (raw.isEmpty) return '';
  final uri = Uri.tryParse(raw);
  if (uri == null ||
      !(uri.scheme == 'http' || uri.scheme == 'https') ||
      uri.host.isEmpty) {
    return '';
  }
  var path = uri.path;
  while (path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }
  if (path.toLowerCase().endsWith('/jellyfin')) {
    path = path.substring(0, path.length - '/jellyfin'.length);
  }
  return Uri(
    scheme: uri.scheme,
    host: uri.host,
    port: uri.hasPort ? uri.port : null,
    path: '$path/$service',
  ).toString();
}

/// L'adresse de Jellyfin à partir de laquelle proposer les services voisins :
/// celle de la maison donnée à la compilation, sinon [activeServer] (le
/// serveur sur lequel on est connecté).
String homeOrActiveJellyfin(String activeServer) =>
    vjodHomeServerUrl.trim().isNotEmpty ? vjodHomeServerUrl : activeServer;
