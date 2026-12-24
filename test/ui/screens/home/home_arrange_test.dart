import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/models/home_row.dart';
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
}
