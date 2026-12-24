// Quand l'IPTV (Ma TV : films, séries, chaînes) quitte ExoPlayer pour mpv.
//
// ExoPlayer (Media3) affiche directement sur une surface matérielle, comme
// TiviMate ; mpv, sur Android, recopie chaque image décodée en mémoire avant de
// la rendre à Flutter, ce qui fait saccader la 4K. Jusqu'ici, un film
// passait sur mpv pour toute la lecture dès qu'ExoPlayer n'avait pas d'image au
// bout de 25 s (contre 60 s pour mpv), alors que Ma TV peut mettre près d'une
// minute à trouver une source qui répond : ExoPlayer était accusé d'un
// démarrage lent du serveur. Les chaînes, elles, passaient sur mpv au bout de
// 9 s sans image, ou à la moindre erreur.
//
// Désormais, on ne quitte ExoPlayer que quand il est vraiment en cause :
// décodeur, format qu'il ne lit pas, son sans image, données en réserve qu'il
// ne joue pas. Une source lente ou injoignable n'est pas sa faute : il garde le
// même temps que mpv, et à la fin, c'est le message clair habituel.
//
// Tout est ici en fonctions pures, testées dans iptv_exo_policy_test.dart.

/// Pourquoi ExoPlayer s'est arrêté, autant que VJOD puisse le dire.
enum ExoTrouble {
  /// ExoPlayer lui-même : décodeur, format ou conteneur qu'il ne lit pas,
  /// sortie son, données en réserve qu'il ne joue pas. mpv peut faire mieux.
  exo,

  /// Le chemin jusqu'au film : Ma TV, le fournisseur ou le réseau (pas de
  /// réponse, erreur HTTP, connexion coupée). mpv n'y ferait pas mieux.
  source,

  /// Impossible à dire.
  unknown,
}

/// Ce que le lecteur fait ensuite.
enum IptvStep {
  /// Rien encore : on attend l'image.
  wait,

  /// On rouvre avec ExoPlayer (Ma TV cherche peut-être encore une source).
  retryExo,

  /// ExoPlayer est en cause : mpv prend la suite.
  toMpv,

  /// Rien ne vient : le message clair, et le signalement à Ma TV.
  giveUp,
}

class IptvExoPolicy {
  const IptvExoPolicy._();

  /// Le temps laissé à la première image, à ExoPlayer comme à mpv : Ma TV
  /// essaie jusqu'à 6 sources avant d'en trouver une qui répond.
  static const firstPictureWait = Duration(seconds: 60);

  /// ExoPlayer qui « joue » (le son avance) depuis ce temps sans avoir montré
  /// d'image ne sait pas décoder la vidéo : c'est sa faute.
  static const soundOnlyAfter = Duration(seconds: 6);

  /// Une attente sans fin alors qu'ExoPlayer a au moins ceci en réserve : les
  /// données sont là, c'est lui qui ne les joue pas.
  static const holdsData = Duration(seconds: 10);

  /// Ce que dit une erreur d'ExoPlayer ([e] : l'événement de Media3, avec
  /// `kind`, `errorCodeName` ou `code` selon le cas).
  static ExoTrouble classify(Map<String, dynamic> e) {
    final kind = (e['kind'] ?? '').toString();
    if (kind.startsWith('unsupported_') || kind == 'playback_stalled') return ExoTrouble.exo;
    final name = (e['errorCodeName'] ?? '').toString().toUpperCase();
    if (name.isNotEmpty) {
      // Le texte en clair (http://) refusé est propre à ExoPlayer : mpv le lit.
      if (name.contains('CLEARTEXT')) return ExoTrouble.exo;
      if (name.contains('DECOD') ||
          name.startsWith('ERROR_CODE_AUDIO_TRACK') ||
          name.startsWith('ERROR_CODE_PARSING') ||
          name.startsWith('ERROR_CODE_VIDEO_FRAME') ||
          name.startsWith('ERROR_CODE_DRM')) {
        return ExoTrouble.exo;
      }
      if (name == 'ERROR_CODE_IO_UNSPECIFIED') return ExoTrouble.unknown;
      if (name.startsWith('ERROR_CODE_IO') || name == 'ERROR_CODE_BEHIND_LIVE_WINDOW') {
        return ExoTrouble.source;
      }
      return ExoTrouble.unknown;
    }
    // Les codes de Media3 : 2xxx réseau, 3xxx lecture du conteneur, 4xxx
    // décodage, 5xxx sortie son, 6xxx DRM, 7xxx traitement de l'image.
    final code = int.tryParse('${e['code'] ?? ''}');
    if (code != null) {
      if (code >= 2000 && code < 3000) return code == 2000 ? ExoTrouble.unknown : ExoTrouble.source;
      if (code >= 3000 && code < 8000) return ExoTrouble.exo;
    }
    return ExoTrouble.unknown;
  }

  /// Une erreur avant la première image, sur ExoPlayer.
  /// [retried] : ExoPlayer a déjà été rouvert une fois pour cette lecture.
  static IptvStep onExoError(ExoTrouble trouble, {required bool retried}) {
    switch (trouble) {
      case ExoTrouble.exo:
        return IptvStep.toMpv;
      case ExoTrouble.source:
        // Ma TV trouvera peut-être une autre source : une fois de plus, puis
        // le message. mpv ne joindrait pas mieux la source.
        return retried ? IptvStep.giveUp : IptvStep.retryExo;
      case ExoTrouble.unknown:
        // Comme avant : une fois de plus, puis mpv.
        return retried ? IptvStep.toMpv : IptvStep.retryExo;
    }
  }

  /// Coupures rattrapées toutes seules en [cutsWithin], avant le message.
  static const maxCuts = 3;
  static const cutsWithin = Duration(minutes: 10);

  /// L'image jouait et le flux s'est arrêté. [cuts] : combien de fois déjà
  /// depuis dix minutes. On rouvre au même endroit ; un défaut d'ExoPlayer qui
  /// revient passe sur mpv.
  static IptvStep onCut(ExoTrouble trouble, {required bool onExo, required int cuts}) {
    if (cuts >= maxCuts) return IptvStep.giveUp;
    if (onExo && trouble == ExoTrouble.exo && cuts >= 1) return IptvStep.toMpv;
    return IptvStep.retryExo;
  }

  /// Le temps laissé au réseau avant de rouvrir.
  static Duration cutWait(int cuts) => Duration(seconds: cuts <= 0 ? 0 : (cuts == 1 ? 3 : 8));

  /// Toujours pas d'image après [waited].
  /// [soundFor] : depuis combien de temps le lecteur joue (son qui avance)
  /// sans image ; [limit] : le temps laissé à la première image.
  static IptvStep onNoPicture({
    required bool onExo,
    required Duration waited,
    Duration soundFor = Duration.zero,
    Duration limit = firstPictureWait,
  }) {
    if (onExo && soundFor >= soundOnlyAfter) return IptvStep.toMpv;
    if (waited < limit) return IptvStep.wait;
    return IptvStep.giveUp;
  }

  /// ExoPlayer attend sans fin (le minuteur d'attente est passé).
  /// [picture] : une image a déjà été montrée ; [bufferedAhead] : ce qu'il a
  /// en réserve devant la position.
  static IptvStep onExoStall({
    required bool picture,
    required Duration bufferedAhead,
    required bool retried,
  }) {
    if (bufferedAhead >= holdsData) return IptvStep.toMpv;
    // Pas encore d'image et peu de données : Ma TV cherche encore une source,
    // l'attente de la première image s'en charge.
    if (!picture) return IptvStep.wait;
    // Le film jouait et les données n'arrivent plus : on rouvre ExoPlayer
    // (nouvelle connexion) une fois, puis mpv comme avant.
    return retried ? IptvStep.toMpv : IptvStep.retryExo;
  }
}
