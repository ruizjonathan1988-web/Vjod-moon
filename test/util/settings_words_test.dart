import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/settings_words.dart';

void main() {
  const settings = [
    'Taille des sous-titres',
    'Taille de l\'interface utilisateur',
    'Affichage de l’horloge',
    'Mode OLED',
    'Rogner les bandes noires',
    'Mode nuit',
    'Langue audio par défaut',
    'Contrôle parental',
    'Activer le code PIN',
    'Téléchargements Wi‑Fi uniquement',
    'Codec audio de secours',
  ];
  List<String> find(String q) => rankSettings(
    settings,
    q,
    title: settingsFold,
    haystack: settingsFold,
  );

  test('les mots de tous les jours trouvent le vrai nom du réglage', () {
    expect(find('gros texte').first, 'Taille des sous-titres');
    expect(find('heure'), ['Affichage de l’horloge']);
    expect(find('enfants'), containsAll(['Contrôle parental', 'Activer le code PIN']));
    expect(find('noir'), containsAll(['Mode OLED', 'Rogner les bandes noires']));
    expect(find('trop fort'), ['Mode nuit']);
    expect(find('wifi'), ['Téléchargements Wi‑Fi uniquement']);
  });

  test('accents et majuscules ne comptent pas, un mot commencé suffit', () {
    expect(find('CONTROLE'), ['Contrôle parental']);
    expect(find('defaut'), ['Langue audio par défaut']);
    expect(find('heu'), ['Affichage de l’horloge']);
  });

  test('« codec » n\'est pas « code »', () {
    expect(find('codec'), ['Codec audio de secours']);
  });

  test('le titre exact passe devant', () {
    expect(find('mode nuit').first, 'Mode nuit');
    expect(find('taille').take(2), settings.take(2));
  });

  test('un petit mot n\'est pas cherché au milieu des autres', () {
    List<String> among(String q) => rankSettings(
      ['Effets saisonniers', 'Personnalisation des sous-titres', 'Audio', 'Toujours s\'authentifier'],
      q,
      title: settingsFold,
      haystack: settingsFold,
    );
    expect(among('son'), ['Audio']);
    expect(among('baisser le son'), ['Audio']);
    expect(among('jour'), isEmpty);
  });

  test('un mot inconnu n\'efface pas ce que l\'autre trouve', () {
    expect(find('horloge bleutée'), ['Affichage de l’horloge']);
  });

  test('rien à ce nom, ou rien de tapé', () {
    expect(find('zzz'), isEmpty);
    expect(find('  '), isEmpty);
    expect(find('?!'), isEmpty);
  });
}
