# Essais sur appareils simulés

Ouvre VJOD sur une télé et sur un Fold (ouvert, debout, fermé) simulés, avec un
faux serveur : titres, affiches et compte inventés, aucun secret.

- **Lancer** : onglet Actions, « Essais sur appareils simulés », ou pousser un
  changement de ce dossier ou de `integration_test/essais` sur une branche
  `claude/…`.
- **Résultat** : les photos et `rapport.txt` dans les fichiers `essai-tele` et
  `essai-fold` de l'exécution.
- **Rouge** si un écran déborde ou plante, ou si la télécommande perd la
  sélection.
- **Ajouter un écran** : une ligne dans `_ecrans` de
  `integration_test/essais/essais_test.dart`.

Ne dit rien de la fluidité : une machine de GitHub n'a pas la puissance d'une
box. Les images de TMDB manquent aussi, puisque les titres n'existent pas.
