/// VJOD's versions and what each brought, newest first. The first entry is
/// the version being built: « À propos » shows it, the app shows it once after
/// updating, and the build (perso-apk.yml) writes it on the GitHub release, so
/// the update window can say « VJOD 4.1 » and what changed.
///
/// Every update adds an entry on top, with the next number (4.2, 4.3…), in
/// French, one line per change, said the way the household would.
library;

class VjodRelease {
  final String version;
  final List<String> changes;

  const VjodRelease(this.version, this.changes);
}

const vjodReleases = <VjodRelease>[
  VjodRelease('6.4', [
    '« Ma liste » remplace Favoris : elle montre aussi les films et séries mis de côté qui ne sont pas encore sur ton serveur, sauf en mode enfant (thèmes VJOD et Écrin).',
    'Explorer : les rayons de films et de séries prennent le style des onglets Films et Séries (thèmes VJOD et Écrin).',
    'Fiche d’une série : la liste des épisodes s’ouvre sur celui où tu en es (thèmes VJOD et Écrin).',
    'À la télécommande, avec le menu en haut, la touche haut mène à l’onglet ouvert, plus toujours à Accueil (thèmes VJOD et Écrin).',
    'Explorer garde tes collections de Noël et d’Halloween hors saison, et « Sur le serveur » recharge moins de titres quand tu y reviens.',
    'Appareils Android récents : à partir de la mise à jour suivante, VJOD prend tout seul un fichier plus léger.',
  ]),
  VjodRelease('6.3', [
    'Films et Séries : le filtre « Sur le serveur » montre tous les titres que ton profil peut voir, avec un seul bouton pour les trier. Les affiches des films ont la même taille que celles des séries.',
    '« Toute ma bibliothèque » prend le style des onglets Films et Séries (thèmes VJOD et Écrin, affichage classique).',
    'Dans tes bibliothèques, les collections du serveur ne se mêlent plus aux films et aux séries.',
    'Explorer : les collections « [Smart] » du serveur qui répètent un rayon sont cachées.',
    'Sur le web, hors Safari : quand le navigateur ne lit pas le son d’un film ou d’une série IPTV, VJOD le rouvre au même endroit dans une version préparée par Ma TV, avec le son. Si elle n’y arrive pas, un message le dit.',
  ]),
  VjodRelease('6.2', [
    'Sous-titres décalés : avance ou recule jusqu’à 10 secondes à la fois. Pour un sous-titre en texte de ton serveur, ou téléchargé par Ma TV, tu peux aussi choisir la réplique que tu entends : ils se calent d’un coup.',
    'Fiche d’une série hors de ton serveur : choisis ta saison et ton épisode. Une saison présente seulement dans une autre version de tes langues est proposée aussi.',
    'En route, avec Ma TV à jour : un titre téléchargé mais refusé au rangement affiche « Pas rangé » et la raison. Un film téléchargé et déjà rangé passe en « Prêt » (sauf en 4K).',
    'Grille, Mes émissions, Enregistrements et les pages d’une chaîne prennent la couleur de leur onglet (thème VJOD).',
  ]),
  VjodRelease('6.1', [
    'Séries : la même distance des deux côtés de l’étagère.',
    'Sport, Accueil, rattrapage et liste des chaînes : avec le thème VJOD, la couleur de l’onglet descend du menu sur le haut de la page, au lieu de s’arrêter net.',
  ]),
  VjodRelease('6.0', [
    'Nouveau dessin pour l’Accueil, En route, le Direct, les Réglages et le menu du haut ou du bas. Les réglages sont rangés en six familles, et leur recherche comprend les mots de tous les jours.',
    'Accueil : les films sont dans un cadre, les séries en coffret, posées sur une tablette quand la rangée n’a que des séries. Les jeux de « Reprendre » sont dans la coque de leur console, et le titre choisi prend la couleur de son onglet.',
    'Accueil sur télé et ordinateur : une affiche choisie reste debout, avec ses notes et son résumé dessous (rangées modernes).',
    'Films : une grille de cadres, cinq par ligne sur grand écran et trois sur téléphone, avec un halo doré sur le film choisi. Les titres tiennent sur deux lignes.',
    'Films : la touche bas ne file plus jusqu’à « Voir plus » par-dessus les affiches qui restent.',
    'Séries : des étagères plus sobres, avec une seule lumière, sous la série choisie.',
    'Jeux : sur les étagères, chaque jeu est dans la coque de sa console, ou dans un boîtier simple. La page se filtre par type (8, 16 ou 64 bits, portables, à disques), puis par console.',
    'L’épisode suivant garde la langue, les sous-titres et la vitesse, même d’une source à l’autre si la série porte le même nom. La vitesse reste tant que VJOD est ouvert.',
    'Écrans vides et pannes : de nouveaux dessins et des phrases plus claires. Dans Sport et Direct, quand Ma TV ne répond pas, la page le dit au lieu d’annoncer une journée vide.',
    'Sport : un jour sans match, « Matchs à revoir » t’y emmène, et la télécommande suit.',
  ]),
  VjodRelease('5.99', [
    'Quand le serveur ou le réseau est en panne, la fiche, Films, Séries, Genres, Favoris, En route, le rattrapage et les jeux populaires le disent, avec « Réessayer » ou une reprise toute seule, au lieu de faire comme si tout allait bien.',
    'Fiche : pour un film qui n’est pas sur ton serveur, « Reprendre » affiche la bonne minute dès le retour du lecteur. Une saison supprimée disparaît tout de suite avec ses épisodes.',
    'Fiche d’une série : « Demander » une saison manquante marche, et VJOD dit si la demande est partie ou refusée.',
    'Un film ou une série qui vient d’arriver sur Ma TV apparaît sans relancer VJOD (cela peut prendre un quart d’heure).',
    'Annuler une demande en russe n’arrête plus le téléchargement en français, et inversement.',
    'Un enregistrement reprend là où tu t’étais arrêté, sur tes appareils reliés à Ma TV avec le même profil, et revient dans « Reprendre » (sauf en mode enfant).',
    'Rattrapage : « Suivre » et « Pas pour nous » disent quand ils n’ont pas marché.',
    'Jeux lancés dans VJOD : Dreamcast, GameCube et PSP ont maintenant une sauvegarde par profil. Au premier lancement, chacun retrouve une copie des parties déjà faites dans VJOD sur cet appareil. Avec un émulateur installé à part, rien ne change.',
    'Dreamcast dans VJOD : chaque jeu a sa propre carte mémoire. Reprendre une partie n’efface plus celles des autres jeux.',
    'Accueil plus léger : les affiches ne font plus redessiner l’écran après leur arrivée. Sur les box, il s’affiche d’un coup après l’ouverture, sans fondu qui saccade.',
    'Accueil : les rangées ne débordent plus les unes sur les autres. Sur ordinateur, changer la taille de la fenêtre ne laisse plus de vide noir à la place de « Ce soir ».',
    'Films et Séries sur téléphone : trois affiches par ligne, sans grand trou au milieu.',
    'Favoris : les noms sont en français, aussi sur l’Accueil et dans les réglages.',
    'Bientôt : quand il n’y a rien à venir, la page le dit.',
    'La fenêtre « ce qui change » a de vraies marges, et se lit jusqu’au bout avec haut et bas de la télécommande.',
  ]),
  VjodRelease('5.98', [
    'Accueil sur le web, Mac et Windows : plus de grand vide noir entre « Ce soir » et la première rangée.',
    'Accueil sur le web : dès la deuxième ouverture, tes rangées arrivent presque toutes d’un coup, au lieu d’une par une.',
    'Accueil : les rangées que tu as sous les yeux se chargent en premier.',
  ]),
  VjodRelease('5.97', [
    'Films et Séries ont leurs étagères : les films s’accrochent sous une rampe de lumière, les séries se posent sur une planche, et la lumière suit ton choix.',
    'Films et Séries : trois filtres en vue, « Tout », « Sur le serveur » et « IPTV ». Les autres sont dans « Plus ».',
    'Fiche d’un film ou d’une série : un gros bouton pour lancer, « Ma liste », et « Plus » où tout le reste est rangé par petits titres.',
    'Fiche : « Sources & langues » réunit ce qui se lit tout de suite et ce qui se demande. Choisis une version, elle se lance ; garde OK appuyé pour ses options.',
    'Explorer et Genres ont leurs propres dessins, avec le rayon du moment en grand.',
    'Un titre que tu viens de demander ne reste plus « À demander » dans Films et Séries. Si la demande échoue, VJOD le dit et propose de réessayer.',
    'Demandes : un titre demandé dit « Demandé » dès ton retour, et plus après une annulation. Quand Seerr refuse une action, VJOD le dit.',
    'Recherche : chacun a ses propres dernières recherches, et le micro dit pourquoi il s’arrête.',
    'Parcourir : « Trier et filtrer » agit aussi dans une collection d’Explorer, et une lettre rare est cherchée plus loin.',
    'Un film envoyé du téléphone pendant un jeu ne ferme plus la partie : un message le dit.',
  ]),
  VjodRelease('5.96', [
    'Joyeux Noël ! Jusqu’au 27 décembre, un accueil de fête s’ouvre une fois par jour : lance un film de Noël, sa bande-annonce, ou parcours ta liste de Noël. Retour pour le quitter.',
    'Jeux : tes parties ne se perdent plus. VJOD te prévient avant de remplacer une sauvegarde qu’il n’a pas pu reprendre, et garde celle d’avant. « Quitter sans sauvegarder » ne sauvegarde vraiment plus.',
    'Jeux : chaque profil a sa propre sauvegarde faite dans le jeu (sauf Dreamcast, GameCube et PSP, encore communes). Si un jeu a déjà deux sauvegardes sur l’appareil, VJOD demande une seule fois laquelle reprendre.',
    'Jeux : quand RomM est coupé, ta partie reste sur l’appareil et part toute seule à son retour. Un jeu qui ne démarre pas dit pourquoi, avec « Réessayer », et « Annuler » arrête vraiment un téléchargement.',
    'Jouer en ligne : la partie se rouvre toute seule quand Ma TV se tait un moment, et l’invité garde sa propre sauvegarde.',
    'Téléphone-manette : il retrouve sa place après une coupure, son joystick marche dans plus de jeux sur la box, et il peut régler « Touches de la manette ».',
    'Jeux : l’onglet s’ouvre plus vite, un jeu demandé le dit sur sa jaquette, et « Lancer le tournoi » demande confirmation dans l’Arena.',
    'Accueil : il s’ouvre plus vite et ne se recharge plus pour rien. « Continuer » se met à jour dès que tu commences un film, et Retour ramène à la page d’avant.',
    'Quand Ma TV, Seerr ou le serveur ne répond pas, VJOD le dit au lieu d’un écran vide. Dans une demande, un Sonarr ou un Radarr en panne ne cache plus les autres.',
    'Films, Séries et Bientôt défilent sans à-coups, même la flèche gardée appuyée.',
    'Mode enfant : plus aucun titre à demander dans la recherche, l’Accueil et « Ce soir ? ».',
    '« Ce soir ? » : les films de l’IPTV entrent dans les idées, avec leur heure de fin, et se lancent d’un appui. « Une soirée complète » peut finir sur l’un d’eux.',
    'Films du serveur : quitter pendant le chargement ne fait plus perdre ta place. « Arrêter » dans la notification et la minuterie de sommeil ferment vraiment le lecteur.',
    'Films du serveur : sur téléphone, le film continue écran éteint si « Lecture en arrière-plan » est activée.',
    'Envoyer un film à la télé : la langue, les sous-titres et la version choisis suivent, et le téléphone se détache tout seul quand c’est fini.',
    '« Regarder ensemble » : une pause ou un saut du groupe ne se perd plus, et VJOD le dit quand le serveur ne répond pas.',
    'Films et séries de l’IPTV : après une coupure, le film rouvre au même endroit. L’épisode suivant garde ta version, et les menus obéissent mieux à la télécommande.',
    'Chaînes Ma TV : la chaîne revient après la veille ou une panne, « −30 s » part de l’image que tu vois, et un replay coupé reprend au même endroit.',
    'Écran partagé : au doigt, un appui choisit la case qu’on entend, un second ouvre son menu. Le guide est plus léger.',
    'Sport : un match enregistré après le coup d’envoi est reconnu et peut s’arrêter depuis Sport. « Zéro spoiler » cache le score tant que VJOD ne sait pas ce qui est enregistré.',
    'Alertes : elles sonnent à la bonne heure, reviennent après un redémarrage du téléphone et ouvrent le bon écran, même VJOD fermé. Pendant un jeu, elles ne ferment plus ta partie.',
    'Voix : « mets sur TF1 », « allume M6 » ou « la chaîne numéro 21 » lancent la chaîne, et « cherche Coco » cherche sans lancer. « Ok Google, mets Coco sur VJOD » marche aussi sur téléphone.',
    'Mises à jour : plus de réinstallation en boucle ni de téléchargement figé. Si Android refuse, VJOD dit pourquoi.',
    'Profils : chaque profil a son propre droit de regarder Ma TV dès qu’on en change, et Ma TV revient plus vite après une panne.',
  ]),
  VjodRelease('5.95', [
    '« Ce soir ? » : choisis une durée précise ou l’heure où tu te couches. VJOD ne propose que ce qui tient dans ce temps, et dit à quelle heure ça finit.',
    '« Ce soir ? » : « Une soirée complète » enchaîne le prochain épisode de ta série et un film, ou deux films, sans dépasser ton temps.',
    'Séries : « Prêt pour la saison… ? ». Avant le retour d’une série que tu suis, sa fiche propose un résumé en images de trois minutes au plus, seulement avec les épisodes que tu as vus.',
    'GameCube sur téléphone : à l’horizontale, la croix et le stick C tiennent dans l’écran et ne touchent plus les autres boutons.',
    'BD : les fichiers .cbr aux noms accentués s’ouvrent, au lieu de fermer VJOD sur Android.',
    'VJOD est plus solide : mises à jour, liens, diffusion vers un autre appareil, livres et version web.',
  ]),
  VjodRelease('5.93', [
    'Jouer en ligne sur PlayStation (Tekken…) : la partie ne se fige plus au bout de quelques secondes, et l’ami qui rejoint n’est plus déconnecté. Mettez tous VJOD à jour.',
  ]),
  VjodRelease('5.91', [
    'Plus rien à signaler toi-même : quand une chaîne, un film ou un épisode se coupe, se bloque, met trop longtemps à démarrer ou ne se lance pas, VJOD le note tout seul, avec le titre, la minute et l’appareil, pour qu’on puisse réparer.',
    'Pareil quand des sous-titres demandés sont introuvables.',
    'Tu préfères ne rien envoyer ? Coupe « Signaler les soucis tout seul » dans les réglages de diagnostic.',
  ]),
  VjodRelease('5.89', [
    'VJOD Arena, dans Jeux : des tournois entre potes sur les jeux rétro. Choisis un jeu, inscris tout le monde, et le tableau se dessine sur la télé.',
    'Deux formules : élimination directe (2 à 16 joueurs), ou tout le monde se rencontre (3 à 8 joueurs).',
    'Un match se joue à deux sur le même appareil, ou en ligne chacun chez soi. À la fin, VJOD demande qui a gagné ; une erreur se corrige.',
    'Tes sauvegardes ne bougent pas : un match part toujours de zéro.',
    'Jouer en ligne : l’image est bien plus fluide quand le Wi-Fi a des à-coups, surtout chez celui qui rejoint avec le code, et les boutons répondent plus vite. Mettez tous VJOD à jour.',
    'La chaîne Arena : regarde en images le match des autres, depuis Jeux ou Direct, sur télé, téléphone ou ordinateur.',
    'Pop commente les matchs, à voix haute sur la télé (se coupe dans les options du tournoi), et le palmarès garde les couronnes de chacun.',
  ]),
  VjodRelease('5.87', [
    '« Continuer sur la télé » : dans le lecteur du téléphone (bouton Plus), le film ou l’épisode reprend sur la télé, à la même seconde. VJOD doit y être ouvert avec ton compte.',
    'Si une chaîne passait sur la télé, elle se ferme pour laisser la place au film envoyé.',
    'Ma TV en panne : un bandeau « Ma TV fait une petite pause » le dit, et les chaînes reviennent toutes seules dès qu’elle répond.',
  ]),
  VjodRelease('5.85', [
    '« Ok Google, mets TF1 » : les chaînes se lancent à la voix, par leur nom ou leur numéro (« la 6 », « la chaîne 15 »).',
    '« Ok Google, joue à Sonic » : les jeux aussi, et la partie reprend là où tu l’avais laissée. Précise la console s’il y en a plusieurs : « Tetris sur Game Boy ».',
    'Au micro de la recherche, sur la télé comme sur le téléphone, les mêmes phrases marchent. Quand VJOD hésite, il montre la liste.',
  ]),
  VjodRelease('5.83', [
    'Ma TV, sur la version web (ordinateur) : un bouton « Télécharger » sur un film l’enregistre sur l’ordinateur pour le regarder hors ligne. Selon le format, il se télécharge tout de suite ou s’ouvre dans un onglet pour que tu l’enregistres.',
  ]),
  VjodRelease('5.82', [
    'Le téléphone en 2e écran : dans le lecteur, « Téléphone en 2e écran » montre un QR code. Scanne-le et ton téléphone suit la télé, sans rien installer.',
    'Films et séries : qui joue, avec photo et rôle, et les invités de l’épisode en premier.',
    'Films et séries : l’album de la bande originale et ses titres, avec un extrait de 30 secondes à écouter sur le téléphone.',
    'Matchs en direct : score, buts, corners, cartons ou score par période. « Zéro spoiler » cache tout quand tu n’es pas au direct ou que tu enregistres le match.',
  ]),
  VjodRelease('5.81', [
    'Sport : « Rattraper le match » quand tu arrives en retard. Le match repart du coup d’envoi en ×1,5 (ou ×2), saute la mi-temps et te ramène au direct.',
    'Lecteur : après une pause, « Rattraper le match » repart de là où tu t’étais arrêté.',
    'Zéro spoiler : le score d’un match que tu enregistres reste caché partout (Sport, Accueil, lecteur) tant que tu ne l’as pas vu.',
    'Zéro spoiler : « Voir le score » sur la fiche du match le montre quand même, et le réglage se coupe dans « Mes sports et réglages ».',
    'Lecteur : en différé ou en pause, le score et les buts du direct ne s’affichent plus.',
  ]),
  VjodRelease('5.79', [
    'Jeux : quand tu mets la télé en veille ou que tu quittes VJOD, le jeu et sa musique se mettent en pause. La partie reprend au retour.',
    'Manette : elle pilote maintenant tout VJOD (croix ou stick pour se déplacer, A pour valider, B pour revenir). Réglable dans Paramètres, « Navigation à la manette ».',
  ]),
  VjodRelease('5.76', [
    'Films et séries de l’IPTV : le menu Sous-titres propose français, russe et anglais même quand le fichier n’en a pas. Ma TV les cherche et les télécharge au moment où tu les demandes.',
    'Sous-titres mal calés : « Essayer un autre sous-titre », ou décale-les par demi-seconde. Dans une série, ta langue est gardée pour l’épisode suivant.',
  ]),
  VjodRelease('5.75', [
    'Enregistrements : les pubs se sautent toutes seules. « Revoir » (▲ sur la télécommande) y revient si besoin.',
    'Enregistrements : quand Ma TV hésite, elle ne saute rien et propose « Passer la pub ».',
    'Enregistrements : la liste dit combien de pubs ont été repérées, et « Sauter les pubs tout seul » se coupe là.',
  ]),
  VjodRelease('5.74', [
    'PC de jeu : plusieurs PC d’amis, un bouton par PC, plus « Ajouter un PC ». Tu choisis quels profils voient chaque PC.',
    'PC de jeu : VJOD ne garde plus aucun mot de passe Sunshine ni accès à une Freebox ; ceux déjà rangés sont effacés tout seuls.',
    'PC de jeu : les jeux se notent à la main, un par ligne, ou « Playnite plein écran » pour toute la bibliothèque.',
    'PC de jeu : l’allumage du PC par la Freebox est retiré, c’est ton ami qui allume son PC.',
  ]),
  VjodRelease('5.73', [
    'Fiche : un point de couleur dit d’où vient le titre : vert « Sur le serveur », violet « Merci l’IPTV », rouge « À demander ».',
    'Le badge « IPTV » des affiches passe en violet.',
    'Recherche : une seule affiche par titre de l’IPTV, dans ta langue, et elle ouvre toujours la fiche (plus l’ancienne page des saisons).',
    '« Le mois à la maison » et « Ton année » : un film ne compte plus au-delà de sa durée.',
  ]),
  VjodRelease('5.72', [
    'Ma TV : « Regarder » lance vraiment ta langue, même quand ton compte est réglé sur « auto » (c’est alors la langue de l’appareil).',
    'Ma TV : les titres d’épisodes sont propres (« EN| Law & Order - S25E01 - Titre » devient « Titre »).',
    'Mises à jour : c’est le numéro de version qui décide, une version plus récente est toujours proposée même après une réinstallation à la main.',
    'Mises à jour : si la version d’essai ne peut pas être lue, VJOD dit « Impossible de vérifier » au lieu de « à jour ».',
  ]),
  VjodRelease('5.71', [
    'Ma TV : « Regarder » lance directement ta langue (celle de ton compte quand rien n’est réglé dans Ma TV). Les autres langues restent dans « Choisir le fichier » et le bouton « Version » du lecteur.',
    '« Ton année VJOD » : s’ouvre de nouveau pour un administrateur avec un Jellyfin récent.',
  ]),
  VjodRelease('5.70', [
    'Films du serveur : si un film ne démarre pas au bout de 20 secondes (ou reste bloqué 20 secondes), VJOD le relance tout seul par Ma TV, en français, à la qualité de l’écran et à la même minute.',
    'Petites box : en marche allégée, plus de bande-annonce dans le bandeau et des effets plus calmes.',
    'Petites box : une box qui saccade sur l’Accueil s’allège toute seule et le retient (Réglages › Général › Performance pour revenir en arrière).',
    'Multivue de Ma TV : s’essaie aussi sur une box allégée, et se retire d’elle-même si la box n’arrive pas à suivre.',
    'À propos › Fluidité : montre aussi les alertes de mémoire basse de l’appareil.',
  ]),
  VjodRelease('5.69', [
    'Ma TV : le lecteur des films et séries a l’allure et les boutons du lecteur du serveur : vitesse, minuterie de sommeil, cadrage de l’image et infos.',
    'Ma TV : le bouton « Version » du lecteur change de langue, de qualité ou de fichier, et reprend au même endroit.',
    'Ma TV : si une version ne marche pas, le lecteur passe tout seul à une autre (même langue d’abord).',
    'Ma TV : une série s’ouvre toujours sur sa fiche, plus jamais sur l’ancienne page des saisons.',
  ]),
  VjodRelease('5.68', [
    'L’heure s’affiche en grand dans la barre du haut (télé, Fold et téléphone).',
    '« Ton année VJOD » : le récap animé de ton année (heures, séries, films, mois), dans À propos (pour l’instant sur un seul profil d’essai).',
    'Ma TV : un film ou une série s’ouvre sur la même fiche que les titres du serveur, avec les saisons et les épisodes.',
    'Jeux en ligne plus fluides : le délai s’adapte à la vitesse de la liaison. L’adresse de l’appareil s’affiche sous le QR code des manettes téléphones.',
    'Version web : un vieil ordinateur qui décode mal la 4K ou le HEVC reçoit une vidéo adaptée au lieu de ramer.',
  ]),
  VjodRelease('5.67', [
    'Sur une télé : quand le lecteur Android plante deux fois, la télé reste sur l’autre lecteur jusqu’à la prochaine version (avant, il replantait tous les 3 jours).',
    'Sur une télé : l’autre lecteur garde moins de film en réserve, pour que VJOD ne soit plus fermé faute de mémoire.',
    'Un rapport de plantage du lecteur dit maintenant quel décodeur tournait et si l’image était déjà là.',
  ]),
  VjodRelease('5.66', [
    'Jeux : jouer en ligne jusqu’à 4 joueurs, chacun chez soi ou à plusieurs sur le même appareil avec des manettes. Un ami peut arriver ou partir en pleine partie.',
    'Jeux : les téléphones deviennent des manettes. Menu pause › « Manettes téléphones », on scanne le QR code et on joue (jusqu’à 4 joueurs, aussi en ligne).',
    'Jeux : le bouton « Jouer à deux en ligne » devient « Jouer en ligne ».',
    '« Ok Google, mets Coco » : lancer un film ou une série à la voix.',
  ]),
  VjodRelease('5.65', [
    'Jeux : la loupe trouve maintenant aussi les jeux RomM quand le serveur n’a pas de jeux (avant, « spyro » ne trouvait rien).',
  ]),
  VjodRelease('5.64', [
    'Jeux à la télécommande : « Haut » depuis une jaquette mène au bouton « Tout voir » de sa rangée.',
    'Petites box : les jeux tournent plus légers (images sautées quand la box est en retard, réglages allégés pour N64, DS, PSP et Dreamcast).',
    'Petites box : tous les jeux passent par le moteur de VJOD, plus par le lecteur web qui plantait.',
    'Jeux : chaque console est notée « Jouable », « Limite » ou « Trop lourd » sur ton appareil, d’après une minute de vrai jeu.',
    'Jeux : un jeu PS2 rangé par erreur avec la PS1 est signalé clairement au lieu de ne pas se lancer.',
    'Jeux : sur une console trop lourde pour l’appareil, un bouton « Jouer depuis le PC » lance le même jeu sur le PC du pote (juan et ava88).',
    'Jeux : image lissée pour les consoles 3D (PS1, N64, PSP, Dreamcast, GameCube) et PS1 sans trame granuleuse.',
    'PC de jeu : le message à envoyer au pote contient aussi la ligne du détecteur sur place.',
  ]),
  VjodRelease('5.63', [
    'Jeux : une loupe en haut de l’écran, comme sur Direct, pour chercher un jeu dans toutes les consoles d’un coup (RomM, serveur et appareil). Le nom de la console s’affiche sous chaque jaquette.',
  ]),
  VjodRelease('5.62', [
    'Version web : les jeux RomM se lancent dans le navigateur (avant, ils ne marchaient que dans l’appli). Ils passent par Ma TV, et la partie est gardée dans RomM.',
    'Jeux : quand RomM ne répond pas par Ma TV (jeton pas encore collé dans Ménage), VJOD réessaie au bout d’une minute au lieu d’attendre qu’on relance l’appli.',
  ]),
  VjodRelease('5.61', [
    'PC de jeu : VJOD sait si ton pote est devant son PC (jeu ouvert, clavier ou souris touchés il y a moins de 5 minutes) et te prévient avant de te connecter, sans t’empêcher de jouer. Une ligne « Sur place » le dit aussi sur l’écran du PC de jeu (il faut Ma TV 3.129).',
    'PC de jeu : nouveau bouton « Détecteur sur place » : une seule ligne à coller dans PowerShell sur le PC du pote, rien à installer, et une autre pour l’enlever.',
  ]),
  VjodRelease('5.60', [
    'PC de jeu : des boutons « Installer Moonlight » et « Installer Tailscale » ouvrent directement le magasin de l’appareil (téléphone, Fold ou TV) et se cochent tout seuls une fois l’appli installée.',
    'PC de jeu : « Copier le message pour le pote » prépare un message avec les liens de Sunshine et Tailscale à installer sur son PC.',
  ]),
  VjodRelease('5.59', [
    'Demander un jeu : plus besoin de choisir la console avant de chercher. « Toutes les consoles » est choisi d’office, chaque affiche dit sur quelle console on trouve le jeu, et VJOD demande laquelle seulement si le jeu existe sur plusieurs.',
  ]),
  VjodRelease('5.58', [
    'Jeux : « Jouer à deux en ligne » n’est plus proposé sur les jeux qui se jouent seul (d’après la base de jeux du serveur ou RomM). Quand on ne sait pas, le bouton reste.',
  ]),
  VjodRelease('5.57', [
    'Jeux : jouer à deux en ligne sans Tailscale ni rien à installer. La partie passe par le serveur (il faut Ma TV 3.127).',
    'Jeux : nouvelle carte « Jouer à deux en ligne » en tête de Jeux, pour rejoindre la partie d’un ami en un appui (ou avec son code à 4 chiffres).',
    'Jeux : le bouton « Jouer à deux en ligne » reste sur la fiche même quand Dolphin, PPSSPP ou un autre émulateur joue d’habitude le jeu ; la partie à deux se joue alors dans VJOD.',
    'Jeux : la carte « PC de ton pote » est visible tout de suite pour juan et ava88 (et pour eux seuls), aussi sur la page RomM. Celui qui la règle le fait pour les deux.',
    'Jeux : RomM se branche tout seul par Ma TV, sans identifiant ni mot de passe à taper.',
  ]),
  VjodRelease('5.56', [
    'Demandes de jeux (SeerrNG) et de sport (Sportarr) : plus rien à remplir. VJOD passe par Ma TV, qui connaît les clés ; elles ne sont jamais envoyées aux appareils (il faut Ma TV 3.126).',
  ]),
  VjodRelease('5.55', [
    'Accueil : la rangée « Reprendre » s’appelle simplement « Reprendre », même quand elle ne contient que des films IPTV et du replay (le titre du serveur en cours est dans la Une).',
    'Nouvel épisode : l’alerte arrive aussi quand VJOD est fermé (le téléphone vérifie tout seul environ toutes les 30 minutes).',
    'Rappel du 10 : Pop revient à chaque ouverture de VJOD (téléphone et TV) tant qu’on n’a pas appuyé sur « C’est fait » ; « Plus tard » le remet à la prochaine fois. Sur le téléphone, l’alerte reste affichée jusque-là.',
    'Rappel du 10 : nouvelle bannière animée de Pop (« Le 13, le serveur passe à la caisse »).',
    'Direct : l’image du programme pendant le zapping disparaît dès que la chaîne joue (4 s au plus).',
    'Direct : le menu Plus ne disparaît plus aussitôt ouvert sur le téléphone (il ne tenait pas en largeur) ni sur la TV.',
    'Lecture en arrière-plan, comme YouTube : Toujours, Avec écouteurs ou Jamais (Réglages › Lecture). Les films et séries du serveur continuent aussi appli réduite ou écran éteint, plus seulement le direct. La petite fenêtre reste proposée en quittant l’appli, et la lecture se met en pause quand on débranche les écouteurs.',
    'Jeux : quand une demande échoue, le message dit d’où vient la panne (SeerrNG arrêté, ou l’erreur exacte).',
  ]),
  VjodRelease('5.54', [
    'Sport : l’alerte « C’est parti » des équipes, ligues et joueurs que tu suis sonne au coup d’envoi même quand VJOD est fermé (VJOD la programme sur le téléphone dès qu’il voit le match du jour).',
    'Nouvel épisode : chacun est prévenu quand un épisode sort d’une série qu’il suit (ses favoris ♥ et les séries qu’il regarde), sur son propre compte.',
    'Le 10 de chaque mois, un petit rappel rigolo avec Pop pour la participation au serveur, payé le 13 : en image sur le téléphone, en grand sur la TV. Pas pour les administrateurs.',
    'Minuterie de sommeil : dans le direct (menu Plus) et dans les films et séries (bouton lune) : arrêt dans 30 min, 1 h, 1 h 30 ou à la fin de l’épisode.',
    'TV : l’écran suit la cadence de la vidéo (50 Hz pour les chaînes françaises, 24 Hz pour les films) au lieu de rester en 60 Hz. Se change dans Réglages › Lecture.',
    'Direct : la dernière chaîne regardée est en tête d’« En ce moment », déjà sélectionnée : OK la relance.',
    'Les titres sans image (comme les combats MMA dans « Reprendre ») ont une vraie carte VJOD avec leur nom, au lieu d’un carré vide.',
    'Serveur en maintenance : un bandeau « Le serveur fait une petite pause » reste affiché tant qu’il ne répond pas, au lieu d’écrans vides, et part tout seul à son retour.',
    'Pause du direct : jusqu’à 1 h 30 en arrière au lieu de 30 min (Ma TV 3.123), de quoi mettre un match entier en pause.',
    'Administrateurs : une alerte sur le téléphone quand un service du serveur (Jellyfin, Sonarr, qBittorrent…) reste arrêté (Ma TV 3.123).',
    '« Précédemment » : en reprenant une série laissée depuis plus de trois semaines, le résumé de l’épisode d’avant s’affiche quelques secondes.',
    'Direct : le guide s’ouvre par-dessus l’image, la chaîne continue derrière.',
    'Direct : le menu « Plus » du lecteur prend le style du bandeau (titre en grand, mêmes boutons).',
    'Zapping : en changeant de chaîne, l’image du programme et le logo de la nouvelle chaîne s’affichent au lieu d’un écran noir, le temps que l’image arrive.',
    'Accueil plus rapide quand on y revient : les fiches des titres à demander sont gardées 30 min au lieu de 10, VJOD ne les redemande plus au serveur à chaque passage.',
    'Regarder ici : quand tu regardes un film ou une série sur la TV, ton téléphone propose « Regarder ici » : un appui met la TV en pause et reprend sur le téléphone.',
    'Widget « Ce soir sur VJOD » pour l’écran d’accueil du téléphone : la proposition de la Une, un appui ouvre VJOD (appui long sur l’écran d’accueil › Widgets › VJOD).',
  ]),
  VjodRelease('5.53', [
    'Genres : tous en français et sans doublon. « Comedy » et « Comédie » ne font plus qu’un, et ouvrir le genre montre les titres des deux.',
    'Accueil : les rangées de nouveautés s’appellent « Nouveau dans Films », « Nouveau dans Séries »… au lieu de « Séries, ajouts récents ».',
    'Sport : l’alerte « C’est parti » ouvre directement la chaîne du match.',
  ]),
  VjodRelease('5.52', [
    'Accueil : VJOD ne cherche plus la rangée Replay au démarrage (elle a son onglet), et la ligne « Rangée Replay » d’À propos disparaît.',
  ]),
  VjodRelease('5.51', [
    'Jeux : sous tes consoles, des rangées « À demander » avec les jeux populaires que tu n’as pas, comme le filtre À demander des Films. Un appui ouvre la fiche, « Demander » le fait arriver dans RomM.',
    'Jeux : avec Ma TV 3.122, quand un jeu demandé arrive dans un pack, seul ce jeu est téléchargé.',
  ]),
  VjodRelease('5.50', [
    'Jeux : VJOD installe lui-même l’émulateur utile (Dolphin, PPSSPP, melonDS, Flycast) depuis son site officiel : un seul appui sur « Installer ».',
    'Réglages : un seul écran « Jeux » (émulateurs, place sur l’appareil, dossier de tes jeux) au lieu de trois.',
    'Jeux : le choix du moteur et le rendu matériel disparaissent de la fiche ; VJOD choisit seul (à réactiver dans Réglages › Jeux › Avancé).',
    'Jeux : pastille « PRÊT » sur les jaquettes des jeux déjà sur l’appareil.',
    'Accueil : tes parties de la semaine rejoignent la rangée « Continuer », avec les films et séries.',
    'Manette : Start sur l’Accueil reprend ta dernière partie.',
  ]),
  VjodRelease('5.49', [
    'Jeux : VJOD choisit seul le plus fluide selon l’appareil. Sur un téléphone puissant, la DS et la PSP restent dans VJOD (sans changer d’appli) ; la GameCube et la Dreamcast vont à l’émulateur installé.',
    'Jeux : un jeu déjà sur l’appareil part aussitôt, sans écran d’attente. Le bouton affiche « Jouer avec Dolphin · prêt ».',
    'Jeux : en Wi-Fi, le jeu se prépare pendant que tu lis sa fiche, et tes derniers jeux se préparent à l’ouverture de Jeux.',
    'Jeux : réglages automatiques selon l’appareil (image plus fine sur un appareil puissant, résolution d’origine sur une box ou une petite télé).',
    'Jeux : quand un émulateur gratuit ferait nettement mieux, VJOD propose une seule fois de l’installer (« Non merci » joue tout de suite dans VJOD).',
  ]),
  VjodRelease('5.48', [
    'Jeux : tes émulateurs installés sont utilisés tout seuls. GameCube s’ouvre dans Dolphin, PSP dans PPSSPP, DS dans melonDS, Dreamcast dans Flycast : meilleures performances, sans passer par leur menu.',
    'Jeux : le bouton devient « Jouer avec Dolphin » (ou l’émulateur utilisé). Les petites consoles restent dans VJOD.',
    'Jeux : un jeu ouvert dans un émulateur reste sur l’appareil, la partie suivante démarre tout de suite. Les plus anciens partent d’eux-mêmes au-delà de 20 Go (réglable).',
    'Réglages › Émulateurs : choisir par console (automatique, toujours VJOD, toujours l’émulateur), installer l’émulateur depuis le Play Store, voir et libérer la place prise.',
  ]),
  VjodRelease('5.47', [
    'Jeux : la Dreamcast arrive (émulateur Flycast, téléchargé au premier lancement, sur Android et ordinateur). Tes 40 jeux Dreamcast se lancent enfin.',
    'Jeux : la GameCube arrive aussi (émulateur Dolphin, téléchargé au premier lancement, Android et ordinateur ; un appareil puissant comme le Fold est conseillé).',
    'Jeux : les rangées portent le vrai nom de la console (« Dreamcast » au lieu de « dc »).',
    'Jeux : toutes les consoles ont leur rangée (la PS1 manquait), et les titres ne passent plus sous l’en-tête « JEUX » en défilant.',
  ]),
  VjodRelease('5.46', [
    'Jeux : une console n’apparaît plus deux fois quand RomM et le serveur ont les mêmes jeux.',
  ]),
  VjodRelease('5.45', [
    'Jeux : les jeux s’affichent en rangées de jaquettes, une par console, comme les films et les séries (RomM compris) ; « Tout voir » ouvre la console.',
    'Plus d’onglet « Bientôt » dans la barre du haut : chaque onglet a son filtre Bientôt, et le calendrier complet s’ouvre depuis Films, Séries ou Explorer.',
  ]),
  VjodRelease('5.44', [
    'Nouvel écran de lecture du direct, au style de VJOD : le programme en grand, sa progression, l’heure et la fin.',
    'Tous les boutons du bandeau se pressent, au doigt comme à la télécommande : ◀ ▶ pour choisir, OK pour valider.',
    'Bandeau : Chaînes, Guide, Depuis le début, −30 s, +30 s, Enregistrer, Favori et Plus, à portée directe.',
    'Télécommande : Retour ramène une fois à la chaîne d’avant, puis quitte comme avant.',
    'Téléphone tenu droit : l’image en haut, les gros boutons et les chaînes suivantes en dessous.',
    'Téléphone couché et ordinateur : des ronds Chaînes, Plus et Fermer en haut à droite.',
  ]),
  VjodRelease('5.43', [
    'Téléphone : les onglets du bas ne se bloquent plus après une recherche et deux Retours.',
    'Séries, « Télé et replay » : plus de magazines (C à vous, Échappées belles) ni de concerts, seulement des séries.',
    'Sport, « À revoir » : seulement des matchs avec leur image, plus les chroniques et les émissions de plateau.',
    'Recherche : un magazine ne sort plus parce qu’un invité porte le nom cherché (« Mario » ne donne plus C à vous).',
    'Fiche d’un film ou d’une série déjà sur le serveur : elle s’ouvre tout de suite, sans attendre Seerr.',
    'Téléphone : les images qui défilent ne passent plus sous l’heure et les icônes du téléphone.',
    '« Quitter VJOD ? » prend le style de VJOD.',
    'Replay : plus de « Replay · » sans date sur certaines vignettes.',
    'Direct s’ouvre plus vite : tes chaînes n’attendent plus la liste des thèmes.',
    'Séries : un appui sur un épisode le lance directement (là où tu t’étais arrêté) ; appui long ou touche Menu pour sa fiche.',
    'Sport en direct : « Regarder » ouvre la chaîne qui passe vraiment le match.',
    'Lecteur : le score du match ne reste plus affiché pendant toute la lecture, il suit le bandeau de la chaîne.',
    'TV : la barre du haut montre toutes les catégories, Jeux compris, sans « En route » coupé par la recherche.',
    'Distribution : un acteur aux rôles multiples n’apparaît plus qu’une fois.',
  ]),
  VjodRelease('5.42', [
    'Films, « Télé et replay » : plus d’émissions d’info (Les grandes gueules, LCI Live, L’heure des pros), seulement des films.',
    'Accueil : quand le film proposé change, la bande-annonce de l’ancien s’arrête ; elle s’arrête aussi avant l’écran de fin YouTube (« Abonne-toi »).',
    'La Une dit « La bonne série pour vous » quand elle propose une série.',
    'Films et Séries sur téléphone : le titre et les filtres défilent avec la liste au lieu de prendre la moitié de l’écran.',
    'Sport : la grande carte du match s’agrandit pour que ses boutons ne soient plus coupés sur le Fold fermé.',
    'En route : la liste s’affiche tout de suite, les affiches suivent ; plus de roue de chargement sans fin.',
    'Direct et Explorer s’ouvrent plus vite (chargements en parallèle, images des tuiles gardées).',
    'Recherche : les replays ne montrent que les émissions dont le nom correspond, ils ne passent plus devant les films.',
  ]),
  VjodRelease('5.41', [
    'Plus rapide : une fiche de film ou de série demandée à Seerr est gardée dix minutes, au lieu d’être redemandée par chaque rangée et chaque onglet.',
    'Direct, « En ce moment » : tes chaînes d’abord, puis les grandes chaînes complètent quand il y en a peu.',
    'Films et Séries : la phrase sous les filtres explique le filtre choisi.',
    'Télécommande : un filtre sélectionné n’est plus un bloc blanc illisible, le cadre de sélection a son liseré sombre partout.',
    'Sport : la Une et « En direct » mettent d’abord les grandes compétitions et les matchs diffusés en France (plus de basket universitaire américain en Une).',
  ]),
  VjodRelease('5.40', [
    'Films, « Télé et replay » : plus de matchs (MMA, judo de RMC Sport) rangés comme des films, seulement de vrais films et téléfilms.',
    'Séries, « Télé et replay » : les téléfilms (TF1, TMC, France 3) passent dans Films, il ne reste que des séries.',
    'Sport, « À revoir » : les matchs du replay télé y arrivent, à côté de ceux de Sportarr.',
    'Cartes télé et replay plus légères : leur image est chargée à la taille de la carte, la navigation saccade moins.',
  ]),
  VjodRelease('5.39', [
    'Films et Séries, « Télé et replay » sur téléphone : des vignettes deux par ligne, comme les affiches, au lieu de grandes cartes pleine largeur.',
    'Filtres de Films et Séries : leur largeur est bornée à l’écran, ils passent à la ligne au lieu de dépasser à droite.',
  ]),
  VjodRelease('5.38', [
    'Une seule fiche partout : un appui sur un match ou un programme à venir ouvre la même fiche (Regarder, Enregistrer, Me prévenir, Suivre l’équipe ou la compétition).',
    'Démarrage direct : ce que tu as laissé en cours ces deux derniers jours ouvre la Une, « Reprendre » en un appui.',
    'Alertes sur le téléphone : « C’est parti » quand un match suivi commence, « Enregistrement prêt » quand la seedbox a fini.',
    'TV : la touche Recherche ou micro de la télécommande ouvre la recherche et écoute tout de suite.',
    'Chaque profil a son propre Accueil rangé (rangées masquées, ordre) et ses jeux récents.',
    'Vérification avant publication : les filtres, la barre du bas et la fiche sont testés sur écran étroit (Fold fermé).',
    'Fold fermé et téléphone : les filtres de Films, Séries, Sport et Direct passent à la ligne, plus rien n’est caché hors de l’écran (Bientôt, À demander…).',
    'Barre du bas : l’onglet ouvert (Films, Séries) reste allumé, et « Plus » ne reste plus allumé après un appui.',
    'Ranger l’Accueil sur téléphone et Fold fermé : des boutons ↑ ↓ et œil, pour que le nom de chaque rangée reste lisible et que Monter soit toujours visible.',
  ]),
  VjodRelease('5.37', [
    'Ranger l’Accueil : toutes les rangées sont listées, dans l’ordre où tu les vois, même celles pas encore chargées.',
    'Ranger l’Accueil : « Monter » et « Descendre » déplacent la rangée d’un cran et la liste suit tout de suite.',
    'Ton ordre est gardé : l’heure de la journée ne déplace plus les rangées une fois que tu as rangé l’Accueil.',
    'Sport : « Mes suivis » avec un bouton « Choisir » pour suivre des équipes, des compétitions et des joueurs, en tapant un nom ou en le prenant dans la liste.',
    'Sport : les matchs de ce que tu suis passent en premier, dans la Une et sur l’Accueil.',
    'Enregistrer : bouton « Enregistrer » sur le match de la Une dans Sport, et un appui sur un programme « Juste après » dans Direct pour le programmer (ou regarder la chaîne tout de suite).',
    'Direct : bouton « Enregistrements » pour voir et gérer ce qui est programmé ou déjà enregistré. La seedbox enregistre même télé éteinte.',
    'Sport : un appui sur un match pas encore commencé propose de l’enregistrer ou de regarder la chaîne.',
    'Point rouge « Enregistrement prévu » sur les matchs et programmes déjà programmés.',
    'Accueil : rangée « Mes enregistrements » dès qu’un enregistrement est prêt à regarder.',
  ]),
  VjodRelease('5.36', [
    'Accueil : une seule rangée « Reprendre » qui mêle films, séries, chaînes et replay (fini « Continuer » à part).',
    'Accueil plus court : les huit rangées les plus utiles, puis une carte « Plus d’idées » pour voir le reste.',
    'Accueil selon l’heure : le soir la télé et le sport en direct montent, le midi le replay, le week-end le sport et les films en famille.',
    'Accueil : carte « Ranger l’Accueil » tout en bas pour masquer ou monter une rangée.',
    'Panneau d’infos au survol plus discret : une seule ligne sur la TV, rien sur le téléphone.',
    'Retour sur l’Accueil : d’abord le haut de la page, puis les onglets, et seulement ensuite « Quitter VJOD ? ».',
    'Chaque onglet garde sa position : en revenant sur Films, Explorer ou Sport, tu reprends là où tu étais.',
    'Téléphone : barre du bas Accueil, Films, Séries, Direct et « Plus » (Sport, Jeux, Explorer, Bientôt, En route).',
    'Web : la molette fait défiler la page même quand la souris est sur une image ou un titre.',
  ]),
  VjodRelease('5.35', [
    'Genres en français partout (« Aventure » au lieu de « Adventure »).',
    'Films et Séries : une seule loupe, celle du haut, qui cherche déjà films, séries, acteurs et chaînes.',
    'Jeux : « Reprendre une partie » en haut de la bibliothèque, avec les derniers jeux lancés.',
  ]),
  VjodRelease('5.34', [
    'Accueil : « En ce moment à la télé » et « Sport en direct » en grandes cartes comme dans Direct, complétées par un thème quand tu as peu de chaînes.',
    'Films et Séries : un bouton « Réessayer » si Seerr ne répond pas, et « Télé et replay » marche même sans Seerr.',
    'Sport : la Une n’écrit plus « En direct » deux fois.',
  ]),
  VjodRelease('5.33', [
    'Télécommande : dans la liste des chaînes et le guide, Bas sur la dernière chaîne revient à la première (et Haut sur la première va à la dernière).',
    'Télécommande : garder Haut ou Bas enfoncé fait défiler la liste sans s’arrêter, et s’arrête au bout au lieu de repartir du début.',
    'Télécommande : CH+ et CH− avancent d’une page dans la liste des chaînes et dans le guide, comme Avance et Retour rapide.',
    'Guide : quand tu as avancé dans les heures, Retour ramène d’abord à maintenant ; un second Retour ferme le guide.',
    'Sport : l’onglet prend le style de Films, avec le grand titre, les filtres (Tout, En direct, Bientôt, À revoir, Mes suivis) et les affiches.',
    'Sport : « En direct et aujourd’hui » montre les matchs du jour avec le score ; un appui lance la chaîne qui les passe, ou te prévient au coup d’envoi.',
    'Sport : « À revoir » montre les matchs récupérés par Sportarr, prêts à regarder, et « À venir » les prochains événements de tes compétitions.',
    'Sport : la loupe cherche une compétition à demander ; sa fiche s’ouvre au style VJOD.',
    'Sport et Direct : chacun sa place. Les matchs sont dans l’onglet Sport, qui apparaît même sans Sportarr ; Direct garde les chaînes (dont celles de sport).',
    'Direct : la TV et le Replay réunis dans un seul onglet, au style de Films. En ce moment, Juste après, Rattraper, et les chaînes rangées par thème (Favoris, Généraliste, Info, Sport…). Le guide, la liste des chaînes et tout le replay sont à un appui.',
    'Accueil : « En ce moment à la télé » montre ce qui passe sur tes chaînes favorites et récentes ; un appui lance la chaîne.',
    'Accueil : « Sport en direct » apparaît seulement quand une équipe que tu suis est en train de jouer.',
    'Films et Séries : mêmes filtres pour les deux, avec « Télé et replay » (ce qui passe en ce moment, juste après, et le replay : les films dans Films, les épisodes dans Séries) et « Bientôt » (les prochaines sorties).',
    'Explorer : les tuiles des ambiances et des thèmes ont une image derrière leur nom, comme les plateformes ont leur logo.',
    'Sport : une grande Une en haut (le match de ton équipe d’abord), et « Mes équipes » pour suivre une équipe en un clic.',
    'Jeux : même en-tête que Films et Séries (grand titre), et les consoles ont leur titre de rangée.',
    'Bientôt : le calendrier accueille aussi le sport. Les prochains événements suivis par Sportarr y ont leur date, avec un filtre « Sport ».',
    'Harmonisation : En route prend le grand titre de VJOD, la Une du Replay aussi, avec les mêmes boutons que Films.',
    'Harmonisation : « À demander » partout (Bientôt et fiches), et plus d’espace en trop dans « Séries, ajouts récents ».',
  ]),
  VjodRelease('5.32', [
    'Sport : un onglet « Sport » pour demander une compétition (Ligue 1, UFC, F1…) comme on demande un film. Le serveur (Sportarr) récupère ensuite chacun de ses événements tout seul.',
    'Sport : la rangée « À venir » montre les prochains matchs et événements des compétitions suivies, avec leur date et s’ils sont déjà disponibles.',
    'Sport : se relie dans Réglages › Intégrations › Sport ; l’adresse est déjà remplie.',
    'Barre du haut : quand elle compte beaucoup d’onglets (Jeux, Sport…), la recherche devient une loupe pour que tous restent visibles sur la TV et le Fold.',
  ]),
  VjodRelease('5.31', [
    'Jeux : un onglet « Jeux » rejoint Films, Séries, TV et Replay en haut de l’écran dès que RomM ou les demandes de jeux sont branchés. Sur un téléphone, il est dans le menu de ton avatar.',
  ]),
  VjodRelease('5.30', [
    'Jeux : RomM se règle aussi depuis Réglages › Intégrations › Bibliothèque de jeux, sans avoir besoin d’ouvrir la bibliothèque Jeux d’abord.',
    'Jeux : les adresses de RomM et de SeerrNG sont déjà remplies, d’après ton serveur Jellyfin. Il ne reste qu’à taper l’identifiant ou la clé.',
    'Jeux : la bibliothèque « Jeux » apparaît dès que les demandes de jeux sont branchées, même quand aucun jeu n’est encore arrivé.',
    'Jeux : avec un compte RomM partagé, chaque personne garde ses propres parties à son nom.',
    'Mise à jour : la fenêtre « VJOD est disponible » garde toujours ses boutons à l’écran, même avec une longue liste de nouveautés (le Fold ouvert la coupait).',
  ]),
  VjodRelease('5.29', [
    'Jeux : on peut demander un jeu comme on demande un film. Relie ton serveur SeerrNG (Réglages › Intégrations › Demandes de jeux), choisis la console, puis parcours « Demander un jeu » : grand fond, jeux populaires en affiches, recherche par nom.',
    'Jeux : la fiche d’un jeu (captures, résumé) a le même bouton « Demander » que les films. Le serveur récupère le jeu et il apparaît tout seul dans la bibliothèque Jeux.',
    'Jeux : la rangée « Demandes » montre où en est chaque jeu avec les mêmes pastilles que les films (Demandé, En route avec le pourcentage, Prêt). Une demande en attente se retire, un téléchargement en cours s’arrête.',
    'Jeux : RomM devient une source de jeux. Bouton « RomM » en haut de la bibliothèque Jeux : adresse, identifiant et mot de passe une seule fois, puis la carte « RomM » montre tes consoles et tes jeux avec leurs jaquettes. Ils se lancent dans le lecteur intégré, et ta partie est gardée dans RomM pour la reprendre sur un autre appareil.',
    'Jeux : jouer à deux en ligne, chacun chez soi. Sur la fiche d’un jeu, « Jouer à deux en ligne » : l’un crée la partie, l’autre la rejoint avec son code. NES, Super Nintendo, Mega Drive, PS1, N64, PC Engine, arcade et Atari 2600/7800.',
    'Jeux : les jeux en plusieurs fichiers (CD avec .cue, jeux sur plusieurs disques) se lancent correctement, et le changement de disque marche. L’archive est ouverte sans figer l’écran, puis effacée du cache pour ne pas prendre deux fois la place.',
    'PC de jeu : si le PC de l’ami est éteint, un bouton « Allumer le PC » le réveille à distance par sa Freebox (à associer une seule fois depuis chez lui).',
  ]),
  VjodRelease('5.28', [
    'Jeux du serveur : un administrateur règle tout depuis VJOD (bouton ⚙ de la bibliothèque Jeux, ou Administration › Jeux du serveur). On choisit le dossier des jeux, VJOD montre les consoles trouvées, puis crée la médiathèque, la coche dans Moonbase et lance l’analyse, sans passer par Jellyfin ni le redémarrer.',
    'Jeux du serveur : un interrupteur par médiathèque pour dire si c’est une bibliothèque de jeux, et un bouton pour relancer son analyse.',
  ]),
  VjodRelease('5.27', [
    'Jeux : les jeux rangés sur l’appareil (box, téléphone, clé USB) se mêlent à ceux du serveur dans une seule bibliothèque, avec un badge « Serveur » ou « Appareil » et un filtre Tous · Serveur · Appareil.',
    'Jeux : nouveau réglage « Jeux sur l’appareil » (Réglages › Lecture) pour choisir le dossier de jeux, donner l’accès aux fichiers et rechercher de nouveaux jeux. Sur les box sans cet accès, VJOD propose son propre dossier, lisible sans autorisation.',
    'Jeux : sous « Tous », un jeu présent à la fois sur le serveur et sur l’appareil ne compte plus deux fois.',
    'Accueil : une tuile « Jeux » apparaît dans « Mes médias » quand l’appareil a des jeux.',
    'Jeux : sur une petite box, les gros jeux du serveur (300 Mo et plus) affichent « Mieux sur l’appareil » : copiés dans le dossier Jeux, ils démarrent bien plus vite.',
    'Jeux : nouveau « PC de jeu » (dans Explorer et en tête de la bibliothèque Jeux) pour jouer aux jeux du PC d’un ami avec Moonlight, en voyant s’il est libre.',
    'Jeux : le lecteur de jeux et la fiche d’un jeu sont maintenant en français.',
    'Jeux du serveur : ils se lancent comme un film. Le fichier est chargé pour la partie puis effacé quand tu quittes, et ta partie reste sur le serveur pour reprendre plus tard.',
  ]),
  VjodRelease('5.26', [
    'IPTV : les films et les chaînes restent sur ExoPlayer (plus fluide) quand le serveur met du temps à trouver une source. mpv ne prend le relais que si ExoPlayer ne sait vraiment pas lire, et après un plantage, ExoPlayer est réessayé au bout de 3 jours ou à la mise à jour suivante.',
    'Films IPTV : la liste « Choisir le fichier » indique les langues de chaque fichier (VF, VF + VO, VO anglaise…), pour savoir avant de lancer où l’on pourra changer de langue.',
    'IPTV : si la 4K saccade plusieurs fois sur un appareil (box branchée sur une télé 4K), VJOD s’en souvient et passe seul en 1080p en « Auto ». Le réglage Qualité l’indique ; choisir 4K annule, sinon ça s’efface au bout de 30 jours.',
  ]),
  VjodRelease('5.25', [
    'IPTV : un film lancé tout de suite depuis sa fiche n’est plus gêné par la mesure de la qualité des sources. Ma TV la mettait en route au même moment et prenait les mêmes comptes du fournisseur, d’où des démarrages ratés et des saccades depuis la 5.24. La mesure se fait maintenant une source après l’autre et s’arrête dès que tu appuies sur Lecture.',
    'IPTV : quand un film bloque et que VJOD passe à une qualité plus légère, il garde la même version du film (même langue) au lieu de prendre la première de la liste.',
  ]),
  VjodRelease('5.24', [
    'Fiche d’un film : elle s’ouvre tout de suite au lieu d’attendre que Ma TV ait mesuré la vraie qualité des sources (jusqu’à une trentaine de secondes la première fois). Les sources s’affichent aussitôt et leur qualité se précise ensuite toute seule.',
  ]),
  VjodRelease('5.23', [
    'IPTV : un film qui reste bloqué en chargement sur une petite box (souvent un format trop lourd comme l’AV1) passe tout seul à une qualité plus légère pour démarrer quand même. S’il ne reste aucune version plus légère, un message clair remplace le chargement sans fin au lieu de tourner dix minutes dans le vide.',
  ]),
  VjodRelease('5.22', [
    'TV en direct, soirs de match : une source qui a saccadé est mise de côté 10 minutes seulement, puis peut être réessayée. Quand toutes ont saccadé, VJOD réessaie la plus ancienne au lieu d’afficher « aucune autre source à essayer ».',
    'TV en direct : après des saccades, VJOD ne descend plus en 720p pour toute la soirée. C’est souvent le serveur qui sature, pas ta connexion : la qualité remonte toute seule au bout de 15 minutes.',
  ]),
  VjodRelease('5.21', [
    'Mes demandes : le pourcentage de téléchargement est le même sur la pastille et sur la fiche. Une release encore retenue (en attente d’être lancée) ne fausse plus le calcul.',
  ]),
  VjodRelease('5.20', [
    '« En route » : quand un téléchargement doit se terminer après-demain, VJOD affiche la vraie date de fin (« fin le 26/11 vers 08:10 ») au lieu de dire « demain ».',
    'La notification « Prêt à regarder » s’affiche de nouveau, avec le bon titre : elle ne retrouvait plus le nom du film ou de la série et restait muette.',
    'Édition des métadonnées (admin) : les noms séparés par « ; » n’enregistrent plus d’espace en trop.',
    'Quelques traductions corrigées dans la partie admin (journaux et activité : « il y a 3 j » ; « Sessions » et « Actions »).',
  ]),
  VjodRelease('5.19', [
    'Le mini-lecteur Cast ne plante plus quand on ouvre le choix de piste audio ou de sous-titres : la fen\u00eatre s\u2019ouvre correctement m\u00eame si le lecteur flotte au-dessus de l\u2019\u00e9cran.',
  ]),
  VjodRelease('5.18', [
    'Moins de plantages discrets : quand on quitte une page pendant qu\u2019elle charge (fiche d\u2019un auteur, musique, listes externes, genres), l\u2019appli ne se met plus \u00e0 jour dans le vide. Elle v\u00e9rifie d\u2019abord que la page est encore ouverte.',
  ]),
  VjodRelease('5.17', [
    'Une jaquette de film ou de chaîne abîmée ne fait plus planter l’appli : elle s’affiche en case vide, comme une affiche manquante. Surtout vu sur les Fire TV.',
  ]),
  VjodRelease('5.16', [
    'Version web : la taille des sous-titres choisie dans les réglages s\u2019applique aussi sur Safari, qui gardait sa propre taille. VJOD dessine lui-même les sous-titres texte (sauf en plein écran sur iPhone et iPad, où c\u2019est le lecteur du système).',
    'Épisodes : toucher un épisode dans la liste le lance directement. Avant, ça ouvrait sa page, qui ressemblait à la liste et donnait l\u2019impression qu\u2019elle se rechargeait. Un appui long ouvre le menu, avec « Détails » pour la page de l\u2019épisode.',
    'Chromecast : toucher le mini-lecteur pour ouvrir les commandes ne fait plus planter l\u2019appli.',
    'Seerr : annuler une demande arrête vraiment le téléchargement. Avant, Seerr effaçait la demande mais Radarr ou Sonarr continuaient : avec Ma TV (IPTV Checker 3.91), le téléchargement en cours est retiré et le titre aussi, sauf si quelqu\u2019un d\u2019autre le demande encore. Ce qui est déjà téléchargé reste.',
    'Seerr : annuler une demande avant que l\u2019écran Découvrir soit prêt ne fait plus planter l\u2019appli.',
    '« Marquer comme vu » : quand Jellyfin refuse, un message s\u2019affiche au lieu d\u2019un plantage.',
    'Au démarrage, VJOD dit sa version à Ma TV : la page État d\u2019IPTV Checker montre les appareils restés sur une vieille version.',
  ]),
  VjodRelease('5.15', [
    'Guide TV : il ne garde plus en mémoire les programmes de toutes les chaînes déjà parcourues (300 au plus sur une petite box, 1 500 ailleurs) et ne les recharge plus toutes à chaque changement d\u2019émission. Une chaîne lâchée recharge ses programmes quand on y revient.',
  ]),
  VjodRelease('5.14', [
    'Recherche : un film ou une série disponible en IPTV se trouve aussi dans « À demander », pour l\u2019avoir sur le serveur, sans pub et gardé.',
    'Collections (Séries Disney+, Netflix, Prime Video…) : après les titres les plus connus, la suite du catalogue se charge au fur et à mesure qu\u2019on descend, au lieu de s\u2019arrêter vers 50 titres.',
    'Petites box : l\u2019animation de chargement d\u2019un film est plus légère (logo qui tourne à plat, texte sans dégradé).',
    'Recherche plus légère : avec Ma TV, les chaînes du serveur ne sont plus chargées une deuxième fois, et sur les petites box la liste complète des chaînes n\u2019est plus recopiée sur l\u2019appareil (la recherche figeait la box SFR).',
    'IPTV : si le lecteur ExoPlayer fait planter l\u2019appli sur un appareil (le projecteur XGIMI), les chaînes et la VOD de ton fournisseur passent sur mpv pour de bon sur cet appareil. Avant, VJOD accusait par erreur le format du dernier film du serveur, et l\u2019IPTV replantait.',
  ]),
  VjodRelease('5.13', [
    'Recherche sur la box SFR : taper un nom ne fige plus l\u2019écran (« L\u2019application ne répond pas »). Les chaînes sont cherchées une fois par mot, et non plus des dizaines de fois à chaque touche.',
    'Au démarrage, VJOD ne signale plus de plantage quand le son de la box n\u2019est pas encore prêt : il attend quelques secondes avant d\u2019écouter les changements de sortie audio.',
  ]),
  VjodRelease('5.12', [
    'Replay de France 2 à 5 et d\u2019Arte : quand la vidéo de la chaîne ne se lit pas ici, VJOD ouvre l\u2019appli de la chaîne au lieu d\u2019une autre émission enregistrée par ton fournisseur (Okoo à la place de « La Fabrique du mensonge »).',
    'Replay des autres chaînes (TF1, M6…) : l\u2019émission enregistrée par ton fournisseur passe en premier ; sa VOD, souvent en retard (« Ici tout commence »), seulement si l\u2019enregistrement n\u2019est plus là.',
  ]),
  VjodRelease('5.11', [
    'Petits appareils (box SFR, Fire TV, projecteurs, navigateur) : VJOD fait beaucoup moins de travail en arrière-plan, pour des menus plus fluides.',
    'Sur ces appareils, l\u2019Accueil ne se redessine plus à chaque rangée qui arrive, mais d\u2019un seul coup toutes les secondes et demie.',
    'Sur ces appareils, la fiche n\u2019est plus préparée d\u2019avance, les pages de Seerr ne sont plus enregistrées sur l\u2019appareil et la pastille En route se met à jour toutes les 5 minutes.',
    'Réglages › Général › Performance : « Standard » garde tout sur un appareil puissant, « Réduit » allège n\u2019importe quel appareil.',
  ]),
  VjodRelease('5.10', [
    'Guide TV plus léger : la liste des chaînes ne charge plus le programme en cours de chacune (le guide le lit à part). Moins de mémoire et une ouverture plus rapide, surtout sur les petits boîtiers.',
  ]),
  VjodRelease('5.9', [
    'En route plus à jour : à l\u2019ouverture, Seerr regarde tout de suite les téléchargements et la bibliothèque (sur le compte administrateur).',
    'La pastille d\u2019En route se met à jour toutes les 45 secondes, et ne compte plus un titre déjà arrivé dans la bibliothèque.',
    'En route montre la vraie progression d\u2019un téléchargement, le temps restant (« fini dans 4 min ») et s\u2019il est bloqué, lus en direct (avec la mise à jour de l\u2019outil de la seedbox).',
  ]),
  VjodRelease('5.8', [
    'Rangées instantanées : Films, Séries, Bientôt et les titres proches s\u2019affichent tout de suite avec ce que VJOD a gardé, puis se mettent à jour en douce.',
    'Un titre qui finit de se télécharger apparaît aussitôt comme prêt à regarder, partout.',
    'Sur la télé, la fiche d\u2019une affiche qui reste sélectionnée se prépare d\u2019avance : OK l\u2019ouvre aussitôt.',
    'Contrôle parental : la liste des classifications s\u2019ouvre en une seconde au lieu de 20 à 30.',
  ]),
  VjodRelease('5.7', [
    'Menu de ton avatar → « Connecter un appareil » : tape le code Quick Connect qu\u2019affiche un autre écran (Aura sur la télé, un navigateur) pour le connecter à ton compte. Aussi sur la télé.',
  ]),
  VjodRelease('5.6', [
    '« À propos » › Fluidité des écrans : chaque écran est mesuré à part (les fiches, la recherche…), avec le temps qu\u2019il met à être prêt.',
  ]),
  VjodRelease('5.5', [
    'Demander une série : plus aucune saison n\u2019est cochée d\u2019avance. Tu choisis les saisons (ou « Toutes les saisons » exprès), sinon rien ne part, pour ne plus tout télécharger par surprise.',
  ]),
  VjodRelease('5.4', [
    'Fiche d\u2019une série → Supprimer : chaque saison se supprime de nouveau seule (« Seulement saison 2 »), sans passer par un épisode.',
  ]),
  VjodRelease('5.3', [
    'Plus fluide : revenir dans VJOD ne recharge plus tout l\u2019Accueil (seulement « Continuer » et les prochains épisodes), sauf après un quart d\u2019heure.',
    '« À propos » montre la fluidité de chaque écran sur cet appareil, pour trouver ce qui rame.',
  ]),
  VjodRelease('5.2', [
    'Les messages d\u2019erreur de la TV parlent de « Ma TV » au lieu du nom de l\u2019outil de la seedbox.',
    'Rien ne change à l\u2019usage : la liste des nouveautés n\u2019est plus affichée sur la page publique des téléchargements, seulement dans l\u2019appli.',
  ]),
  VjodRelease('5.1', [
    'Rien ne change à l\u2019usage : l\u2019adresse du serveur de la maison n\u2019est plus écrite dans le code public, la construction la donne elle-même.',
  ]),
  VjodRelease('5.0', [
    'VJOD 5.0 rassemble tout ce qui est arrivé depuis la 4.12 : la liste complète suit, version par version.',
    'Le replay des chaînes (TF1, France 2, M6, Arte…) a son onglet, avec « Mes émissions », les nouveaux épisodes et la reprise où tu t\u2019étais arrêté.',
    'Aura, le jeu de cinéma, est dans VJOD : se proposer des films entre profils de la maison, même cachetés jusqu\u2019à un jour choisi.',
    'Recherche bien plus rapide, et elle trouve aussi les chaînes et les émissions du replay.',
    'Sur une box Android, un film qui saccade ou fait planter le lecteur repart tout seul avec l\u2019autre lecteur (mpv).',
    'Sur ordinateur et dans le navigateur : volume, plein écran et commandes à la souris pour Ma TV et les films IPTV ; replay et enregistrements lisibles dans le navigateur.',
    'Sur le téléphone : la chaîne continue écran éteint ou en petite fenêtre.',
  ]),
  VjodRelease('4.51', [
    'Films et Séries : la recherche par la loupe marche de nouveau (« La recherche n\u2019a pas marché » à chaque fois).',
    'Version web : revenir sur l\u2019onglet de VJOD n\u2019est plus signalé comme un plantage sur la page Ma TV (rien ne cassait).',
  ]),
  VjodRelease('4.50', [
    'Version web : le replay et les enregistrements se lisent dans le navigateur (Ma TV les prépare dans un format qu\u2019il sait lire). Il faut Ma TV 3.73.',
    'Fiche d\u2019un titre IPTV : le bouton « Regarder » montre de nouveau son texte et son icône.',
  ]),
  VjodRelease('4.49', [
    'Films et séries IPTV sur ordinateur et dans le navigateur : les commandes apparaissent quand la souris bouge, avec un bouton volume et un bouton plein écran (ou un double-clic sur l\u2019image).',
  ]),
  VjodRelease('4.48', [
    'Recherche : taper une lettre de plus après une pause (« ali » puis « alie ») ne fait plus planter VJOD (écran gris sur la box, plantage sur le web).',
    'Les signalements de plantage indiquent l\u2019écran en tête du détail, visible sur la page Ma TV.',
  ]),
  VjodRelease('4.47', [
    'Recherche plus rapide : les résultats de ton serveur s\u2019affichent dès qu\u2019il répond, et les films IPTV, les demandes, les personnes et les chaînes arrivent ensuite, sans plus les faire attendre (jusqu\u2019à 3 secondes de gagnées).',
    'La liste des chaînes est préparée dès l\u2019ouverture de la loupe, et le serveur cherche seulement ce qui s\u2019affiche.',
  ]),
  VjodRelease('4.46', [
    'Version web : revenir sur l\u2019onglet de VJOD (ou y entrer avec la touche Tab) ne fait plus planter la page. C\u2019était le plantage « RenderBox was not laid out », le plus fréquent de la maison.',
  ]),
  VjodRelease('4.45', [
    'Une affiche qui ne se charge pas n\u2019est plus signalée comme un plantage sur la page Ma TV : les vrais plantages ressortent mieux.',
  ]),
  VjodRelease('4.44', [
    'Quand le service des demandes (Seerr) ne répond plus, VJOD n\u2019attend plus 30 secondes à chaque page : après trois essais sans réponse, il le laisse de côté deux minutes, et les fiches et rangées s\u2019affichent tout de suite.',
    'Recherche : si le serveur met trop de temps (une seule lettre dans une grande bibliothèque), les résultats IPTV et à demander s\u2019affichent quand même, au lieu de « Impossible de se connecter au serveur ».',
  ]),
  VjodRelease('4.43', [
    'Sur une box Android, quand un film saccade avec le lecteur d\u2019Android, VJOD le relance tout seul avec l\u2019autre lecteur (mpv, celui qui ressemble à VLC), là où il en était. L\u2019appareil s\u2019en souvient pour ce format.',
    'De même après un plantage du lecteur en plein film : la fois suivante, ce format passe directement par mpv.',
  ]),
  VjodRelease('4.42', [
    'Quand le lecteur plante en plein film sur une TV Android, le signalement dit aussi quels formats il décodait (image et son) : de quoi trouver le format que l\u2019appareil ne supporte pas.',
  ]),
  VjodRelease('4.41', [
    'Quand VJOD plante, le signalement envoyé à Ma TV dit aussi sur quel écran et pendant quoi : de quoi trouver et corriger les plantages de la version web.',
  ]),
  VjodRelease('4.40', [
    'Ma TV dans le navigateur d\u2019un téléphone : toucher l\u2019image répond de nouveau tout de suite, et un double toucher ne passe plus en plein écran par surprise. Le volume et le plein écran restent sur ordinateur.',
  ]),
  VjodRelease('4.39', [
    'Ma TV sur ordinateur (et version web) : un bouton volume avec sa réglette, et un bouton plein écran (ou un double-clic sur l\u2019image). Les commandes apparaissent quand la souris bouge, puis s\u2019effacent avec le curseur.',
    'Films et Séries : la recherche dans la bibliothèque trouve aussi les titres pas encore affichés. Elle s\u2019arrêtait parfois aux premiers chargés.',
  ]),
  VjodRelease('4.38', [
    'Aura : un film proposé peut maintenant être cacheté jusqu\u2019à un jour choisi. Dans le tiroir Aura, tu vois qui te l\u2019envoie et quand l\u2019ouvrir, mais pas le titre : la surprise reste entière jusque-là.',
  ]),
  VjodRelease('4.37', [
    'Aura, le jeu de cinéma, arrive dans VJOD. À activer profil par profil dans Réglages → L\u2019essentiel → Aura : un bouton jaune en haut ouvre la course contre Pop, tes cartes du soir, ce qu\u2019on te propose et l\u2019aura de la maison.',
    'Sur la fiche d\u2019un film ou d\u2019une série, « Proposer à… » l\u2019envoie à quelqu\u2019un de la maison, avec un mot si tu veux. Ton aura grandit quand il le regarde (+1), quand il l\u2019aime (+2), et quand plusieurs l\u2019aiment (+3).',
    'VJOD voit tout seul si ce qu\u2019on t\u2019a proposé a été regardé ou mis en favori.',
  ]),
  VjodRelease('4.36', [
    'Aura, le jeu de cinéma, peut ouvrir dans VJOD n\u2019importe quel film qu\u2019il te propose : sur ton serveur, en VOD chez ton fournisseur ou à demander. VJOD ouvre sa fiche, avec le bouton qui convient.',
  ]),
  VjodRelease('4.35', [
    'Version web : les onglets (Ma TV, Films, Séries, Replay) et les vidéos ne tournent plus sans fin. Depuis 4.20, le navigateur attendait des listes gardées qu\u2019il ne peut pas lire.',
  ]),
  VjodRelease('4.34', [
    'Replay : une barre sous chaque vignette montre où tu t\u2019étais arrêté, pleine quand l\u2019épisode est fini.',
  ]),
  VjodRelease('4.33', [
    'Fiche d\u2019un épisode du replay → « Garder les prochains épisodes » : chaque nouvel épisode de l\u2019émission est cherché sur tes trackers et rangé dans ta bibliothèque Séries ; VJOD le lit ensuite en premier, sans pub. Seulement ce qui passe à partir de maintenant, jamais le passé. Il faut Ma TV 3.72.',
  ]),
  VjodRelease('4.32', [
    'Replay de TF1, M6… : la barre avance et recule enfin (VJOD rouvre l\u2019enregistrement à la minute choisie), le programme démarre deux minutes avant l\u2019heure du guide, et l\u2019heure est la bonne avec Ma TV 3.71.',
    'Quand ton fournisseur a la série en VOD, VJOD l\u2019ouvre en premier : sans pub, toute la saison.',
  ]),
  VjodRelease('4.31', [
    'L\u2019onglet Replay prend la forme de l\u2019appli France TV : la une en grand avec sa catégorie, « Notre sélection », les chaînes en direct, « À la une » numérotée, les catégories (Séries & fictions, Documentaires, Cinéma…), une rangée par catégorie avec les pastilles « Nouveau » et « Nouveaux épisodes », et « Nos chaînes » en bas.',
    'Un appui sur une catégorie montre toutes ses émissions. Il faut Ma TV 3.70.',
  ]),
  VjodRelease('4.30', [
    'Le replay a son onglet, comme l\u2019appli France TV : les chaînes en haut, la une en grand, puis « Mes émissions », ce que vous avez vu en direct, une rangée par genre (séries, docs et magazines, dessins animés d\u2019abord) et les dernières diffusions.',
    'Une seule vidéo par émission, la plus récente, pour ne plus noyer ce que vous regardez.',
    'L\u2019Accueil ne montre plus les tuiles des chaînes : les replays commencés restent dans « Continuer ». Il faut Ma TV 3.69.',
  ]),
  VjodRelease('4.29', [
    'La recherche trouve aussi les émissions au replay (à partir de 3 lettres) : elles apparaissent avec les chaînes, un appui ouvre la fiche de l\u2019épisode.',
  ]),
  VjodRelease('4.28', [
    '« Nouvel épisode » : sur le téléphone, une notification quand une émission que tu suis a un nouvel épisode au replay (la télé garde la pastille sur « Mes émissions »).',
    'Films et séries IPTV : l\u2019épisode suivant suit les mêmes réglages que la bibliothèque (Réglages → Lecture) ; lecture automatique coupée, la carte attend ton appui.',
    'Mode enfant : la rangée Replay ne montre plus que les chaînes jeunesse (France 4, Gulli, Tiji…), sans « Mes émissions ».',
    'Sur la télé, « Qui regarde ? » au démarrage quand plusieurs profils sont enregistrés ; chacun garde son code PIN. Réglages → Compte pour le couper.',
    'La recherche s\u2019ouvre sur des idées : tes dernières recherches et des titres de l\u2019Accueil, d\u2019un appui.',
  ]),
  VjodRelease('4.27', [
    'En pause, VJOD dit ce que tu regardes : le titre, la saison et l\u2019épisode, le résumé, et à quelle heure ça finira.',
    'Sur le téléphone, garde le doigt appuyé sur l\u2019image pour passer en vitesse ×2 ; lâche, et ça repart normalement (à la télécommande, c\u2019est la touche Pause maintenue).',
    'Réglages → À propos → « Le mois à la maison » : les heures regardées par chacun et les séries et films les plus vus des 30 derniers jours (administrateurs).',
  ]),
  VjodRelease('4.26', [
    '« Chercher sur mes trackers » : ce que tu télécharges arrive directement dans ta bibliothèque Séries, dans le dossier de l\u2019émission, et Jellyfin le relit tout seul. Il faut Ma TV 3.68.',
  ]),
  VjodRelease('4.25', [
    'Replay → fiche d\u2019un épisode → « Autres sources » → « Garder dans ma bibliothèque » : Seerr demande la saison à Sonarr, après ton accord.',
    '« Chercher sur mes trackers » : ce que Prowlarr trouve pour l\u2019émission, les plus partagés d\u2019abord ; un appui puis « Télécharger » l\u2019envoie. Réservé aux administrateurs de Jellyfin, il faut Ma TV 3.67.',
  ]),
  VjodRelease('4.24', [
    'Replay : les autres chaînes arrivent (TF1, M6, W9, TMC…), avec ce que ton fournisseur IPTV a enregistré ces derniers jours. Elles se regardent dans VJOD, avec la pub d\u2019origine et « Passer la pub ». Il faut Ma TV 3.66.',
  ]),
  VjodRelease('4.23', [
    'Un seul « Continuer » : les films et séries IPTV et les replays commencés s\u2019y rangent avec ceux de la bibliothèque, du plus récent au plus ancien.',
    'Rangée « Replay » redessinée : tuiles basses et larges, « Mes émissions » en tête avec ses nouveaux épisodes, puis le vrai logo de chaque chaîne en entier, avec une pastille rouge quand il y a du nouveau.',
  ]),
  VjodRelease('4.22', [
    'Rangée « Replay » : elle ne disparaît plus sur un profil avec contrôle parental (le filtre d\u2019âge la prenait pour des films sans âge connu).',
    'Réglages → À propos → « Rangée Replay » : ce que la rangée a fait depuis l\u2019ouverture de l\u2019appli, et si elle est sur l\u2019Accueil.',
  ]),
  VjodRelease('4.21', [
    'Rangée « Replay » : si elle ne peut pas s\u2019afficher, VJOD réessaie un peu plus tard et envoie la raison à la page Ma TV (Signalements), au lieu de ne rien dire.',
  ]),
  VjodRelease('4.20', [
    'Recherche plus rapide : les résultats arrivent dès qu\u2019on s\u2019arrête de taper, se filtrent à chaque lettre ajoutée, et une recherche déjà faite revient aussitôt ; la bibliothèque n\u2019attend plus Seerr.',
    'Les listes s\u2019affichent tout de suite, même juste après avoir ouvert l\u2019appli : chaînes et catégories de Ma TV, replay, et première page de Films et Séries. Elles se mettent à jour d\u2019elles-mêmes.',
    'Réglages → À propos → « Temps de réponse » : combien met Jellyfin, Ma TV, Seerr à répondre sur cet appareil. La page Ma TV les montre pour tous les appareils.',
    'Le replay prend les mêmes couleurs que le reste de Ma TV.',
  ]),
  VjodRelease('4.19', [
    'La rangée « Replay » s\u2019affiche aussi quand « Continuer » regroupe les reprises et les épisodes suivants (elle manquait dans ce cas).',
    'Page d\u2019une chaîne comme sur la maquette : « Hier soir » en grand avec son résumé, une rangée par émission, puis « Jour par jour ».',
    '« Mes émissions » : la chaîne et « NOUVEAU » sur chaque épisode, un bouton « Infos » ; au premier jour, « Suis tes émissions en un appui ». Sur la fiche : « Épisode suivant ».',
    'Sur l\u2019Accueil, « Mes émissions » dit combien de nouveaux épisodes et lesquels, et une chaîne épinglée le montre.',
    'Un replay commencé revient dans « Reprendre » et repart où il s\u2019était arrêté, sur tous les appareils.',
    'La meilleure source d\u2019abord : l\u2019épisode de ta bibliothèque s\u2019il y est, sinon le replay de la chaîne, sinon la diffusion enregistrée par ton fournisseur (« Passer la pub » saute 3 min), l\u2019appli de la chaîne en dernier. « Autres sources » sur la fiche pour choisir (dont la VOD du fournisseur et Seerr).',
    '« Mes émissions » propose à suivre ce que tu as regardé en direct ces derniers jours (Ma TV 3.63).',
    'La rangée « Replay » trouve sa place même sans « Continuer » sur l\u2019Accueil.',
  ]),
  VjodRelease('4.18', [
    'Replay des chaînes dans VJOD : une rangée « Replay » sur l\u2019Accueil avec « Mes émissions » et une tuile par chaîne (Arte, France 2, 3, 4, 5), jusqu\u2019à 3 semaines, sans passer par l\u2019IPTV.',
    'Un appui et l\u2019épisode se lance dans VJOD ; appui long : « Suivre », « Pas pour nous » ou l\u2019appli de la chaîne. Météo, journaux et jeux masqués.',
    'Les tuiles des chaînes gardent leur place toute la semaine (les plus regardées en tête), et un appui long en épingle une en premier.',
  ]),
  VjodRelease('4.17', [
    'Sur le téléphone : la chaîne ou le film IPTV continue écran éteint ou appli réduite, avec une notification pour mettre en pause ou arrêter (Réglages → Lecture pour le couper).',
  ]),
  VjodRelease('4.16', [
    'TV sur le téléphone : en quittant l\u2019appli, la chaîne continue dans une petite fenêtre (image dans l\u2019image), les films et séries IPTV aussi.',
    'Grille des programmes au doigt : glisser vers la gauche ou la droite avance ou recule d\u2019une heure, « Maintenant » y revient, et les programmes se chargent là où l\u2019on fait défiler.',
  ]),
  VjodRelease('4.15', [
    'La recherche de l\u2019Accueil trouve aussi les chaînes : par leur nom, leur numéro ou ce qu\u2019elles passent (« PSG » trouve la chaîne du match). Un appui et la chaîne se lance.',
  ]),
  VjodRelease('4.14', [
    'Versions d\u2019essai : chaque nouvelle version arrive d\u2019abord sur les appareils de l\u2019administrateur (Réglages → À propos → Versions d\u2019essai), puis chez tout le monde quand il la valide sur la page Ma TV.',
  ]),
  VjodRelease('4.13', [
    'Chaque profil a maintenant sa propre clé pour Ma TV, demandée toute seule : l\u2019administrateur voit qui regarde quoi et peut couper l\u2019accès d\u2019une seule personne.',
    'Un profil coupé le voit écrit sur l\u2019écran de la TV, au lieu de « Ma TV ne répond pas ».',
  ]),
  VjodRelease('4.12', [
    '« Signaler un problème » aussi dans le menu de la chaîne (TV) et sur l\u2019écran d\u2019un film ou d\u2019un épisode qui ne se lance pas, pas seulement dans les réglages.',
    'Le message WhatsApp dit déjà ce qui était à l\u2019écran, le dernier souci noté par l\u2019appareil et son numéro sur la page Ma TV.',
  ]),
  VjodRelease('4.11', [
    'Quand VJOD plante ou qu\u2019une chaîne, un film ou un épisode ne se lance pas, l\u2019appareil le signale tout seul à Ma TV : l\u2019administrateur le voit sur la page Ma TV (et sur son téléphone pour un plantage), sans avoir besoin d\u2019une photo de l\u2019écran.',
  ]),
  VjodRelease('4.10', [
    'Mise à jour : si la Fire TV n\u2019autorise pas encore VJOD à installer ses mises à jour, VJOD l\u2019explique et ouvre le bon réglage, au lieu de l\u2019écran bloquant « Pour votre sécurité » à chaque ouverture.',
  ]),
  VjodRelease('4.9', [
    'Correctif TV : l\u2019écran des chaînes ne reste plus bloqué sur « Rechercher » à la télécommande ; il s\u2019ouvre sur tes chaînes.',
  ]),
  VjodRelease('4.8', [
    'Sports : tous les sports proposés, sports de combat compris (boxe, MMA/UFC, judo…).',
    'Sur chaque match, un vrai bouton : « Regarder » sur la chaîne, « Me prévenir » avant le match, ou « Chercher la chaîne ».',
    'Réglages Sports : « Ajouter une équipe ou un sportif », à choisir dans la liste ou à taper.',
    'La chaîne du match est trouvée plus souvent dans le guide.',
  ]),
  VjodRelease('4.7', [
    'Nouveau : Multiview. Deux chaînes côte à côte (quatre sur ordinateur), depuis le menu du lecteur ; le son suit la case choisie.',
    'Multiview n\u2019apparaît que sur les appareils assez puissants : jamais sur Fire TV, en mode léger, sur Mac ou sur iPad.',
  ]),
  VjodRelease('4.6', [
    'Nouveau : Sports dans la TV. Les matchs du jour pour tous les sports, le score en direct, les cotes et la chaîne qui diffuse le match.',
    'Pendant un match, le score s\u2019affiche en haut de l\u2019image, avec un mot à chaque but.',
    'Chaque profil choisit ses sports, suit ses équipes, demande à être prévenu au coup d\u2019envoi, et peut masquer les cotes (jamais affichées en mode enfants).',
  ]),
  VjodRelease('4.5', [
    'VJOD sur iPad : une vraie appli, installée avec AltStore (guide fourni), qui se met à jour dans AltStore.',
    'Dans Safari (iPad, iPhone) : les films et séries IPTV et la TV en direct se lisent, Ma TV prépare une version lisible.',
    'Sur ordinateur aussi : un film que le navigateur ne lisait pas passe maintenant par Ma TV au lieu d\u2019afficher une erreur.',
    'VJOD ajouté à l\u2019écran d\u2019accueil de l\u2019iPad garde son nom et son icône, et tourne dans les deux sens.',
  ]),
  VjodRelease('4.4', [
    'Les rangées de l\u2019Accueil ne disparaissent plus quand un service met trop de temps à répondre : elles restent, et VJOD réessaie tout seul.',
    'Réglages : « L\u2019essentiel » en haut (langue, sous-titres, qualité vidéo, contrôle parental).',
    'Le menu du profil ne montre « Demandes à valider » qu\u2019à l\u2019administrateur.',
  ]),
  VjodRelease('4.3', [
    'VJOD sur Mac : une vraie appli, avec les films du serveur, les films et séries IPTV et la TV en direct.',
    'Sur Mac, VJOD propose lui-même ses mises à jour.',
  ]),
  VjodRelease('4.2', [
    'Vieilles Fire TV : une version allégée de l\u2019appli (environ 40 % plus légère), installée toute seule à la prochaine mise à jour.',
    'Moins de place prise par les affiches gardées en mémoire sur les appareils faibles.',
  ]),
  VjodRelease('4.1', [
    'Recherche plus visible : un champ « Film, série, acteur, chaîne… » en haut, et une loupe dans Films et Séries (même par acteur ou réalisateur).',
    'Clavier TV plus lisible et mots de recherche écrits en grand.',
    'Profil simple : 4 onglets, un seul bouton Regarder ou Demander, textes plus grands. L’administrateur l’active pour un profil.',
    'Mode léger automatique sur les vieilles Fire TV.',
    'Écrans de la TV en direct traduits (anglais, russe, chinois).',
    'Le serveur de la maison est reproposé si la première connexion a échoué.',
    'Plus de saccades pendant le chargement de Films et Séries, et corrections diverses.',
  ]),
];

/// Orders two version numbers (« 4.9 » before « 4.12 » before « 5.0 »).
int compareVjodVersions(String a, String b) {
  List<int> parts(String v) => [for (final p in v.split('.')) int.tryParse(p) ?? 0];
  final x = parts(a), y = parts(b);
  for (var i = 0; i < x.length || i < y.length; i++) {
    final d = (i < x.length ? x[i] : 0).compareTo(i < y.length ? y[i] : 0);
    if (d != 0) return d;
  }
  return 0;
}

/// What changed since [seen] (the version this device showed last), up to
/// [current], newest first. A first install (no [seen]) gets [current] only:
/// VJOD 5.0 on a device that had 4.12 lists every version in between.
List<VjodRelease> vjodReleasesSince(String? seen, String current) => [
  for (final r in vjodReleases)
    if (compareVjodVersions(r.version, current) <= 0 &&
        (seen == null ? r.version == current : compareVjodVersions(r.version, seen) > 0))
      r,
];

/// The version a GitHub release names in its title (« VJOD 4.1 »), or null.
String? vjodVersionFromTitle(String? title) =>
    RegExp(r'VJOD\s+(\d+(?:\.\d+)+)').firstMatch(title ?? '')?.group(1);

/// The file, next to the APKs of a release, that lists what changes (the
/// public release page only says a new version is out).
const vjodNotesAsset = 'nouveautes.txt';

/// The changes a GitHub release lists in its notes (lines starting « - »).
List<String> vjodChangesFromNotes(String? notes) => [
  for (final line in (notes ?? '').split('\n'))
    if (line.trimLeft().startsWith('- ')) line.trimLeft().substring(2).trim(),
];

/// The commit a release was built from, as its notes say it (« commit
/// abc1234 », the Mac release), or null.
String? vjodCommitFromNotes(String? notes) =>
    RegExp(r'commit ([0-9a-f]{7,40})').firstMatch(notes ?? '')?.group(1);
