// The web version (browser / PWA) and the IPTV catalogue.
//
// A browser page is HTTPS, so it can't reach a plain-HTTP provider, and it
// only plays what its own <video> decodes. Only Ma TV (IPTV Checker on the
// seedbox, behind the seedbox's HTTPS, files relayed by its own routes) is
// used there; a provider read directly stays an app-only thing.
//
// Everything here is plain logic so it is tested without a browser.

/// Whether a browser may use this catalogue: Ma TV only, and only over HTTPS
/// (an HTTPS page is never allowed plain HTTP: mixed content).
bool webMayUseCatalog({required bool isMaTv, required String portal}) {
  if (!isMaTv) return false;
  final uri = Uri.tryParse(portal.trim());
  return uri != null && uri.isScheme('https') && uri.host.isNotEmpty;
}

/// File types no browser plays, by their extension. MKV and MP4 are tried:
/// most of them play (H.264), some don't (HEVC picture, AC3/DTS sound).
const _neverInBrowser = {'avi', 'ts', 'm2ts', 'flv', 'wmv', 'mpg', 'mpeg', 'vob', 'divx', 'xvid', 'rmvb'};

/// Why a browser can't play a file of this type, in French, or null when it
/// is worth trying.
String? webUnplayableReason(String extension) {
  final ext = extension.trim().toLowerCase().replaceAll('.', '');
  if (!_neverInBrowser.contains(ext)) return null;
  return 'Ce fichier (.$ext) ne se lit pas dans un navigateur. '
      'Choisis une autre version avec « Choisir le fichier », '
      'ou regarde-le sur l\'appli Android ou la TV.';
}

/// Whether the web version asks Ma TV's relay for a version the browser
/// plays (HLS) rather than opening the file: always for a type no browser
/// plays, and on Safari (iPad, iPhone, Mac) for anything but MP4, since it
/// plays no MKV at all. Other browsers try the file first and fall back to
/// the relay when it doesn't play.
bool webUsesRelayFirst({required bool safari, required String extension}) {
  final ext = extension.trim().toLowerCase().replaceAll('.', '');
  if (_neverInBrowser.contains(ext)) return true;
  return safari && !const {'mp4', 'm4v', 'mov'}.contains(ext);
}

/// Shown when the web version's live player is asked for a replay or a
/// look back in the live stream, which only the apps do.
const webTvLiveOnlyMessage =
    'Dans le navigateur, seule la TV en direct est disponible. '
    'Le replay et le retour en arrière se regardent sur l\'appli.';

/// The extension in a play address (`…/123.mkv?q=1080`), empty when none.
String extensionOfUrl(String url) {
  final path = Uri.tryParse(url)?.path ?? url;
  final last = path.split('/').last;
  final dot = last.lastIndexOf('.');
  return dot < 0 ? '' : last.substring(dot + 1).toLowerCase();
}

/// Shown when the browser opened the file but can't show it.
const webPlaybackFailedMessage =
    'Ton navigateur ne sait pas lire ce fichier (souvent une vidéo HEVC ou 4K, '
    'ou un son AC3 / DTS). Essaie une autre version avec « Choisir le fichier », '
    'ou regarde-le sur l\'appli Android ou la TV.';

/// Le navigateur montre l'image d'un film au son AC3, E-AC3 ou DTS sans rien
/// dire : ni erreur, ni son. Seul signe, la lecture avance et aucun octet de
/// son n'a été décodé (le réglage du volume n'y change rien).
class WebSilenceWatch {
  /// Contrôles (un toutes les demi-secondes) où la lecture a avancé sans son.
  static const _checks = 4;

  Duration _last = Duration.zero;
  int _silent = 0;
  bool _done = false;

  /// Un fichier s'ouvre à [start].
  void reset([Duration start = Duration.zero]) {
    _last = start;
    _silent = 0;
    _done = false;
  }

  /// Vrai une fois, quand le fichier joue sans son. [audioBytes] : le son
  /// décodé jusqu'ici, null quand le navigateur ne le dit pas.
  bool check(Duration position, int? audioBytes) {
    if (_done || audioBytes == null) return false;
    if (audioBytes > 0) {
      _done = true;
      return false;
    }
    final moved = position > _last;
    _last = position;
    if (!moved || ++_silent < _checks) return false;
    _done = true;
    return true;
  }
}

/// Affiché pendant que Ma TV prépare une version dont le son se lit.
const webSilentFileNote =
    'Ton navigateur ne lit pas le son de ce fichier : Ma TV prépare une version qui marche…';

/// Ajouté quand Ma TV n'a pas pu préparer cette version.
const webSilentRetryHint = '« Réessayer » le lit sans le son.';

/// Shown when the browser can't reach Ma TV's file at all (usually Ma TV not
/// yet updated to answer the web version).
const webUnreachableMessage =
    'Le navigateur n\'arrive pas à joindre Ma TV pour ce fichier. '
    'Vérifie que Ma TV est à jour sur la seedbox, ou regarde-le sur l\'appli Android ou la TV.';

/// Shown when Ma TV's address is plain HTTP: the browser blocks it.
const webCatalogHttpMessage =
    'Catalogue IPTV indisponible dans le navigateur : l\'adresse de Ma TV est en http://. '
    'Ouvre la page Ma TV par son adresse https:// et enregistre ses réglages '
    '(ou clique « Brancher Jellyfin »).';

/// Why the web version has no IPTV catalogue, from Ma TV's address as it
/// knows it (null when not known yet), in French; null when nothing stops it.
String? webCatalogBlockedReason(String? maTvUrl) {
  final url = maTvUrl?.trim() ?? '';
  if (url.isEmpty) {
    return 'Catalogue IPTV indisponible dans le navigateur : l\'adresse de Ma TV '
        'n\'est pas connue (collection « VJOD – TV » absente de Jellyfin). '
        'Dans Ma TV, clique « Brancher Jellyfin ».';
  }
  if (webMayUseCatalog(isMaTv: true, portal: url)) return null;
  if (Uri.tryParse(url)?.isScheme('http') ?? false) return webCatalogHttpMessage;
  return 'Catalogue IPTV indisponible dans le navigateur : l\'adresse de Ma TV n\'est pas valide.';
}

/// Whether the home page warns about it once: only for an address in plain
/// HTTP, the one mistake the viewer can fix (no Ma TV at all says nothing).
bool webCatalogShouldWarn(String? maTvUrl) =>
    webCatalogBlockedReason(maTvUrl) == webCatalogHttpMessage;
