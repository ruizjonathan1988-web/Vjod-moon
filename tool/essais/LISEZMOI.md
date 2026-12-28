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
  `integration_test/essais/essais_app.dart`.

Ces essais-là ne disent rien de la fluidité : voir plus bas. Les images de TMDB
manquent aussi, puisque les titres n'existent pas.

## Mesurer la fluidité

`fluidite.sh` ouvre VJOD, construit pour Linux en mode « télé », face au même
faux serveur (long catalogue, affiches servies sur place). Il parcourt
l'Accueil, Films et Séries, et note pour chaque étape le nombre d'images et le
temps de calcul et de dessin de chacune, en millisecondes.

**C'est une comparaison, pas un verdict** : la machine n'a pas de carte
graphique et ce n'est pas Android. Mesurer deux constructions, avant et après,
au moins trois fois chacune en alternant, et comparer les médianes. Le vrai
résultat se lit sur la box, dans À propos › Fluidité des écrans.

1. Paquets (Ubuntu) : `xvfb dbus gnome-keyring xdg-user-dirs clang cmake
   ninja-build lld llvm pkg-config libgtk-3-dev liblzma-dev libmpv-dev
   libsecret-1-dev libasound2-dev libwebkit2gtk-4.1-dev
   libayatana-appindicator3-dev libnotify-dev libkeybinder-3.0-dev
   libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev`, et Node.
2. Textes : `flutter pub get && flutter gen-l10n` (ne pas valider `lib/l10n`).
3. Construire :

   ```
   flutter build linux --profile \
     --target integration_test/essais/fluidite_app.dart \
     --dart-define=VJOD_SERVEUR=http://localhost:8200 \
     --dart-define=MOONFIN_FORCE_TV=true
   ```

4. Mesurer : `tool/essais/fluidite.sh build/linux/x64/profile/bundle /tmp/mesure`.
   Le tableau s'affiche, le détail est dans `mesures.json`. Le premier passage
   connecte le compte inventé ; `ESSAI_PROFIL=dossier` le garde pour les
   suivants.

Si sqlite.org est bloqué, donner à CMake des sources locales avec
`FETCHCONTENT_SOURCE_DIR_SQLITE3`.
