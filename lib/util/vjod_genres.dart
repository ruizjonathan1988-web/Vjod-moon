/// Les genres viennent de Jellyfin, souvent en anglais (« Adventure »,
/// « Science Fiction »). VJOD les montre en français ; les noms d'origine
/// restent dans les données (filtres, goûts, recherches par genre).
library;

const _fr = <String, String>{
  'action': 'Action',
  'adventure': 'Aventure',
  'action & adventure': 'Action et aventure',
  'animation': 'Animation',
  'comedy': 'Comédie',
  'crime': 'Policier',
  'documentary': 'Documentaire',
  'drama': 'Drame',
  'family': 'Famille',
  'fantasy': 'Fantastique',
  'history': 'Histoire',
  'horror': 'Horreur',
  'music': 'Musique',
  'musical': 'Comédie musicale',
  'mystery': 'Mystère',
  'romance': 'Romance',
  'science fiction': 'Science-fiction',
  'sci-fi': 'Science-fiction',
  'sci-fi & fantasy': 'Science-fiction et fantastique',
  'tv movie': 'Téléfilm',
  'thriller': 'Thriller',
  'war': 'Guerre',
  'war & politics': 'Guerre et politique',
  'western': 'Western',
  'kids': 'Enfants',
  'news': 'Actualités',
  'reality': 'Téléréalité',
  'soap': 'Feuilleton',
  'talk': 'Talk-show',
  'biography': 'Biographie',
  'sport': 'Sport',
  'sports': 'Sport',
  'suspense': 'Suspense',
  'anime': 'Anime',
  'short': 'Court métrage',
  'film-noir': 'Film noir',
  'game-show': 'Jeu télévisé',
  'children': 'Enfants',
  'mini-series': 'Mini-série',
  'science-fiction': 'Science-fiction',
  'food': 'Cuisine',
  'game show': 'Jeu télévisé',
  'reality-tv': 'Téléréalité',
  'talk show': 'Talk-show',
};

/// [genre] en français, ou tel quel s'il l'est déjà ou est inconnu.
String vjodGenre(String genre) => _fr[genre.trim().toLowerCase()] ?? genre.trim();

/// [genres] en français, sans doublon (« Sci-Fi » et « Science Fiction »).
List<String> vjodGenres(Iterable<String> genres) {
  final out = <String>[];
  for (final g in genres) {
    final fr = vjodGenre(g);
    if (fr.isNotEmpty && !out.contains(fr)) out.add(fr);
  }
  return out;
}
