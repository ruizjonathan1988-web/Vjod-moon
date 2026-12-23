import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/tonight/tonight_engine.dart';
import 'package:moonfin/data/services/tonight/tonight_iptv.dart';
import 'package:moonfin/data/services/vjod/xtream_catalog.dart';

XtreamTitle _copy(String tmdb, String tag) => XtreamTitle(
  kind: XtreamKind.movie,
  id: '$tmdb$tag',
  name: 'Film $tmdb',
  tag: tag,
  poster: '',
  extension: 'mkv',
  searchKey: 'film $tmdb',
  tmdbId: tmdb,
);

TonightCandidate _c(
  int id, {
  String type = 'movie',
  TonightAvailability availability = TonightAvailability.requestable,
}) => TonightCandidate(
  key: '$type:$id',
  mediaType: type,
  tmdbId: id,
  title: 'T$id',
  runtimeMinutes: 100,
  availability: availability,
);

void main() {
  test('les films que l\'IPTV a se lancent, les autres restent à demander', () async {
    final marked = await TonightIptv.mark(
      [
        _c(1),
        _c(2),
        _c(3, availability: TonightAvailability.inLibrary),
        _c(4, availability: TonightAvailability.requested),
        _c(5, type: 'tv'),
      ],
      copiesOf: (id) => id == '2' ? const [] : [_copy(id, 'FR')],
      loaded: ValueNotifier(0),
      languages: const ['FR'],
    );
    expect(marked.map((c) => c.availability), [
      TonightAvailability.iptv,
      TonightAvailability.requestable,
      TonightAvailability.inLibrary,
      TonightAvailability.iptv,
      TonightAvailability.requestable,
    ]);
    expect(marked.first.iptv!.id, '1FR');
    expect(marked.first.startsNow, isTrue);
    expect(marked.first.runtimeMinutes, 100);
  });

  test('la langue du profil d\'abord, jamais une langue inconnue de lui', () {
    final copies = [_copy('1', 'RU'), _copy('1', 'MULTI'), _copy('1', 'VF')];
    expect(TonightIptv.copyToPlay(copies, const ['FR'])!.tag, 'VF');
    expect(
      TonightIptv.copyToPlay(copies.take(2).toList(), const ['FR'])!.tag,
      'MULTI',
    );
    expect(TonightIptv.copyToPlay([_copy('1', 'RU')], const ['FR']), isNull);
    expect(TonightIptv.copyToPlay([_copy('1', 'RU')], const [])!.tag, 'RU');
    expect(TonightIptv.copyToPlay([_copy('1', '')], const ['FR']), isNotNull);
  });

  test('attend la réponse de Ma TV, demandée en une fois', () async {
    final loaded = ValueNotifier(0);
    final known = <String, List<XtreamTitle>>{};
    final asked = <String>{};
    final marking = TonightIptv.mark(
      [_c(1), _c(2)],
      copiesOf: (id) {
        asked.add(id);
        return known[id] ?? const [];
      },
      loaded: loaded,
      languages: const ['FR'],
    );
    expect(asked, {'1', '2'});
    // Une réponse pour d'autres affiches ne compte pas.
    loaded.value++;
    known['2'] = [_copy('2', 'FR')];
    loaded.value++;
    final marked = await marking;
    expect(marked.last.availability, TonightAvailability.iptv);
    // ignore: invalid_use_of_protected_member
    expect(loaded.hasListeners, isFalse);
  });

  test('une seedbox muette ne retient pas la soirée', () async {
    final candidates = [_c(1)];
    final marked = await TonightIptv.mark(
      candidates,
      copiesOf: (_) => const [],
      loaded: ValueNotifier(0),
      languages: const ['FR'],
      patience: const Duration(milliseconds: 20),
    );
    expect(marked.single.availability, TonightAvailability.requestable);
  });
}
