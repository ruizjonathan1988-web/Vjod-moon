import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/services/vjod/noel_films.dart';
import 'package:server_core/server_core.dart';

AggregatedItem film(
  String nom, {
  List<String> genres = const ['Familial'],
  List<String> tags = const ['christmas'],
  String? classe,
  double note = 7,
  int position = 0,
  bool vu = false,
}) => AggregatedItem(
  id: nom,
  serverId: 's',
  rawData: {
    'Id': nom,
    'Name': nom,
    'Type': 'Movie',
    'Genres': genres,
    'Tags': tags,
    'OfficialRating': ?classe,
    'CommunityRating': note,
    'UserData': {'PlaybackPositionTicks': position, 'Played': vu},
  },
);

FilmsDeNoel choisir(
  List<AggregatedItem> films, {
  bool enfant = false,
  int jour = 24,
}) => FilmsDeNoel.choisir(
  films,
  enfant: enfant,
  jour: DateTime(2026, 12, jour),
);

class _Items extends Fake implements ItemsApi {
  final bool enPanne;
  final bool detailsEnPanne;
  final recherches = <String>[];
  final bool moitieEnPanne;
  _Items({this.moitieEnPanne = false, this.enPanne = false, this.detailsEnPanne = false});

  @override
  dynamic noSuchMethod(Invocation i) {
    if (i.memberName == #getItems) return _liste(i.namedArguments);
    if (i.memberName == #getItem) return _detail();
    return super.noSuchMethod(i);
  }

  Future<Map<String, dynamic>> _liste(Map<Symbol, dynamic> args) async {
    if (enPanne) throw Exception('serveur coupé');
    if (moitieEnPanne) {
      if (args[#searchTerm] != 'avion') throw Exception('erreur 500');
      return {'Items': const <dynamic>[]};
    }
    recherches.add('${args[#searchTerm] ?? args[#tags]}');
    return {
      'Items': [
        film('Le Grinch').rawData,
        // Rendu par un serveur qui ignore le filtre.
        film('Les Dents de la mer', tags: const ['shark']).rawData,
      ],
    };
  }

  Future<Map<String, dynamic>> _detail() async {
    if (detailsEnPanne) throw Exception('trop long');
    return {...film('Le Grinch').rawData, 'LocalTrailerCount': 1};
  }
}

class _Client extends Fake implements MediaServerClient {
  @override
  final ItemsApi itemsApi;
  _Client(this.itemsApi);
  @override
  String get baseUrl => 'http://serveur';
}

void main() {
  test('Noël du 15 au 26, les fêtes jusqu\'au 1er janvier', () {
    expect(Fetes.du(DateTime(2026, 12, 14, 23, 59)), isNull);
    expect(Fetes.du(DateTime(2026, 12, 15))!.noel, isTrue);
    expect(Fetes.du(DateTime(2026, 12, 26, 23))!.noel, isTrue);
    expect(Fetes.du(DateTime(2026, 12, 27))!.noel, isFalse);
    final an = Fetes.du(DateTime(2027, 1, 1, 12))!;
    expect((an.noel, an.annee), (false, 2026));
    expect(Fetes.du(DateTime(2027, 1, 2)), isNull);
  });

  test('un film de Noël se reconnaît au titre ou au mot-clé', () {
    bool noel(String nom, [List<String> tags = const []]) =>
        estFilmDeNoel(film(nom, tags: tags));
    expect(noel('Joyeux Noël'), isTrue);
    expect(noel('Maman, j’ai raté l’avion !'), isTrue);
    expect(noel('Maman, j\'ai encore raté l\'avion'), isTrue);
    expect(noel('Die Hard', ['christmas party']), isTrue);
    expect(noel('Santa & Cie'), isTrue);
    expect(noel('Santa Fe'), isFalse);
    expect(noel('Noëlle et les autres'), isFalse);
    expect(noel('Y a-t-il un pilote dans l\'avion ?'), isFalse);
  });

  test('un profil enfant ne reçoit que des films pour la famille', () {
    final films = [
      film('Black Christmas', genres: ['Horreur'], note: 9),
      film('Piège de cristal', genres: ['Action'], note: 9),
      film('Bad Santa', genres: ['Familial'], classe: 'R', note: 9),
      film('Gremlins', genres: ['Familial'], classe: 'FR-12', note: 9),
      film('Klaus', genres: ['Animation'], classe: 'TV-PG', note: 6),
    ];
    final enfant = choisir(films, enfant: true);
    expect(enfant.principal!.name, 'Klaus');
    expect(enfant.tous.map((f) => f.name), ['Klaus']);
    // Un adulte a tout dans sa liste, mais le film du jour reste tout public.
    final adulte = choisir(films);
    expect(adulte.principal!.name, 'Klaus');
    expect(adulte.tous, hasLength(5));
  });

  test('sans film pour la famille, un enfant n\'a rien', () {
    final choix = choisir([
      film('Piège de cristal', genres: ['Action']),
    ], enfant: true);
    expect(choix.principal, isNull);
    expect(choix.tous, isEmpty);
  });

  test('le film du jour change, et passe les films déjà vus', () {
    final films = [
      film('A'),
      film('B'),
      film('C', vu: true, note: 10),
    ];
    final noms = {
      for (final j in [24, 25]) choisir(films, jour: j).principal!.name,
    };
    expect(noms, {'A', 'B'});
  });

  test('une simple scène de Noël passe après un vrai film de Noël', () {
    final choix = choisir([
      film('Sorcier', tags: const ['christmas tree'], note: 9),
      film('Klaus', note: 6),
    ]);
    expect(choix.principal!.name, 'Klaus');
  });

  test('le film commencé a son bouton, sauf s\'il est seul', () {
    final commence = film('Commencé', position: 9000000000);
    final deux = choisir([commence, film('Neuf')]);
    expect(deux.principal!.name, 'Neuf');
    expect(deux.enCours!.name, 'Commencé');
    final seul = choisir([commence]);
    expect(seul.principal!.name, 'Commencé');
    expect(seul.enCours, isNull);
    // Fini : ce n'est plus « En cours ».
    final fini = film('Fini', position: 9000000000, vu: true);
    expect(choisir([fini, film('Neuf')]).enCours, isNull);
  });

  group('sur le serveur', () {
    tearDown(() => GetIt.instance.reset());

    test('garde les films de Noël, une fois, avec leurs détails', () async {
      final items = _Items();
      GetIt.instance.registerSingleton<MediaServerClient>(_Client(items));
      final films = await chargerFilmsDeNoel();
      expect(films.tous.map((f) => f.name), ['Le Grinch']);
      expect(films.principal!.localTrailerCount, 1);
      expect(items.recherches, contains('noël'));
    });

    test('des détails en panne laissent le film à lancer', () async {
      GetIt.instance.registerSingleton<MediaServerClient>(
        _Client(_Items(detailsEnPanne: true)),
      );
      final films = await chargerFilmsDeNoel();
      expect(films.principal!.name, 'Le Grinch');
      expect(films.principal!.localTrailerCount, 0);
      expect(films.sansDetails, isTrue);
    });

    test('une panne partielle sans film trouvé reste une panne', () {
      GetIt.instance.registerSingleton<MediaServerClient>(
        _Client(_Items(moitieEnPanne: true)),
      );
      expect(chargerFilmsDeNoel(), throwsStateError);
    });

    test('un serveur coupé n\'est pas pris pour un serveur sans film', () {
      GetIt.instance.registerSingleton<MediaServerClient>(
        _Client(_Items(enPanne: true)),
      );
      expect(chargerFilmsDeNoel(), throwsException);
    });
  });
}
