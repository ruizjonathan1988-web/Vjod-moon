---
name: vjod-design
description: Règles de design et d'ergonomie propres à VJOD (couleurs de provenance, focus à la télécommande, lecture de loin, Galaxy Fold, petites box). À lire AVANT de créer, modifier, critiquer ou maquetter un écran, un bouton, un badge, un texte ou une animation de VJOD.
---

# Design de VJOD

VJOD se regarde du canapé avec une télécommande, et se tient à la main sur un Fold. Un écran est réussi quand on sait en deux secondes **où on est, ce qui est sélectionné et ce que fait OK**.

Les chemins et valeurs ci-dessous ont été relevés dans le code le 23/12/2026 (VJOD 5.95). Vérifie-les avant de t'y fier : le code a raison.

## 1. Les couleurs disent d'où vient un titre

| Sens | Mot sur la fiche | Couleur | Dans le code |
|---|---|---|---|
| Sur le serveur, prêt | « Sur le serveur » | vert `#7FD6A8` | `AppColorScheme.statusAvailable` |
| Par l'IPTV | « Merci l'IPTV » | violet `#B48CFF` | `vjodIptvColor` |
| Pas encore là | « À demander » | rouge `#C9403F` | `AppColorScheme.accent` |
| Demandé, en attente | « Demandé » | or `#E3C07E` | `statusRequested`, `statusPending` |
| En téléchargement | « En route » | bleu `#8DB8F2` | `statusDownloading` |
| Raté | « Échec » | corail `#E07A7A` | `statusError` |

Source de référence : `lib/ui/widgets/vjod/vjod_source_color.dart` et `packages/design/lib/src/theme/themes/vjod_theme_spec.dart`.

- Vert, violet et rouge de provenance sont **décidés par Jon** : ne les change pas et ne leur donne pas un autre sens.
- Le rouge est aussi la couleur du logo et des petites marques (onglet actif, pastille de compte). Ne l'emploie pas pour un bouton « Regarder » : il voudrait dire « à demander ».
- Jamais la couleur seule : toujours un mot, et une icône quand la place le permet.
- Le rouge est trop sombre pour du petit texte sur le fond (contraste 4,0). Écris « À demander » en ivoire à côté d'une pastille rouge, comme `catalogue_screen.dart`.
- Prends les jetons (`AppColorScheme`, `vjodInk`, `vjodPage`, `vjodButton`), pas un `Color(0x…)` écrit à la main : VJOD a d'autres thèmes.

## 2. Le style

- Fond presque noir `#0B0B0D`, texte ivoire `#EDEBE6`. Pas de noir pur ni de blanc pur.
- Titres d'écran et titres de film en Anton, capitales : `Text(titre.toUpperCase(), style: vjodDisplay(taille))`. Le reste en Roboto. Jamais un paragraphe en Anton.
- **Le bouton principal est ivoire à texte sombre**, les autres gris foncé : `VjodButton(light: true)` puis `VjodButton()`. Un seul bouton principal par écran.
- Coins peu arrondis, comme une affiche : 4 à 6. La forme pilule est réservée aux filtres et aux choix.
- L'image du film fait le décor. Pas de dégradé ni de lueur ajoutés sans raison.
- Avant de dessiner une pièce, cherche-la : `lib/ui/widgets/vjod/vjod_widgets.dart` (`VjodButton`, `VjodSegmented`, `VjodRowHeader`, `VjodFocusable`, `VjodPickCard`), `vjod_action_sheet.dart`, `vjod_wide_card.dart`.

## 3. La télécommande

- Un seul élément a l'air sélectionné. L'anneau ivoire détaché de `vjodFocusRing` (écart couleur du fond, puis ivoire) se voit sur toutes les affiches ; un simple bord fin ou un changement de teinte ne suffit pas.
- « Choisi » et « sélectionné par la télécommande » sont deux états différents : ils doivent se distinguer quand ils tombent sur le même élément.
- À l'ouverture, la sélection est déjà posée sur l'action la plus probable (`RequestInitialFocus`, `autofocus`). Si le contenu arrive plus tard, elle ne saute pas ailleurs.
- Haut, bas, gauche, droite mènent toujours là où l'œil le prévoit. Aucun cul-de-sac : chaque élément s'atteint et se quitte.
- Retour ferme ce qui est devant, une seule chose à la fois, et rend la sélection à l'endroit d'où l'on vient (`runAfterBackKeyUp`, `HubFocusMemory`).
- OK agit, l'appui long ou Menu ouvre les options. Rien d'indispensable ne doit dépendre du seul appui long.
- La touche OK n'est pas toujours la même : passe par `isSelectKey` / `isActivateKey` (`lib/util/focus/`), pas par une liste de touches refaite à la main. `VjodFocusable` a encore la sienne, plus courte : à savoir si une télécommande ne répond pas.
- Compte les appuis pour l'action principale. Si une version en demande plus qu'avant, il faut une bonne raison.
- L'agrandissement au focus a besoin de marge, sinon l'affiche est coupée ou recouvre sa voisine. Il varie selon la pièce : 1,02 (`FocusTheme`), 1,12 sur télé pour les affiches (`MediaCard`, avec sa marge `MediaCard.focusGap`).

## 4. Lire de loin

- Toute télé est dessinée sur une toile de **1150 points de large** (`lib/util/tv_ui_scale.dart`). Les maquettes sont en 1280 : les écrans multiplient par `s = largeur / 1280`, borné.
- Repères maison pour la télé, sur la toile de 1150 (décidés ici, à ajuster après essai sur la box) :
  - texte qui aide à choisir (état, durée, titre d'affiche) : 14 au moins ;
  - texte courant : 16 au moins ;
  - titre de rangée : 22 au moins.
- Marge de sécurité : environ 5 % de chaque côté, soit 58 à gauche et à droite et 32 en haut et en bas ([conseil d'Android TV](https://developer.android.com/design/ui/tv/guides/styles/layouts)). Le fond peut déborder, pas le texte ni la sélection.
- Contraste : 4,5 au moins pour du texte. Sur le fond, l'ivoire atténué passe à partir de 0,5 d'opacité (4,7) et échoue à 0,4 (3,4). Sur une image, ajoute un voile sombre derrière le texte.
- Deux lignes au plus pour un titre, trois ou quatre pour un résumé.
- Le mode simple agrandit le texte de 10 % (`simpleModeTextScale`) : rien ne doit déborder.

## 5. Le Fold et les téléphones

- La forme vient de `ScreenForm.of(context)` (`lib/ui/layout/screen_form.dart`), jamais du nom de l'appareil :
  - `cover` : Fold fermé, court. **La hauteur manque en premier** : resserre les marges, l'action principale reste visible sans défiler ;
  - `phone` : une colonne ;
  - `unfolded` : Fold ouvert, tablette. Limite la largeur du texte et des choix (720 environ) au lieu de tout étirer ;
  - `large` : télé, ordinateur.
- Plier ou déplier ne perd ni la page, ni la position, ni la saisie.
- Une cible au doigt fait au moins 48 sur 48, même si son dessin est plus petit.
- Le Fold de Jon ne signale pas sa charnière : le mode posé se choisit à la main (`Tabletop.forced`).

## 6. Les petites box

- Box SFR, Fire TV, projecteurs : 2 Go de mémoire au plus, puce graphique faible. Même VJOD, moins d'effets : `VjodLight.on` (en automatique, box de moins de 3 Go ou qui saccade) et `lib/util/device_performance.dart`.
- Pas de flou en direct sur télé : `GlassCapability` le coupe par défaut sur Android TV, ne le contourne pas. Pour un fond flou, `BakedBlurImage`.
- Pas d'animation permanente. Un changement d'état dure 120 à 150 ms.
- Une image se charge à la taille affichée (`BoundedNetworkImage`, `OfflineAwareImage`) ; une longue liste se construit au fur et à mesure (`ListView.builder`).
- Respecte `MediaQuery.disableAnimationsOf(context)` : sans animation, l'écran final est le même.

## 7. Les mots

- Français simple, phrases courtes. Les textes récents tutoient ; beaucoup d'anciens vouvoient. **Dans un nouvel écran, tutoie ; ne mélange pas les deux dans un même écran.**
- Un bouton dit ce qu'il fait : « Demander », « Autre idée », « Réessayer ». Pas « OK » ni « Valider ».
- Un même état garde le même mot partout (tableau du § 1). C'est la cible, pas l'existant : on trouve aussi « Prêt », « Validé », « En attente » ou « Demander » selon l'écran. Ne crée pas un mot de plus.
- Textes traduits par `AppLocalizations` (fichiers `lib/l10n/*.arb`) ou `vjodText(context, fr:, en:, ru:, zh:)`.
- Jamais de mots « TV », « IPTV » ou « replay » sur une **page publique** (site, fiche de magasin, présentation du dépôt). Dans l'appli et dans le code, ils sont permis.

## 8. Les quatre états d'un écran

1. **Chargement** : la forme de la page (`lib/ui/widgets/skeleton/`) plutôt qu'une roue au milieu. Une actualisation garde le contenu affiché.
2. **Vide** : pourquoi c'est vide, et un bouton pour avancer.
3. **Panne** : ce qui s'est passé en français, et « Réessayer ». Aucune panne silencieuse, aucune adresse ni clé à l'écran.
4. **Contenu**.

Sur télé, un écran vide ou en panne sans bouton laisse la télécommande sans rien à sélectionner : c'est un défaut.

## Méthode

1. **Regarde l'écran réel** avant de juger : capture, ou rendu dans un test (`test/vjod/vjod_preview_test.dart` montre comment). Dis-le si tu n'as lu que le code.
2. Critique dans cet ordre : l'action principale, la sélection, la lecture de loin, la cohérence avec les autres écrans, puis l'esthétique.
3. Propose trois idées au plus, chacune avec une image avant / après, ce qu'elle change pour Jon, son effort et les écrans touchés. Jon lit sur son téléphone.
4. Attends son accord avant de coder. Certaines zones peuvent être confiées à un autre compte : demande.
5. Une fois codé, vérifie quatre formes (télé, Fold fermé, Fold ouvert, téléphone), avec un titre très long et sans image, puis la sélection au départ et au retour. Ajoute un test.
6. L'essai final se fait sur la vraie box et le vrai Fold. Une image ne prouve ni la fluidité ni la lisibilité du canapé.

## Les autres outils

- Critique d'un écran : [design-critique](../design-critique/SKILL.md) · textes : [ux-copy](../ux-copy/SKILL.md)
- Lisibilité et accès : [accessibility-review](../accessibility-review/SKILL.md) · cohérence : [design-system](../design-system/SKILL.md)
- Mouvement : [motion-and-haptics](../motion-and-haptics/SKILL.md) · formes d'écran : [adaptive-layout](../adaptive-layout/SKILL.md)
- Vide, panne, attente : [ui-states-and-feedback](../ui-states-and-feedback/SKILL.md) · fluidité : [flutter-performance](../flutter-performance/SKILL.md)

Ouvre seulement celui qui sert à la demande.
