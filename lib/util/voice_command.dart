/// VJOD 5.x : « Ok Google, mets Coco ».
///
/// Comprend une phrase dite à voix haute (Assistant Google sur le téléphone,
/// ou le micro de la recherche VJOD sur la box) et en tire le titre cherché.
/// Si la phrase demande de lancer (« mets », « lance », « regarde »…), VJOD
/// lance le titre quand il le trouve sans hésitation.
class VoiceCommand {
  /// Le titre cherché, débarrassé des mots de commande.
  final String query;

  /// Vrai quand la phrase demande de lancer le titre.
  final bool play;

  const VoiceCommand(this.query, {required this.play});

  /// Ce que VJOD lance directement : films, séries (prochain épisode) et
  /// vidéos. Le reste (acteurs, chaînes…) reste dans la liste.
  static const launchableTypes = <String>{'Movie', 'Series', 'Video'};

  // Du plus long au plus court : « je veux regarder » avant « regarder ».
  static const _verbs = <String>[
    'est ce que tu peux mettre',
    'tu peux mettre',
    'peux tu mettre',
    'je voudrais regarder',
    'je voudrais voir',
    'je veux regarder',
    'je veux voir',
    'on regarde',
    'regardons',
    'mets moi',
    'met moi',
    'mettre',
    'mets',
    'met',
    'lance moi',
    'lancer',
    'lance',
    'joue',
    'jouer',
    'regarder',
    'regarde',
    'play',
    'demarre',
    'demarrer',
    'reprends',
    'reprendre',
  ];

  static const _kinds = <String>[
    'le dessin anime',
    'les dessins animes',
    'le dessin anime de',
    'le film',
    'le documentaire',
    'la serie',
    'l episode',
    'le prochain episode de',
    'la suite de',
    'un film',
    'une serie',
  ];

  static const _tails = <String>[
    'sur vjod',
    'dans vjod',
    'avec vjod',
    'sur la tele',
    'sur la television',
    'sur la box',
    's il te plait',
    's il vous plait',
    'stp',
    'svp',
  ];

  /// Lit une phrase. [forcePlay] vient d'Android quand l'Assistant a demandé
  /// une lecture (« Ok Google, mets Coco sur VJOD »). Renvoie null si la
  /// phrase ne contient pas de titre.
  static VoiceCommand? parse(String? sentence, {bool forcePlay = false}) {
    if (sentence == null) return null;
    var words = _cleanSpaces(sentence);
    if (words.isEmpty) return null;
    var play = forcePlay;

    String lower() => normalize(words);

    // « Ok Google », « Hey Google » au début.
    for (final hey in const ['ok google', 'okay google', 'hey google', 'dis google']) {
      if (lower().startsWith('$hey ') || lower() == hey) {
        words = _dropWords(words, hey.split(' ').length);
      }
    }

    final verb = _matchPrefix(lower(), _verbs);
    if (verb != null) {
      play = true;
      words = _dropWords(words, verb.split(' ').length);
    }

    final kind = _matchPrefix(lower(), _kinds);
    if (kind != null) {
      words = _dropWords(words, kind.split(' ').length);
    }

    var changed = true;
    while (changed) {
      changed = false;
      final l = lower();
      for (final tail in _tails) {
        if (l.endsWith(' $tail') || l == tail) {
          words = _dropLastWords(words, tail.split(' ').length);
          changed = true;
          break;
        }
      }
    }

    words = words.replaceAll(RegExp(r'''^[\s,.!?'"«»]+|[\s,.!?'"«»]+$'''), '');
    if (words.isEmpty) return null;
    return VoiceCommand(words, play: play);
  }

  /// Choisit le bon titre parmi les résultats de la recherche. Renvoie
  /// l'indice du titre à lancer, ou null quand VJOD doit laisser choisir.
  ///
  /// Règles : un seul titre dont le nom correspond exactement (accents,
  /// majuscules et ponctuation ignorés) gagne ; à défaut, un seul résultat
  /// qui commence par la phrase ; à défaut, un seul résultat tout court.
  static int? pickBest(String query, List<String> titles) {
    if (titles.isEmpty) return null;
    final q = normalize(query);
    if (q.isEmpty) return null;
    final exact = <int>[];
    final starts = <int>[];
    for (var i = 0; i < titles.length; i++) {
      final t = normalize(titles[i]);
      final bare = _withoutArticle(t);
      if (t == q || bare == _withoutArticle(q)) {
        exact.add(i);
      } else if (t.startsWith('$q ') || bare.startsWith('${_withoutArticle(q)} ')) {
        starts.add(i);
      }
    }
    if (exact.length == 1) return exact.first;
    if (exact.length > 1) return null;
    if (starts.length == 1) return starts.first;
    if (titles.length == 1) return 0;
    return null;
  }

  /// Minuscules, sans accents ni ponctuation, espaces simples.
  static String normalize(String text) {
    const from = 'àâäáãåçéèêëíìîïñóòôöõúùûüýÿœæ';
    const to = 'aaaaaaceeeeiiiinooooouuuuyyoa';
    final buffer = StringBuffer();
    for (final rune in text.toLowerCase().runes) {
      final ch = String.fromCharCode(rune);
      final i = from.indexOf(ch);
      if (ch == 'œ') {
        buffer.write('oe');
      } else if (ch == 'æ') {
        buffer.write('ae');
      } else if (i >= 0) {
        buffer.write(to[i]);
      } else if (RegExp(r'[a-z0-9]').hasMatch(ch)) {
        buffer.write(ch);
      } else {
        buffer.write(' ');
      }
    }
    return _cleanSpaces(buffer.toString());
  }

  static String _withoutArticle(String normalized) => normalized.replaceFirst(
        RegExp(r'^(le|la|les|l|un|une|the) '),
        '',
      );

  static String _cleanSpaces(String s) =>
      s.trim().replaceAll(RegExp(r'\s+'), ' ');

  static String? _matchPrefix(String normalized, List<String> prefixes) {
    final sorted = [...prefixes]..sort((a, b) => b.length.compareTo(a.length));
    for (final p in sorted) {
      if (normalized.startsWith('$p ')) return p;
    }
    return null;
  }

  /// Enlève les [count] premiers mots « normalisés » de [text] en gardant
  /// l'écriture d'origine du reste (majuscules, accents).
  static String _dropWords(String text, int count) {
    var rest = text;
    for (var n = 0; n < count; n++) {
      rest = rest.replaceFirst(RegExp(r'''^[\s,.!?'’"«»-]*[^\s'’,.!?-]+['’]?'''), '');
    }
    return rest.replaceFirst(RegExp(r'''^[\s,.!?'’"«»-]+'''), '');
  }

  static String _dropLastWords(String text, int count) {
    var rest = text;
    for (var n = 0; n < count; n++) {
      rest = rest.replaceFirst(RegExp(r'''['’]?[^\s'’,.!?-]+[\s,.!?'’"«»-]*$'''), '');
    }
    return rest.replaceFirst(RegExp(r'''[\s,.!?'’"«»-]+$'''), '');
  }
}
