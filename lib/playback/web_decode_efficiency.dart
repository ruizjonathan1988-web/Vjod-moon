import 'web_playback_capabilities_model.dart';

// Version web : ne pas envoyer à l'ordinateur une vidéo qu'il décode mal.
//
// `canPlayType` dit seulement qu'un format est connu. Un navigateur qui
// décode le HEVC sans la puce graphique (Safari sur un Mac d'avant 2017, par
// exemple) répond quand même oui, et un film 4K ou 10 bits rame ou s'arrête
// toutes les quelques secondes (signalé le 19/12 sur un Mac de 2016).
// `navigator.mediaCapabilities.decodingInfo` dit en plus si le décodage
// suivra (`smooth`) et s'il passe par la puce graphique (`powerEfficient`).

/// La réponse du navigateur pour un format et une taille d'image.
class WebDecodeVerdict {
  const WebDecodeVerdict({
    required this.supported,
    required this.smooth,
    required this.powerEfficient,
  });

  final bool supported;
  final bool smooth;
  final bool powerEfficient;

  /// Suffit pour du 1080p : le processeur s'en sort tant que le navigateur
  /// pense suivre.
  bool get playsHd => supported && smooth;

  /// Suffit pour du 4K : sur un vieil ordinateur, seule la puce graphique
  /// tient, quoi qu'en pense le navigateur.
  bool get playsUhd => supported && smooth && powerEfficient;
}

/// Les cas demandés une fois au lancement de la version web. Chacun reste
/// nul tant que le navigateur n'a pas répondu, ou s'il ne sait pas répondre ;
/// un cas nul ne change rien.
class WebDecodeVerdicts {
  const WebDecodeVerdicts({
    this.hevc1080,
    this.hevc2160,
    this.hevcMain10_1080,
    this.hevcMain10_2160,
    this.av1_1080,
    this.av1_2160,
    this.avc2160,
  });

  final WebDecodeVerdict? hevc1080;
  final WebDecodeVerdict? hevc2160;
  final WebDecodeVerdict? hevcMain10_1080;
  final WebDecodeVerdict? hevcMain10_2160;
  final WebDecodeVerdict? av1_1080;
  final WebDecodeVerdict? av1_2160;
  final WebDecodeVerdict? avc2160;

  static const none = WebDecodeVerdicts();

  bool get isEmpty =>
      hevc1080 == null &&
      hevc2160 == null &&
      hevcMain10_1080 == null &&
      hevcMain10_2160 == null &&
      av1_1080 == null &&
      av1_2160 == null &&
      avc2160 == null;
}

const _hdWidth = 1920;
const _hdHeight = 1080;

/// Réduit [caps] à ce que l'ordinateur décode sans peiner : le serveur envoie
/// alors une image plus légère au lieu d'un fichier qui rame.
///
/// - Un format qui ne suit pas même en 1080p est retiré : le serveur
///   réencode en H.264, que tout ordinateur décode avec sa puce graphique.
/// - Un format qui suit en 1080p mais pas en 4K reste, limité au 1080p :
///   seuls les fichiers 4K sont réencodés.
/// - Le HEVC 10 bits (la plupart des films 4K et HDR) qui ne suit pas en
///   1080p est retiré seul ; le HEVC 8 bits reste.
///
/// Ne fait que retirer : une réponse n'active jamais ce que [caps] avait éteint.
WebPlaybackCapabilities applyWebDecodeVerdicts(
  WebPlaybackCapabilities caps,
  WebDecodeVerdicts verdicts,
) {
  if (verdicts.isEmpty) return caps;
  var out = caps;

  bool fails(WebDecodeVerdict? v, bool Function(WebDecodeVerdict) ok) =>
      v != null && !ok(v);

  // HEVC
  if (out.supportsHevc && fails(verdicts.hevc1080, (v) => v.playsHd)) {
    out = out.copyWith(
      supportsHevc: false,
      supportsHevcMain10: false,
      hevcMainLevel: 0,
      supportsHevcDolbyVision: false,
      supportsHevcDolbyVisionEl: false,
      supportsHevcHdr10: false,
      supportsHevcHdr10Plus: false,
      supportsDvProfile5: false,
      supportsDvProfile7: false,
      supportsDvProfile8: false,
    );
  } else if (out.supportsHevc) {
    if (out.supportsHevcMain10 &&
        fails(verdicts.hevcMain10_1080, (v) => v.playsHd)) {
      out = out.copyWith(
        supportsHevcMain10: false,
        supportsHevcHdr10: false,
        supportsHevcHdr10Plus: false,
        supportsHevcDolbyVision: false,
        supportsDvProfile5: false,
        supportsDvProfile8: false,
      );
    }
    final uhdFails =
        fails(verdicts.hevc2160, (v) => v.playsUhd) ||
        (out.supportsHevcMain10 &&
            fails(verdicts.hevcMain10_2160, (v) => v.playsUhd));
    if (uhdFails) {
      out = out.copyWith(
        maxResolutionHevcWidth: _tighter(out.maxResolutionHevcWidth, _hdWidth),
        maxResolutionHevcHeight: _tighter(
          out.maxResolutionHevcHeight,
          _hdHeight,
        ),
      );
    }
  }

  // AV1
  if (out.supportsAv1 && fails(verdicts.av1_1080, (v) => v.playsHd)) {
    out = out.copyWith(
      supportsAv1: false,
      supportsAv1Main10: false,
      supportsAv1DolbyVision: false,
      supportsAv1Hdr10: false,
      supportsAv1Hdr10Plus: false,
    );
  } else if (out.supportsAv1 && fails(verdicts.av1_2160, (v) => v.playsUhd)) {
    out = out.copyWith(
      maxResolutionAv1Width: _tighter(out.maxResolutionAv1Width, _hdWidth),
      maxResolutionAv1Height: _tighter(out.maxResolutionAv1Height, _hdHeight),
    );
  }

  // Le H.264 reste toujours : c'est ce que le serveur envoie à la place.
  // Seul son 4K est limité.
  if (out.supportsAvc && fails(verdicts.avc2160, (v) => v.playsUhd)) {
    out = out.copyWith(
      maxResolutionAvcWidth: _tighter(out.maxResolutionAvcWidth, _hdWidth),
      maxResolutionAvcHeight: _tighter(out.maxResolutionAvcHeight, _hdHeight),
    );
  }

  return out;
}

/// 0 veut dire « sans limite » dans le modèle.
int _tighter(int current, int cap) =>
    current <= 0 || current > cap ? cap : current;

/// Un cas à demander au navigateur.
class WebDecodeProbe {
  const WebDecodeProbe({
    required this.contentType,
    required this.width,
    required this.height,
    required this.bitrate,
  });

  final String contentType;
  final int width;
  final int height;
  final int bitrate;
}

/// Les cas, dans l'ordre des champs de [WebDecodeVerdicts]. Les débits sont
/// ceux d'un fichier de film ordinaire.
const webDecodeProbes = <String, WebDecodeProbe>{
  'hevc1080': WebDecodeProbe(
    contentType: 'video/mp4; codecs="hvc1.1.6.L120.B0"',
    width: 1920,
    height: 1080,
    bitrate: 8000000,
  ),
  'hevc2160': WebDecodeProbe(
    contentType: 'video/mp4; codecs="hvc1.1.6.L153.B0"',
    width: 3840,
    height: 2160,
    bitrate: 20000000,
  ),
  'hevcMain10_1080': WebDecodeProbe(
    contentType: 'video/mp4; codecs="hvc1.2.4.L120.B0"',
    width: 1920,
    height: 1080,
    bitrate: 8000000,
  ),
  'hevcMain10_2160': WebDecodeProbe(
    contentType: 'video/mp4; codecs="hvc1.2.4.L153.B0"',
    width: 3840,
    height: 2160,
    bitrate: 20000000,
  ),
  'av1_1080': WebDecodeProbe(
    contentType: 'video/mp4; codecs="av01.0.08M.08"',
    width: 1920,
    height: 1080,
    bitrate: 6000000,
  ),
  'av1_2160': WebDecodeProbe(
    contentType: 'video/mp4; codecs="av01.0.12M.10"',
    width: 3840,
    height: 2160,
    bitrate: 16000000,
  ),
  'avc2160': WebDecodeProbe(
    contentType: 'video/mp4; codecs="avc1.640033"',
    width: 3840,
    height: 2160,
    bitrate: 30000000,
  ),
};

/// Les réponses, rangées par nom comme dans [webDecodeProbes].
WebDecodeVerdicts webDecodeVerdictsFrom(Map<String, WebDecodeVerdict> answers) {
  return WebDecodeVerdicts(
    hevc1080: answers['hevc1080'],
    hevc2160: answers['hevc2160'],
    hevcMain10_1080: answers['hevcMain10_1080'],
    hevcMain10_2160: answers['hevcMain10_2160'],
    av1_1080: answers['av1_1080'],
    av1_2160: answers['av1_2160'],
    avc2160: answers['avc2160'],
  );
}
