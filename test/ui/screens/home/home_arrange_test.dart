import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/models/home_row.dart';
import 'package:moonfin/data/models/media_bar_slide_item.dart';
import 'package:moonfin/ui/screens/home/home_arrange.dart';

HomeRow _row(String id, {HomeRowType type = HomeRowType.pluginDynamic}) =>
    HomeRow(id: id, title: id, rowType: type);

List<String> _ids(List<HomeRow> rows) => [for (final r in rows) r.id];

void main() {
  final tuesdayNoon = DateTime(2026, 12, 15, 12);
  final tuesdayEvening = DateTime(2026, 12, 15, 21);
  final saturdayAfternoon = DateTime(2026, 12, 19, 15);
  final rows = [
    _row('resume', type: HomeRowType.resume),
    _row('a'),
    _row('vjod_tv_now'),
    _row('b'),
    _row('vjod_replay'),
    _row('family_night'),
    _row('vjod_sport_live'),
  ];

  test('le soir, la télé du moment passe juste sous Reprendre', () {
    final out = arrangeHomeRows(rows, now: tuesdayEvening, showAll: true);
    expect(_ids(out).take(4), ['resume', 'vjod_tv_now', 'vjod_sport_live', 'a']);
  });

  test('le midi, le replay remonte', () {
    final out = arrangeHomeRows(rows, now: tuesdayNoon, showAll: true);
    expect(_ids(out).take(2), ['resume', 'vjod_replay']);
  });

  test('le week-end en journée, sport et famille remontent', () {
    final out = arrangeHomeRows(rows, now: saturdayAfternoon, showAll: true);
    expect(_ids(out).take(4), ['resume', 'vjod_sport_live', 'family_night', 'vjod_tv_now']);
  });

  test('une rangée masquée disparaît', () {
    final out = arrangeHomeRows(rows, now: tuesdayEvening, hidden: {'a'}, showAll: true);
    expect(_ids(out).contains('a'), isFalse);
  });

  test('l’ordre choisi prime sur l’heure, toutes les rangées comprises', () {
    final order = ['b', 'resume', 'a', 'vjod_tv_now', 'vjod_replay', 'family_night', 'vjod_sport_live'];
    final out = orderHomeRows(rows, now: tuesdayEvening, order: order);
    expect(_ids(out), order);
  });

  test('une nouvelle rangée garde sa place derrière sa voisine', () {
    final withNew = [...rows.take(2), _row('nouvelle'), ...rows.skip(2)];
    final order = ['b', 'resume', 'a', 'vjod_tv_now', 'vjod_replay', 'family_night', 'vjod_sport_live'];
    final out = orderHomeRows(withNew, now: tuesdayEvening, order: order);
    expect(_ids(out).take(5), ['b', 'resume', 'a', 'nouvelle', 'vjod_tv_now']);
  });

  test('une rangée qui n’existe plus est oubliée', () {
    final out = orderHomeRows(rows, now: tuesdayNoon, order: ['disparue', 'b']);
    expect(_ids(out).contains('disparue'), isFalse);
    expect(out.length, rows.length);
  });

  test('une rangée absente pendant un rangement garde sa place', () {
    // En tête, sinon derrière sa voisine d'avant, même absente elle aussi.
    expect(withAbsentRows(['a', 'c', 'b'], ['s', 'a', 'b', 'c']), ['s', 'a', 'c', 'b']);
    expect(withAbsentRows(['b', 'a'], ['a', 'x', 'y', 'b']), ['b', 'a', 'x', 'y']);
    expect(withAbsentRows(['a', 'b'], const []), ['a', 'b']);
  });

  test('au-delà de huit rangées, le reste attend derrière « Plus d’idées »', () {
    final many = [for (var i = 0; i < 12; i++) _row('r$i')];
    final out = arrangeHomeRows(many, now: tuesdayNoon);
    expect(out.length, homeIdeasShown + 1);
    final more = out.last;
    expect(more.id, homeMoreRowId);
    expect(more.items.first.id, homeMoreIdeas);
    expect(more.items.first.rawData['VjodWhy'], '4 rangées de plus');
    final open = arrangeHomeRows(many, now: tuesdayNoon, showAll: true);
    expect(open.length, 13, reason: 'tout déplié, plus « Ranger l’Accueil »');
    expect(open.last.items.single.id, homeArrangeId);
  });

  test('un Accueil vide reste vide', () {
    expect(arrangeHomeRows(const [], now: tuesdayNoon), isEmpty);
  });

  test('quand la bannière porte la seule rangée, « Ranger l’Accueil » reste', () {
    final out = arrangeHomeRows(const [], now: tuesdayNoon, bannerHolds: true);
    expect(out.single.items.single.id, homeArrangeId);
  });

  group('« Aussi pour ce soir »', () {
    MediaBarSlideItem idea(String id, {String type = 'Movie', String? role = MediaBarSlideItem.rolePick}) =>
        MediaBarSlideItem(
          itemId: id,
          serverId: role == MediaBarSlideItem.roleRequest ? 'seerr' : 'maison',
          title: id,
          itemType: type,
          genres: const ['Comédie'],
          runtime: const Duration(minutes: 95),
          tmdbId: '42',
          role: role,
        );

    test('les autres idées de la soirée, sans celle de « Ce soir » ni celle à reprendre', () {
      final row = alsoTonightRow([
        idea('film'),
        idea('série', type: 'Series'),
        idea('absent', role: MediaBarSlideItem.roleRequest),
        idea('autre'),
        idea('en cours', role: MediaBarSlideItem.roleResume),
      ])!;
      expect([for (final i in row.items) i.name], ['série', 'absent', 'autre']);
      expect(row.items[0].rawData['VjodWhy'], 'La bonne série');
      expect(row.items[1].rawData[homeAlsoRequestKey], isTrue);
      expect(row.items[1].tmdbId, '42', reason: 'sa fiche s’ouvre par ce numéro');
      expect(row.items[2].rawData['VjodWhy'], 'Comédie · 1 h 35');
      expect(row.items[2].rawData[homeAlsoRequestKey], isNull);
    });

    test('rien quand la bannière montre autre chose que la soirée, ou une seule idée', () {
      expect(alsoTonightRow([idea('a', role: null), idea('b', role: null)]), isNull);
      expect(alsoTonightRow([idea('a')]), isNull);
      expect(alsoTonightRow(const []), isNull);
    });

    test('elle passe sous Reprendre, avant ce qui remonte selon l’heure', () {
      final also = _row(homeAlsoTonightId);
      final out = arrangeHomeRows(withAlsoTonight(rows, also), now: tuesdayEvening, showAll: true);
      expect(_ids(out).take(4), ['resume', homeAlsoTonightId, 'vjod_tv_now', 'vjod_sport_live']);
      final alone = arrangeHomeRows(withAlsoTonight(rows.sublist(1), also), now: tuesdayEvening, showAll: true);
      expect(_ids(alone).take(2), [homeAlsoTonightId, 'vjod_tv_now']);
    });
  });

  test('la bannière porte Reprendre, sinon les idées, jamais une rangée masquée ou vide', () {
    HomeRow full(String id, {bool loading = false}) => HomeRow(
      id: id,
      title: id,
      rowType: HomeRowType.pluginDynamic,
      isLoading: loading,
      items: loading ? const [] : [AggregatedItem(id: id, serverId: 's', rawData: const {})],
    );
    final both = [full('a'), full('resume'), full(homeAlsoTonightId)];
    expect(homeBannerRow(both)?.id, 'resume');
    expect(homeBannerRow(both, hidden: {'resume'})?.id, homeAlsoTonightId);
    expect(homeBannerRow(both, hidden: {'resume', homeAlsoTonightId}), isNull);
    expect(homeBannerRow([_row('resume'), full(homeAlsoTonightId)])?.id, homeAlsoTonightId);
    expect(homeBannerRow([full('resume', loading: true)])?.id, 'resume', reason: 'elle arrive');
    expect(homeBannerRow([full('a')]), isNull);
  });
}
