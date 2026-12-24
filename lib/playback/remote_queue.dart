// VJOD : une liste de titres reçue d'ailleurs (envoi à la télé, « regarder
// ensemble »), une fois chaque titre demandé au serveur.

/// Garde les titres chargés ([loaded], null pour ceux qui ont raté) et retrouve
/// la place de celui qui a été demandé ([requested], dans la liste d'origine).
///
/// Un titre qui manque avant lui décale tout le reste : garder le même numéro
/// lançait l'épisode d'après. Null quand le titre demandé manque lui-même : en
/// lancer un autre à sa place serait pire que de le dire.
({List<T> items, int startIndex})? alignLoadedQueue<T extends Object>(
  List<T?> loaded,
  int requested,
) {
  if (loaded.isEmpty) return null;
  final wanted = requested.clamp(0, loaded.length - 1);
  if (loaded[wanted] == null) return null;
  return (
    items: loaded.whereType<T>().toList(growable: false),
    startIndex: loaded.take(wanted).whereType<T>().length,
  );
}
