/// La recherche des réglages, avec les mots de tous les jours : « gros texte »
/// trouve « Taille des sous-titres », « heure » trouve l'horloge.
library;

import 'accent_folding.dart';

/// Le mot qu'on tape, et comment le réglage s'appelle vraiment.
const Map<String, List<String>> settingsEverydayWords = {
  'gros': ['taille'],
  'grand': ['taille'],
  'petit': ['taille'],
  'ecriture': ['taille'],
  'texte': ['taille', 'sous titres'],
  'heure': ['horloge'],
  'enfant': ['parental', 'pin', 'mode enfants'],
  'code': ['pin'],
  'lent': ['performance'],
  'lenteur': ['performance'],
  'rame': ['performance'],
  'saccade': ['decodage', 'frequence'],
  'noir': ['oled', 'bandes noires'],
  'bord': ['bandes noires'],
  'nuit': ['mode nuit'],
  'fort': ['mode nuit'],
  'bruit': ['mode nuit'],
  'voix': ['mode nuit', 'audiodescription'],
  'son': ['audio', 'volume', 'mode nuit'],
  'volume': ['audio', 'mode nuit'],
  'entend': ['audio', 'mode nuit', 'sme'],
  'chaine': ['chaines', 'direct'],
  'iptv': ['chaines'],
  'demander': ['demandes'],
  'police': ['taille des sous titres', 'personnalisation des sous titres'],
  'menu': ['barre de navigation'],
  'deconnexion': ['compte'],
  'mise': ['mises a jour', 'a propos'],
  'version': ['a propos'],
  'pub': ['segments'],
  'publicite': ['segments'],
  'generique': ['segments'],
  'intro': ['segments'],
  'place': ['stockage', 'cache'],
  'memoire': ['stockage', 'cache'],
  'wifi': ['wi fi'],
  'bug': ['signaler'],
  'panne': ['signaler'],
  'probleme': ['signaler'],
  'ami': ['amis', 'syncplay'],
  'malentendant': ['sme'],
  'image': ['zoom', 'resolution'],
  'flou': ['resolution', 'debit'],
  'allure': ['style de l interface', 'ambiance'],
  'couleur': ['theme', 'ambiance'],
  'manette': ['manette'],
};

/// Les petits mots qui n'aident pas à chercher.
const _ignored = {
  'a', 'au', 'aux', 'ca', 'ce', 'd', 'dans', 'de', 'des', 'du', 'en', 'est', 'et',
  'l', 'la', 'le', 'les', 'ma', 'mes', 'mon', 'par', 'pas', 'plus', 'pour',
  'sa', 'ses', 'sur', 'the', 'trop', 'un', 'une',
};

final _separators = RegExp(r'[^\p{L}\p{N}.+]+', unicode: true);

/// En minuscules, sans accent, les mots séparés par une espace, avec une
/// espace devant : « Wi‑Fi » devient « ␣wi fi ».
String settingsFold(String text) =>
    ' ${foldForSearch(text).replaceAll(_separators, ' ').trim()}';

/// Chaque mot tapé, avec ses équivalents.
class SettingsQuery {
  final String whole;
  final List<({String typed, List<String> meant})> words;

  const SettingsQuery._(this.whole, this.words);

  factory SettingsQuery(String query) {
    final whole = settingsFold(query).trim();
    final all = [for (final w in whole.split(' ')) if (w.isNotEmpty) w];
    final useful = [for (final w in all) if (!_ignored.contains(w)) w];
    // « plus » tout seul reste une vraie recherche.
    return SettingsQuery._(whole, [
      for (final w in useful.isEmpty ? all : useful) (typed: w, meant: _meant(w)),
    ]);
  }

  static List<String> _meant(String typed) {
    final out = <String>{};
    for (final MapEntry(key: word, value: names) in settingsEverydayWords.entries) {
      final same =
          typed == word ||
          // « grande », « saccades »…
          (typed.startsWith(word) &&
              const {'s', 'e', 'es', 'x', 'r'}.contains(typed.substring(word.length))) ||
          // … et le mot pas encore fini.
          (typed.length > 2 && word.startsWith(typed));
      if (same) out.addAll(names);
    }
    return [...out];
  }

  bool get isEmpty => words.isEmpty;

  /// Combien des mots tapés ce réglage reconnaît, et avec quelle force.
  /// [title] et [haystack] viennent de [settingsFold]. `matched` à 0 : rien.
  ({int matched, int score}) rate({required String title, required String haystack}) {
    var matched = 0, score = 0;
    for (final (:typed, :meant) in words) {
      // En début de mot : « son » n'est pas dans « saisonnier ». Au pluriel
      // ou au singulier.
      final needle = ' ${typed.length > 3 && typed.endsWith('s') ? typed.substring(0, typed.length - 1) : typed}';
      final inTitle = title.contains(needle);
      final meantInTitle = meant.where((m) => title.contains(' $m')).length;
      final found =
          inTitle ||
          meantInTitle > 0 ||
          haystack.contains(needle) ||
          meant.any((m) => haystack.contains(' $m'));
      if (!found) continue;
      matched++;
      score += (inTitle ? 3 : 0) + meantInTitle * 2;
      // « le son » : la page « Audio » avant ses réglages un par un.
      if (meant.any((m) => title == ' $m')) score += 10;
    }
    if (matched > 0 && whole.isNotEmpty) {
      if (title.startsWith(' $whole')) {
        score += 40;
      } else if (title.contains(' $whole')) {
        score += 20;
      }
    }
    return (matched: matched, score: score);
  }
}

/// [entries] rangées pour [query] : ceux qui reconnaissent tous les mots, et
/// s'il n'y en a aucun, ceux qui en reconnaissent le plus. À égalité, l'ordre
/// des réglages est gardé.
List<T> rankSettings<T>(
  Iterable<T> entries,
  String query, {
  required String Function(T) title,
  required String Function(T) haystack,
  int limit = 30,
}) {
  final q = SettingsQuery(query);
  if (q.isEmpty) return const [];
  final found = <({int matched, int score, int order, T entry})>[];
  var order = 0, best = 0;
  for (final e in entries) {
    final r = q.rate(title: title(e), haystack: haystack(e));
    if (r.matched > best) best = r.matched;
    if (r.matched > 0) {
      found.add((matched: r.matched, score: r.score, order: order, entry: e));
    }
    order++;
  }
  final kept = [for (final f in found) if (f.matched == best) f]
    ..sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      return byScore != 0 ? byScore : a.order.compareTo(b.order);
    });
  return [for (final f in kept.take(limit)) f.entry];
}
