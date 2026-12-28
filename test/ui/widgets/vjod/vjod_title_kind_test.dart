// L'Accueil habille ses titres comme leurs onglets : cadre du film, coffret de
// la série, coque du jeu, et leur couleur une fois choisis seulement.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/services/vjod/vjod_collections.dart' show vjodFilterType;
import 'package:moonfin/ui/widgets/bounded_network_image.dart';
import 'package:moonfin/ui/widgets/games/game_cartridge.dart';
import 'package:moonfin/ui/widgets/games/vjod_game_art.dart';
import 'package:moonfin/ui/widgets/media_card.dart';
import 'package:moonfin/ui/widgets/modern_row.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_title_kind.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_wide_card.dart';

AggregatedItem _item(String type, [Map<String, dynamic> more = const {}]) =>
    AggregatedItem(id: 'x', serverId: 's', rawData: {'Name': 'Un titre', 'Type': type, ...more});

const _game = {'kind': 'game', 'route': '/game/a/b', 'poster': '', 'system': 'megadrive'};

Widget _app(Widget child, {TextScaler scaler = TextScaler.noScaling}) => MaterialApp(
  home: MediaQuery(
    data: MediaQueryData(textScaler: scaler),
    child: Scaffold(body: Align(alignment: Alignment.topLeft, child: child)),
  ),
);

void main() {
  test('chaque titre a son genre, et ce qui n’en est pas un n’en a pas', () {
    expect(VjodTitleKind.of(_item('Movie')), VjodTitleKind.film);
    for (final t in ['Series', 'Season', 'Episode', 'tv']) {
      expect(VjodTitleKind.of(_item(t)), VjodTitleKind.series, reason: t);
    }
    expect(VjodTitleKind.of(_item('Folder', {'IptvResume': _game})), VjodTitleKind.game);
    expect(VjodTitleKind.of(_item('Folder', {'IptvResume': {'kind': 'replay'}})), isNull);
    for (final t in ['Folder', 'Genre', 'Person', 'BoxSet', 'MusicAlbum', 'TvChannel']) {
      expect(VjodTitleKind.of(_item(t)), isNull, reason: t);
    }
  });

  test('la tablette attend une rangée de séries, sans rien d’autre', () {
    expect(VjodTitleKind.allSeries([_item('Series'), _item('Series')]), isTrue);
    expect(VjodTitleKind.allSeries([_item('Series'), _item('Movie')]), isFalse);
    expect(VjodTitleKind.allSeries([_item('Genre'), _item('Series')]), isFalse);
    expect(VjodTitleKind.allSeries([]), isFalse);
    final seeAll = _item('Folder', {'FilterType': vjodFilterType});
    expect(VjodTitleKind.allSeries([_item('Series'), seeAll]), isTrue);
    expect(VjodTitleKind.allSeries([seeAll]), isFalse);
  });

  test('la souris et la sélection n’écrivent pas deux résumés l’un sur l’autre', () {
    final expansion = ModernCardExpansion();
    expect(expansion.showsDetails('s:a:3'), isTrue);
    expansion.hoveredKey.value = 's:b:3';
    expect(expansion.showsDetails('s:a:3'), isFalse);
    expect(expansion.showsDetails('s:b:3'), isTrue);
    expect(expansion.showsDetails('s:a:4'), isTrue, reason: 'une autre rangée');
  });

  testWidgets('la sélection qui bouge fait oublier la souris', (tester) async {
    final expansion = ModernCardExpansion();
    expansion.hoveredKey.value = 's:b:3';
    expansion.forgetHover();
    expect(expansion.hoveredKey.value, 's:b:3', reason: 'pas pendant une construction');
    await tester.pump();
    expect(expansion.showsDetails('s:a:3'), isTrue);
    expansion.hoveredKey.value = 's:b:3';
    expansion.forgetHover();
    expansion.dispose();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  Widget card(VjodTitleKind? kind, {required bool chosen, double plank = 0, double ratio = 2 / 3}) =>
      _app(
        MediaCard(
          title: 'Un titre',
          subtitle: '2024',
          imageUrl: 'http://ici/affiche.jpg',
          width: 120,
          aspectRatio: ratio,
          itemType: 'Movie',
          externalIsFocused: chosen,
          kind: kind,
          plankScale: plank,
          onTap: () {},
        ),
      );

  Finder key(String k) => find.byKey(ValueKey(k));

  testWidgets('le film a son cadre, et sa lumière dorée une fois choisi', (tester) async {
    await tester.pumpWidget(card(VjodTitleKind.film, chosen: false));
    expect(key('cadre'), findsOneWidget);
    expect(key('filet'), findsNothing);
    expect(find.byType(VjodTitleHalo), findsNothing);
    expect(find.byType(VjodSpines), findsNothing);
    final size = tester.getSize(find.byType(MediaCard));
    final image = tester.element(find.byType(BoundedNetworkImage));

    await tester.pumpWidget(card(VjodTitleKind.film, chosen: true));
    expect(key('filet'), findsOneWidget);
    expect(find.byType(VjodTitleHalo), findsOneWidget);
    expect(tester.getSize(find.byType(MediaCard)), size);
    expect(tester.element(find.byType(BoundedNetworkImage)), same(image), reason: 'affiche rechargée');
  });

  testWidgets('la série a son coffret, et sa réglette sur une tablette seulement', (tester) async {
    await tester.pumpWidget(card(VjodTitleKind.series, chosen: true));
    expect(find.byType(VjodSpines), findsOneWidget);
    expect(key('cadre'), findsNothing);
    expect(key('reglette'), findsNothing);
    final bare = tester.getSize(find.byType(MediaCard)).height;

    await tester.pumpWidget(card(VjodTitleKind.series, chosen: false, plank: 1.2));
    expect(key('reglette'), findsNothing);
    final onPlank = tester.getSize(find.byType(MediaCard)).height;
    expect(onPlank - bare, closeTo(MediaCard.plankRoom(1.2), 0.01));

    await tester.pumpWidget(card(VjodTitleKind.series, chosen: true, plank: 1.2));
    await tester.pumpAndSettle();
    expect(key('reglette'), findsOneWidget);
    expect(
      tester.getBottomLeft(key('reglette')).dy,
      lessThan(tester.getTopLeft(find.text('Un titre')).dy),
      reason: 'la réglette passe sur le titre',
    );
  });

  testWidgets('une carte sans genre reste ordinaire, une large prend la lumière seule', (tester) async {
    await tester.pumpWidget(card(null, chosen: true));
    expect(find.byType(VjodTitleHalo), findsNothing);
    expect(key('cadre'), findsNothing);
    await tester.pumpWidget(card(VjodTitleKind.film, chosen: true, ratio: 16 / 9));
    expect(find.byType(VjodTitleHalo), findsOneWidget);
    expect(key('cadre'), findsNothing);
    expect(key('filet'), findsNothing);
  });

  testWidgets('la lumière et le liseré du jeu suivent sa coque, sans être coupés', (tester) async {
    Widget game({required bool wide}) => _app(
      MediaCard(
        title: 'Un jeu',
        width: 120,
        aspectRatio: wide ? 16 / 9 : 2 / 3,
        externalIsFocused: true,
        kind: VjodTitleKind.game,
        gameArt: VjodGameArt(game: _game, wide: wide, lit: !wide),
        onTap: () {},
      ),
    );
    await tester.pumpWidget(game(wide: false));
    final shell = find.byType(GameCartridge), halo = find.byType(VjodTitleHalo);
    expect(tester.getCenter(halo), offsetMoreOrLessEquals(tester.getCenter(shell)));
    expect(tester.getSize(halo), tester.getSize(shell) + const Offset(2, 2) * VjodTitleHalo.reach);
    final clips = tester.widgetList<ClipRRect>(
      find.ancestor(of: find.byType(GameCartridge), matching: find.byType(ClipRRect)),
    );
    expect(clips.every((c) => c.clipBehavior == Clip.none), isTrue);

    await tester.pumpWidget(game(wide: true));
    expect(find.byType(GameCartridge), findsOneWidget, reason: 'large, il garde sa coque');
    expect(find.byType(VjodTitleHalo), findsOneWidget);
  });

  Color ring(WidgetTester tester) =>
      ((tester.widget<AnimatedContainer>(find.byType(AnimatedContainer)).decoration!
              as BoxDecoration)
          .boxShadow!)
          .first
          .color;

  testWidgets('la carte large prend la couleur du titre choisi', (tester) async {
    for (final kind in VjodTitleKind.values) {
      await tester.pumpWidget(
        _app(VjodWideFace(width: 240, scale: 0.9, title: 'Un titre', line: 'x', kind: kind, focused: true)),
      );
      expect(ring(tester), kind.color);
      expect(find.byType(VjodTitleHalo), findsOneWidget);
    }
    await tester.pumpWidget(
      _app(const VjodWideFace(width: 240, scale: 0.9, title: 'Une chaîne', focused: true)),
    );
    expect(ring(tester), isNot(isIn([for (final k in VjodTitleKind.values) k.color])));
    expect(find.byType(VjodTitleHalo), findsNothing);
  });

  testWidgets('un jeu montre la coque de sa console, et tient dans sa carte', (tester) async {
    for (final (system, shell) in [
      ('megadrive', GameShell.megaDrive),
      ('psp', GameShell.psp),
      ('gba', GameShell.gba),
      ('', GameShell.plain),
    ]) {
      for (final (wide, size) in [(true, const Size(240, 135)), (false, const Size(120, 180))]) {
        await tester.pumpWidget(
          _app(
            SizedBox.fromSize(
              size: size,
              child: VjodGameArt(game: {..._game, 'system': system}, wide: wide),
            ),
          ),
        );
        final it = find.byType(GameCartridge);
        expect(tester.widget<GameCartridge>(it).shell.name, shell.name);
        final box = tester.getRect(it);
        final card = tester.getRect(find.byType(VjodGameArt));
        expect(card.contains(box.topLeft) && box.bottom <= card.bottom + 0.01, isTrue);
        expect(box.width / box.height, closeTo(shell.ratio, 0.01));
      }
    }
  });

  testWidgets('une carte ancienne, sans console notée, ne plante pas', (tester) async {
    await tester.pumpWidget(
      _app(
        const SizedBox(
          width: 240,
          height: 135,
          child: VjodGameArt(game: {'kind': 'game', 'route': 'pas une adresse'}, wide: true),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.byType(GameCartridge), findsOneWidget);
  });
}
