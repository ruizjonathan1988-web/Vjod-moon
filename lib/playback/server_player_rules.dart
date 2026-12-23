// VJOD : les petites règles du lecteur des films du serveur, à part de l'écran
// pour pouvoir être essayées seules.

/// Où arrive un saut vers [target]. Tant que la durée est inconnue
/// ([duration] à zéro : le film charge, ou le serveur ne la donne pas), seul le
/// début borne le saut : la prendre pour la fin ramenait au début du film.
Duration clampSeek(Duration target, Duration duration) {
  if (target < Duration.zero) return Duration.zero;
  if (duration > Duration.zero && target > duration) return duration;
  return target;
}

/// Ce que l'écran dit quand un film ne démarre pas, à partir du mot technique
/// du lecteur ; null quand c'est la personne qui a arrêté. Le mot technique,
/// lui, part dans les signalements.
String? playbackFailureMessage(String? error) {
  final e = error?.trim() ?? '';
  if (e == 'startupRecoveryAborted') return null;
  if (e == 'mediaNotReady') {
    return 'L’image n’est jamais arrivée. Réessaie, ou choisis une qualité plus basse.';
  }
  if (isNetworkFailure(e)) {
    return 'Le serveur ne répond pas. Vérifie ta connexion, puis réessaie.';
  }
  return 'Lecture impossible. Réessaie dans un instant.';
}

/// Le réseau, et pas le film. `DioException` n'en est pas : elle couvre aussi un
/// serveur qui a bien répondu, par un refus.
bool isNetworkFailure(String error) => _network.hasMatch(error);

final _network = RegExp(
  r'SocketException|TimeoutException|HandshakeException|timed out|connection (refused|reset|closed|failed)|network is unreachable',
  caseSensitive: false,
);

/// La carte « Épisode suivant » se ferme alors que le film est au bout : il n'y
/// a plus rien à regarder, et le lecteur a déjà dit sa fin.
bool isAtTheEnd(Duration position, Duration duration) =>
    duration > Duration.zero &&
    duration - position <= const Duration(milliseconds: 1500);

/// Un film du serveur attend-il pour de bon ? Un démarrage qui n'en finit pas
/// ou raté, oui ; un chargement, seulement si la personne n'a pas mis en pause.
bool isServerFilmWaiting({
  required bool starting,
  required bool failed,
  required bool buffering,
  required bool paused,
}) => starting || failed || (buffering && !paused);
