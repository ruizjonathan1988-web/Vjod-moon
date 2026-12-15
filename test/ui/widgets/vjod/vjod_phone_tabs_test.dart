import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_phone_tabs.dart';
import 'package:moonfin/ui/widgets/vjod/vjod_widgets.dart';

VjodNavItem _t(String l) => VjodNavItem(label: l, onTap: () {});

void main() {
  const main = {'Accueil', 'Films', 'Séries', 'Direct'};

  test('quatre onglets dans la barre, le reste dans Plus', () {
    final r = splitPhoneTabs(
      [for (final l in ['Accueil', 'Films', 'Séries', 'Direct', 'Jeux', 'Sport', 'Explorer', 'Bientôt', 'En route']) _t(l)],
      main: main,
    );
    expect(r.bar.map((t) => t.label), ['Accueil', 'Films', 'Séries', 'Direct']);
    expect(r.more.map((t) => t.label), ['Jeux', 'Sport', 'Explorer', 'Bientôt', 'En route']);
  });

  test('un seul onglet en trop reste dans la barre', () {
    final r = splitPhoneTabs([_t('Accueil'), _t('Films'), _t('Sport')], main: main);
    expect(r.bar.map((t) => t.label), ['Accueil', 'Films', 'Sport']);
    expect(r.more, isEmpty);
  });

  test('les onglets écartés ne sont nulle part', () {
    final r = splitPhoneTabs([_t('Accueil'), _t('Replay'), _t('Sport'), _t('Jeux')], main: main, dropped: {'Replay'});
    expect(r.bar.map((t) => t.label), ['Accueil']);
    expect(r.more.map((t) => t.label), ['Sport', 'Jeux']);
  });
}
