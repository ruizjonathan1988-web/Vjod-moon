import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/seerr/taste_profile.dart';
import 'package:moonfin/data/services/tonight/evening_planner.dart';
import 'package:moonfin/data/services/tonight/habit_model.dart';
import 'package:moonfin/data/services/tonight/tonight_engine.dart';
import 'package:moonfin/data/services/tonight/tonight_models.dart';
import 'package:moonfin/data/services/vjod/xtream_catalog.dart';

final _now = DateTime(2026, 10, 16, 20, 30);

TonightCandidate _film(
  int id,
  int? runtime, {
  int watched = 0,
  double rating = 7.2,
  TonightAvailability availability = TonightAvailability.inLibrary,
}) => TonightCandidate(
  key: 'movie:$id',
  mediaType: 'movie',
  tmdbId: id,
  title: 'Film $id',
  genres: const {TasteGenre.drama},
  runtimeMinutes: runtime,
  watchedMinutes: watched,
  year: 2018,
  rating: rating,
  voteCount: 3000,
  availability: availability,
  playItemId: availability == TonightAvailability.inLibrary ? 'f$id' : null,
);

TonightCandidate _episode(
  int id,
  int runtime, {
  int watched = 0,
  bool inProgress = true,
}) => TonightCandidate(
  key: 'tv:$id',
  mediaType: 'tv',
  tmdbId: id,
  title: 'Série $id',
  genres: const {TasteGenre.drama},
  runtimeMinutes: runtime,
  watchedMinutes: watched,
  inProgress: inProgress,
  availability: TonightAvailability.inLibrary,
  playItemId: 'e$id',
);

TonightCandidate _iptv(int id, int runtime) =>
    _film(id, runtime, availability: TonightAvailability.requestable).copyWith(
      availability: TonightAvailability.iptv,
      iptv: XtreamTitle(
        kind: XtreamKind.movie,
        id: 'x$id',
        name: 'Film $id',
        tag: 'FR',
        poster: '',
        extension: 'mkv',
        searchKey: 'film $id',
        tmdbId: '$id',
      ),
    );

TonightPick _pick(TonightCandidate c, [double score = 0]) => TonightPick(
  candidate: c,
  score: score,
  features: const {},
  reason: const TonightReason(TonightReasonKind.mood),
);

final _broad = TonightAnswers(
  company: TonightCompany.alone,
  time: TonightTime.evening,
  mood: TonightMood.surprise,
  at: _now,
);

TonightInput _input(List<TonightCandidate> candidates, TonightAnswers answers) =>
    TonightInput(
      candidates: candidates,
      answers: answers,
      now: _now,
      habits: HabitModel.empty,
    );

void main() {
  group('Le temps de la soirée', () {
    test('une durée précise compte à la minute', () {
      final a = _broad.withExactMinutes(160);
      expect(a.budgetAt(_now), 160);
      expect(a.budgetAt(_now.add(const Duration(hours: 1))), 160);
      expect(a.time, TonightTime.evening);
      expect(_broad.withExactMinutes(60).time, TonightTime.short);
      expect(_broad.withExactMinutes(300).time, TonightTime.any);
    });

    test('l\'heure de coucher laisse de moins en moins de temps', () {
      final a = _broad.withBedtime(DateTime(2026, 10, 16, 23, 30), now: _now);
      expect(a.budgetAt(_now), 180);
      expect(a.budgetAt(DateTime(2026, 10, 16, 22, 30)), 60);
      expect(a.budgetAt(DateTime(2026, 10, 17, 1)), 0);
    });

    test('les limites restent raisonnables', () {
      expect(
        _broad.withExactMinutes(5).exactMinutes,
        TonightAnswers.minExactMinutes,
      );
      expect(
        _broad.withExactMinutes(5000).exactMinutes,
        TonightAnswers.maxExactMinutes,
      );
      final past = _broad.withBedtime(
        _now.subtract(const Duration(hours: 1)),
        now: _now,
      );
      expect(past.budgetAt(_now), TonightAnswers.minExactMinutes);
    });

    test('un choix remplace l\'autre, et le reste ne l\'efface pas', () {
      final bed = _broad
          .withExactMinutes(160)
          .withBedtime(DateTime(2026, 10, 16, 23, 30), now: _now);
      expect(bed.exactMinutes, isNull);
      expect(bed.copyWith(mood: TonightMood.laugh).bedtime, bed.bedtime);
      expect(bed.withTime(TonightTime.any).isExact, isFalse);
    });

    test('se retrouve après enregistrement, anciennes réponses comprises', () {
      final exact = TonightAnswers.decode(
        _broad.withExactMinutes(160).encode(),
      )!;
      expect(exact.exactMinutes, 160);
      final bedtime = DateTime(2026, 10, 16, 23, 30);
      final bed = TonightAnswers.decode(
        _broad.withBedtime(bedtime, now: _now).encode(),
      )!;
      expect(bed.bedtime, bedtime);
      final old = TonightAnswers.decode(
        '{"company":"alone","time":"evening","mood":"laugh",'
        '"kids":"teen","at":"2026-10-16T18:00:00.000Z"}',
      )!;
      expect(old.isExact, isFalse);
      expect(old.budgetAt(_now), 210);
    });

    test('la bannière de l\'Accueil garde les trois réponses larges', () {
      final broad = _broad.withExactMinutes(160).broad;
      expect(broad.isExact, isFalse);
      expect(broad.budgetAt(_now), TonightTime.evening.budgetMinutes);
      expect(broad.encode(), _broad.encode());
    });
  });

  group('Le moteur avec une limite précise', () {
    List<String> keys(TonightAnswers answers, List<TonightCandidate> pool) => [
      for (final p in TonightEngine.rank(_input(pool, answers)).picks)
        p.candidate.key,
    ];

    test('rien ne dépasse, même d\'une minute', () {
      final pool = [_film(1, 100), _film(2, 101)];
      expect(keys(_broad.withExactMinutes(100), pool), ['movie:1']);
    });

    test('compte ce qui reste d\'un film commencé', () {
      final pool = [_film(1, 150, watched: 60), _film(2, 150)];
      expect(keys(_broad.withExactMinutes(100), pool), ['movie:1']);
    });

    test('les réponses larges gardent leur souplesse', () {
      final pool = [_film(1, 100), _film(2, 101)];
      expect(keys(_broad.withTime(TonightTime.short), pool), ['movie:1']);
    });

    test('playable ne garde que ce qui se lance tout de suite', () {
      final pool = [
        _film(1, 100),
        _film(2, 100, availability: TonightAvailability.requestable),
        _episode(3, 45),
        _iptv(4, 100),
      ];
      expect(
        TonightEngine.playable(
          _input(pool, _broad),
        ).map((p) => p.candidate.key).toSet(),
        {'movie:1', 'tv:3', 'movie:4'},
      );
    });
  });

  group('L\'enchaînement', () {
    test('un épisode puis un film, sans dépasser le temps', () {
      final plans = EveningPlanner.plan([
        _pick(_film(1, 130), 2),
        _pick(_film(2, 110), 1),
        _pick(_episode(3, 45)),
      ], budgetMinutes: 160);
      expect(plans, hasLength(1));
      expect(plans.first.steps.map((p) => p.candidate.key), [
        'tv:3',
        'movie:2',
      ]);
      expect(plans.first.minutes, 155);
      expect(plans.first.main.candidate.key, 'movie:2');
    });

    test('à goût égal, remplit mieux la soirée', () {
      final plans = EveningPlanner.plan([
        _pick(_film(1, 80)),
        _pick(_film(2, 112)),
        _pick(_episode(3, 45)),
      ], budgetMinutes: 160);
      expect(plans.first.second.candidate.key, 'movie:2');
    });

    test('un film commencé ouvre la soirée, il ne la finit pas', () {
      final plans = EveningPlanner.plan([
        _pick(_film(1, 120, watched: 40)),
        _pick(_film(2, 75)),
      ], budgetMinutes: 160);
      expect(plans.single.first.candidate.key, 'movie:1');
      expect(plans.single.minutes, 155);
    });

    test('un film de l\'IPTV finit la soirée, il ne l\'ouvre jamais', () {
      final afterEpisode = EveningPlanner.plan([
        _pick(_iptv(1, 110)),
        _pick(_episode(3, 45)),
      ], budgetMinutes: 160).single;
      expect(afterEpisode.first.candidate.key, 'tv:3');
      expect(afterEpisode.endsOnIptv, isTrue);

      // Le plus court ouvre d'habitude ; ici c'est le film du serveur.
      final afterFilm = EveningPlanner.plan([
        _pick(_iptv(1, 80)),
        _pick(_film(2, 100)),
      ], budgetMinutes: 200).single;
      expect(afterFilm.first.candidate.key, 'movie:2');
      expect(afterFilm.second.candidate.key, 'movie:1');

      expect(
        EveningPlanner.plan([
          _pick(_iptv(1, 90)),
          _pick(_iptv(2, 100)),
        ], budgetMinutes: 200),
        isEmpty,
      );
      // Un film commencé et un film de l'IPTV : un seul ordre possible.
      expect(
        EveningPlanner.plan([
          _pick(_iptv(1, 80)),
          _pick(_film(2, 150, watched: 50)),
        ], budgetMinutes: 200).single.first.candidate.key,
        'movie:2',
      );
    });

    test('rien quand il resterait trop de vide, ou sans durée connue', () {
      expect(
        EveningPlanner.plan([
          _pick(_film(1, 80)),
          _pick(_episode(2, 20)),
        ], budgetMinutes: 240),
        isEmpty,
      );
      expect(
        EveningPlanner.plan([
          _pick(_film(1, null)),
          _pick(_episode(2, 45)),
        ], budgetMinutes: 160),
        isEmpty,
      );
    });

    test('une série pas commencée ne dit pas quel épisode lancer', () {
      expect(
        EveningPlanner.plan([
          _pick(_film(1, 110)),
          _pick(_episode(2, 45, inProgress: false)),
        ], budgetMinutes: 160),
        isEmpty,
      );
    });

    test('une autre soirée apporte un autre film', () {
      final plans = EveningPlanner.plan([
        for (var i = 0; i < 6; i++) _pick(_film(i, 100 + i), 6.0 - i),
        for (var i = 10; i < 14; i++) _pick(_episode(i, 45)),
      ], budgetMinutes: 160);
      expect(plans, hasLength(5));
      final films = plans.map((p) => p.second.candidate.key).toList();
      expect(films.toSet(), hasLength(films.length));
    });

    test('les heures se suivent, passé minuit compris', () {
      final plan = TonightPlan(
        _pick(_episode(1, 45, watched: 15)),
        _pick(_film(2, 110)),
      );
      final times = plan.scheduleFrom(DateTime(2026, 10, 16, 22));
      expect(times.first.end, DateTime(2026, 10, 16, 22, 30));
      expect(times.last.start, times.first.end);
      expect(times.last.end, DateTime(2026, 10, 17, 0, 20));
    });
  });
}
