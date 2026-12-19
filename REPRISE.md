# VJOD — reprise et avancement

À lire avant de reprendre le travail, à mettre à jour à la fin de chaque tâche.

## Où on en est (19/12)

- `matv` : VJOD 5.65 (PR 251). Publiée en bêta dans `perso` (PR 252, 18/12).
- Pas de numéro de version dans les PR de fonctionnalité quand plusieurs conversations travaillent en parallèle : on le pose dans une PR d'assemblage.

## En cours

- **« Ok Google, mets Coco »** (PR 253, branche `claude/project-thread-5ex4di`) :
  - Fold : l'Assistant envoie la phrase à VJOD (`MEDIA_PLAY_FROM_SEARCH`, `SEARCH_ACTION` dans `AndroidManifest.xml`, `voiceLinkFrom` dans `MainActivity.kt`) → lien `moonfin://voix?q=…&lance=1` → recherche (`/search?voixcmd=…`).
  - `lib/util/voice_command.dart` comprend la phrase (mets, lance, le film…, sur VJOD) et choisit le titre ; lancé seulement s'il n'y a pas d'hésitation, sinon la liste reste affichée.
  - Box SFR (sans Assistant) : « mets Coco » au micro de la recherche lance aussi le film.
  - Tests : `test/util/voice_command_test.dart`, `test/data/services/deep_link_service_test.dart`.
  - Reste : Verif perso verte, fusion, puis essai réel sur le Fold (dire « sur VJOD » la première fois).

## Prochaines étapes

- Idées retenues par Jon, rangées par priorité : `idees/idees-vjod.md` dans les fichiers du projet.
- Après « Ok Google » : lancer aussi une chaîne de Ma TV ou un jeu à la voix (la phrase est déjà comprise, il manque la recherche dans les chaînes et les jeux au moment du lancement).
