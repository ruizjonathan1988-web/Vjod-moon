/// Les dessins des rayons d'Explorer et des genres, choisis par Jon le
/// 24/12/2026 et livrés avec l'appli : rien à demander à Seerr ni au serveur
/// pour les montrer.
library;

import 'vjod_genres.dart';

const _dossier = 'assets/explorer';

/// Le dessin de chaque collection VJOD, par identifiant. Les plateformes et
/// les studios n'en ont pas : ils montrent leur logo.
const _rayons = <String, String>{
  'gems': 'pepites',
  'short_gems': 'allumette',
  'feel_good': 'lampions',
  'popcorn': 'popcorn',
  'tearjerkers': 'pluie',
  'mind_benders': 'escalier',
  'sleepless': 'couloir',
  'epic': 'vague',
  'family': 'canape',
  'classics': 'projecteur',
  'heist': 'coffre',
  'time_travel': 'montre',
  'space': 'astronaute',
  'apocalypse': 'ruines',
  'zombies': 'zombie',
  'serial_killer': 'enquete',
  'mafia': 'mafia',
  'prison_escape': 'evasion',
  'ai': 'robot',
  'true_story': 'machine',
  'superheroes': 'cape',
  'christmas': 'noel',
  'halloween': 'citrouille',
  'binge': 'coffrets',
  'miniseries': 'ruban',
  'half_hour': 'reveil',
  'airing': 'bobine',
  'french': 'bistrot',
  'russian': 'coupole',
  'korean': 'palais',
  'japanese': 'portique',
};

/// Le dessin de chaque genre, par son nom français (voir vjod_genres.dart).
const _genres = <String, String>{
  'Action': 'genre_helico',
  'Aventure': 'genre_statuette',
  'Animation': 'genre_creature',
  'Comédie': 'genre_tigre',
  'Drame': 'pluie',
  'Romance': 'genre_verres',
  'Policier': 'mafia',
  'Thriller': 'couloir',
  'Suspense': 'couloir',
  'Science-fiction': 'astronaute',
  'Fantastique': 'genre_epee',
  'Horreur': 'citrouille',
  'Mystère': 'genre_lanterne',
  'Documentaire': 'genre_camera',
  'Histoire': 'reliures',
  'Guerre': 'genre_guerre',
  'Western': 'genre_western',
  'Famille': 'canape',
  'Musique': 'genre_violon',
  'Science': 'genre_lunette',
  'Voyage': 'genre_scaphandre',
  // Les genres doubles des séries.
  'Action et aventure': 'genre_helico',
  'Science-fiction et fantastique': 'astronaute',
  'Guerre et politique': 'genre_guerre',
};

/// La tuile « Tous les genres » d'Explorer.
const vjodAllGenresArt = '$_dossier/prisme.webp';

/// La tuile « Livres, BD et musique » d'Explorer.
const vjodBooksMusicArt = '$_dossier/casque.webp';

/// Le dessin de la collection [id], ou null si elle n'en a pas.
String? vjodCollectionArt(String id) => _chemin(_rayons[id]);

/// Le dessin du genre [name], dans la langue du serveur ou en français, ou
/// null : la tuile prend alors l'image d'un film, comme avant.
String? vjodGenreArt(String name) => _chemin(_genres[vjodGenre(name)]);

String? _chemin(String? nom) => nom == null ? null : '$_dossier/$nom.webp';
