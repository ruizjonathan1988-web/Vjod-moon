/// Ce qu'une partie quittée laisse à dire : son écran est déjà parti, la fiche
/// du jeu le dit à sa place, une seule fois.
abstract final class GameExitNotice {
  static String? _gameId;
  static String? _message;

  static void keep(String gameId, String message) {
    _gameId = gameId;
    _message = message;
  }

  /// La phrase laissée par [gameId], ou null. Celle d'un autre jeu est
  /// oubliée : elle ne voudrait plus rien dire ici.
  static String? take(String gameId) {
    final message = _gameId == gameId ? _message : null;
    _gameId = _message = null;
    return message;
  }
}
