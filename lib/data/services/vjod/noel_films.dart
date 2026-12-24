/// Les films de Noël du serveur, pour l'écran « Joyeux Noël » de l'Accueil.
library;

import 'package:flutter/foundation.dart';
import 'package:get_it/get_it.dart';
import 'package:server_core/server_core.dart';

import '../../../preference/user_preferences.dart';
import '../../models/aggregated_item.dart';
import '../../utils/blocked_ratings.dart';
import '../home_highlights.dart' show familyGenreNames;
import '../row_data_source.dart';

/// La période des fêtes un jour donné : « Joyeux Noël » du 15 au 26 décembre,
/// puis « Joyeuses fêtes » jusqu'au 1er janvier. [annee] est celle de ce Noël.
class Fetes {
  final int annee;
  final bool noel;

  const Fetes({required this.annee, required this.noel});

  static Fetes? du(DateTime jour) {
    if (jour.month == 12 && jour.day >= 15) {
      return Fetes(annee: jour.year, noel: jour.day <= 26);
    }
    if (jour.month == 1 && jour.day == 1) {
      return Fetes(annee: jour.year - 1, noel: false);
    }
    return null;
  }
}

/// Minuscules, sans accents ni ponctuation.
@visibleForTesting
String motsSimples(String texte) {
  const accents = {
    'à': 'a', 'â': 'a', 'ä': 'a', 'ç': 'c', 'é': 'e', 'è': 'e', 'ê': 'e',
    'ë': 'e', 'î': 'i', 'ï': 'i', 'ô': 'o', 'ö': 'o', 'ù': 'u', 'û': 'u',
    'ü': 'u', 'œ': 'oe',
  };
  final sortie = StringBuffer();
  for (final lettre in texte.toLowerCase().split('')) {
    sortie.write(accents[lettre] ?? lettre);
  }
  return sortie.toString().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
}

final _titreDeNoel = RegExp(
  r'\b(noel|christmas|xmas|grinch|home alone)\b'
  r'|\bsanta\b(?! (fe|maria|barbara|cruz|monica|sangre)\b)'
  r'|rate l avion',
);

final _motCleDeNoel = RegExp(r'\b(noel|christmas|santa claus)\b');

/// Vrai si le titre, le titre d'origine ou un mot-clé du film parle de Noël.
/// Revérifié ici : un serveur qui ignore le filtre rendrait tous ses films.
bool estFilmDeNoel(AggregatedItem film) {
  if (_titreParleDeNoel(film)) return true;
  final tags = film.rawData['Tags'];
  return tags is List &&
      tags.any((t) => _motCleDeNoel.hasMatch(motsSimples('$t')));
}

bool _titreParleDeNoel(AggregatedItem film) => [
  film.name,
  film.rawData['OriginalTitle']?.toString() ?? '',
].any((t) => _titreDeNoel.hasMatch(motsSimples(t)));

/// Noël est le sujet du film, pas seulement une scène (« christmas party »).
bool _toutNoel(AggregatedItem film) {
  if (_titreParleDeNoel(film)) return true;
  final tags = film.rawData['Tags'];
  const sujets = {'christmas', 'noel', 'santa claus', 'christmas movie'};
  return tags is List && tags.any((t) => sujets.contains(motsSimples('$t')));
}

final _genresFamille = {for (final g in familyGenreNames) motsSimples(g)};

const _genresDurs = {
  'horreur', 'horror', 'epouvante', 'epouvante horreur', 'thriller', 'crime',
  'policier', 'guerre', 'war', 'erotique',
};

/// Un film d'horreur, violent, ou classé 12 ans et plus.
bool _dur(AggregatedItem film) {
  if (film.genres.any((g) => _genresDurs.contains(motsSimples(g)))) return true;
  final classe = (film.officialRating ?? '').toUpperCase();
  if (classe.isEmpty) return false;
  final age = int.tryParse(RegExp(r'\d+').firstMatch(classe)?.group(0) ?? '');
  if (age != null) return age >= 12;
  final code = classe.split(RegExp(r'[^A-Z]+')).where((m) => m.isNotEmpty);
  return code.contains('R') || code.contains('X') || code.contains('MA');
}

bool _pourToutPetits(AggregatedItem film) =>
    !_dur(film) &&
    film.genres.any((g) => _genresFamille.contains(motsSimples(g)));

/// Vrai pour un film commencé et pas fini.
bool _commence(AggregatedItem film) =>
    !film.isPlayed && (film.playbackPositionTicks ?? 0) > 0;

/// Ce que l'écran de Noël propose.
class FilmsDeNoel {
  /// Le film des boutons, un autre chaque jour ; null sans film de Noël.
  final AggregatedItem? principal;

  /// Un autre film de Noël commencé, à reprendre.
  final AggregatedItem? enCours;

  /// Tous, le film du jour en tête.
  final List<AggregatedItem> tous;

  /// Le serveur n'a pas donné les fichiers, langues et bande-annonce du
  /// [principal] : l'écran le dit et propose de réessayer.
  final bool sansDetails;

  const FilmsDeNoel({
    this.principal,
    this.enCours,
    this.tous = const [],
    this.sansDetails = false,
  });

  /// Choisit parmi [trouves]. Un profil [enfant] ne reçoit que des films pour
  /// la famille. Pour les autres, le film du jour reste tout public quand il
  /// y en a un ; les films plus durs sont seulement dans la liste.
  factory FilmsDeNoel.choisir(
    List<AggregatedItem> trouves, {
    required bool enfant,
    required DateTime jour,
  }) {
    final films = [
      for (final film in trouves)
        if (estFilmDeNoel(film) && (!enfant || _pourToutPetits(film))) film,
    ];
    if (films.isEmpty) return const FilmsDeNoel();
    int rang(AggregatedItem f) =>
        (_dur(f) ? 8 : 0) +
        (_toutNoel(f) ? 0 : 4) +
        (_pourToutPetits(f) ? 0 : 2) +
        (f.isPlayed ? 1 : 0);
    films.sort((a, b) {
      final parRang = rang(a).compareTo(rang(b));
      if (parRang != 0) return parRang;
      final parNote = (b.communityRating ?? 0).compareTo(a.communityRating ?? 0);
      return parNote != 0 ? parNote : a.name.compareTo(b.name);
    });
    final enCours = films.where(_commence).toList()
      ..sort(
        (a, b) => (b.lastPlayedDate ?? DateTime(0)).compareTo(
          a.lastPlayedDate ?? DateTime(0),
        ),
      );
    // Le film commencé a son bouton à lui : le film du jour en est un autre.
    final neufs = films.where((f) => !_commence(f)).toList();
    if (neufs.isEmpty) {
      return FilmsDeNoel(
        principal: enCours.first,
        enCours: enCours.length > 1 ? enCours[1] : null,
        tous: films,
      );
    }
    final meilleurs = neufs
        .where((f) => rang(f) == rang(neufs.first))
        .take(7)
        .toList();
    final principal = meilleurs[jour.day % meilleurs.length];
    return FilmsDeNoel(
      principal: principal,
      enCours: enCours.firstOrNull,
      tous: [
        principal,
        for (final f in films)
          if (f.id != principal.id) f,
      ],
    );
  }
}

/// Le profil en cours est celui d'un enfant : mode enfant, ou classements
/// bloqués dans VJOD. Une limite d'âge mise sur le serveur est déjà appliquée
/// par lui : il ne rend pas ces films.
bool profilEnfant() {
  final getIt = GetIt.instance;
  if (getIt.isRegistered<UserPreferences>() &&
      getIt<UserPreferences>().get(UserPreferences.kidsModeEnabled)) {
    return true;
  }
  return activeParentalFilter.isActive;
}

/// Cherche les films de Noël du serveur. Échoue si le serveur ne répond pas
/// dans les dix secondes : l'écran le dit et propose de réessayer.
Future<FilmsDeNoel> chargerFilmsDeNoel({DateTime? jour}) async {
  final client = GetIt.instance<MediaServerClient>();
  final serveur = client.baseUrl;
  final recherche = await RowDataSource(client)
      .searchOwnFilms(serveur, const [
        (
          tags: [
            'christmas',
            'christmas eve',
            'christmas movie',
            'christmas party',
            'christmas tree',
            'christmas spirit',
            'santa claus',
            'noël',
          ],
          words: null,
        ),
        (tags: null, words: 'noël'),
        (tags: null, words: 'christmas'),
        (tags: null, words: 'santa'),
        (tags: null, words: 'grinch'),
        (tags: null, words: 'avion'),
      ])
      .timeout(const Duration(seconds: 10));
  final choix = FilmsDeNoel.choisir(
    recherche.films,
    enfant: profilEnfant(),
    jour: jour ?? DateTime.now(),
  );
  final principal = choix.principal;
  if (principal == null) {
    // Une partie des recherches a raté : on ne peut pas dire « aucun film ».
    if (!recherche.complete) throw StateError('recherche incomplète');
    return choix;
  }
  // La liste ne dit ni les fichiers, ni les langues, ni la bande-annonce.
  try {
    final complet = await client.itemsApi
        .getItem(principal.id)
        .timeout(const Duration(seconds: 6));
    return FilmsDeNoel(
      principal: AggregatedItem(
        id: principal.id,
        serverId: principal.serverId,
        rawData: complet,
      ),
      enCours: choix.enCours,
      tous: choix.tous,
    );
  } catch (e) {
    debugPrint('[Noel] Détails du film indisponibles : ${e.runtimeType}');
    return FilmsDeNoel(
      principal: principal,
      enCours: choix.enCours,
      tous: choix.tous,
      sansDetails: true,
    );
  }
}
