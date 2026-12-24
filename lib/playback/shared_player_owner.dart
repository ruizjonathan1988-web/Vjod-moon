/// Un lecteur natif partagé (ExoPlayer, le lecteur d'Apple) sert à tous les
/// écrans de VJOD. Quand un épisode remplace le précédent, le nouvel écran
/// s'ouvre avant que l'ancien soit fermé : seul le dernier arrivé a le droit
/// d'arrêter le lecteur, sinon l'ancien coupe l'épisode qui vient de partir.
class SharedPlayerOwner {
  SharedPlayerOwner();

  static final exo = SharedPlayerOwner();
  static final apple = SharedPlayerOwner();

  Object? _owner;

  void claim(Object owner) => _owner = owner;

  bool isOwner(Object owner) => identical(owner, _owner);

  /// Rend le lecteur ; vrai si [owner] l'avait encore (à lui de l'arrêter).
  bool release(Object owner) {
    if (!identical(owner, _owner)) return false;
    _owner = null;
    return true;
  }
}
