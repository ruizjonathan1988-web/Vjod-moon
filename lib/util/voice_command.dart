import '../data/services/vjod/french_channels.dart';

/// Ce que la phrase désigne, quand elle le dit : « le film Coco », « la
/// chaîne 12 », « joue à Sonic ».
enum VoiceKind { any, video, channel, game }

/// Une chaîne parmi lesquelles choisir.
typedef VoiceChannel = ({String name, int number, String country});

/// Un jeu parmi lesquels choisir ; [consoles] : les noms de sa console.
typedef VoiceGame = ({String title, List<String> consoles});

/// La réponse de [VoiceCommand.choose] : lancer [index] dans la liste de
/// [kind], attendre une source qui n'a pas répondu, ou laisser choisir.
class VoiceDecision {
  final VoiceKind? kind;
  final int index;
  final bool wait;

  const VoiceDecision.launch(VoiceKind this.kind, this.index) : wait = false;
  const VoiceDecision.waiting() : kind = null, index = -1, wait = true;
  const VoiceDecision.letChoose() : kind = null, index = -1, wait = false;
}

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

  /// Film ou série, chaîne ou jeu, quand la phrase le précise.
  final VoiceKind kind;

  /// La console demandée (« Tetris sur Game Boy »), sous la forme de
  /// [_consoles], ou null.
  final String? console;

  /// Vrai quand la phrase demande seulement de chercher (« cherche Coco »).
  final bool searchOnly;

  /// Le même titre avec le « moi » ou le « nous » qu'on a pris pour la
  /// commande : « mets Nous finirons ensemble ». Null sinon.
  final String? longerQuery;

  const VoiceCommand(
    this.query, {
    required this.play,
    this.kind = VoiceKind.any,
    this.console,
    this.searchOnly = false,
    this.longerQuery,
  });

  /// Ce que VJOD lance directement : films, séries (prochain épisode) et
  /// vidéos. Le reste (acteurs, chaînes…) reste dans la liste.
  static const launchableTypes = <String>{'Movie', 'Series', 'Video'};

  // Du plus long au plus court : « je veux regarder » avant « regarder ».
  static const _verbs = <String>[
    'est ce que tu peux mettre',
    'tu peux mettre',
    'peux tu mettre',
    'est ce que tu peux me mettre',
    'tu peux me mettre',
    'peux tu me mettre',
    'tu peux lancer',
    'peux tu lancer',
    'j aimerais regarder',
    'j aimerais voir',
    'je voudrais regarder',
    'je voudrais voir',
    'je veux regarder',
    'je veux voir',
    'on regarde',
    'regardons',
    'mets moi',
    'met moi',
    'mets nous',
    'remets moi',
    'remets nous',
    'remets',
    'allume',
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

  // Pas « recherche » : « Recherche Susan désespérément » est un film.
  static const _searchVerbs = <String>['cherche moi', 'cherche', 'trouve moi', 'trouve'];

  static const _kinds = <String>[
    'le dessin anime',
    'les dessins animes',
    'le dessin anime de',
    'le film',
    'le documentaire',
    'la serie',
    'l episode',
    'le prochain episode de',
    'l episode suivant de',
    'la suite de',
    'un film',
    'une serie',
  ];

  static const _gameVerbs = <String>[
    'je veux jouer a',
    'je veux jouer au',
    'je voudrais jouer a',
    'je voudrais jouer au',
    'on joue a',
    'on joue au',
    'jouons a',
    'jouons au',
    'jouer a',
    'jouer au',
    'jouer aux',
    'joue a',
    'joue au',
    'joue aux',
    'fais une partie de',
    'lance une partie de',
  ];

  static const _channelVerbs = <String>[
    'zappe sur',
    'passe sur',
    'va sur',
    'mets toi sur',
  ];

  static const _gameKinds = <String>['le jeu', 'le jeu video', 'un jeu'];
  static const _channelKinds = <String>['la chaine', 'chaine'];

  // « Le Jeu de la dame », « Un jeu d'enfant » sont des titres.
  static final _titleGoesOn = RegExp(r'^(de|du|des|d|en) ');

  /// Les chaînes qu'on nomme par leur numéro ou qu'on épelle.
  static const _spokenChannels = <String, String>{
    'la une': 'TF1',
    'la 1': 'TF1',
    'tf un': 'TF1',
    'la deux': 'France 2',
    'la 2': 'France 2',
    'france deux': 'France 2',
    'la trois': 'France 3',
    'la 3': 'France 3',
    'france trois': 'France 3',
    'france quatre': 'France 4',
    'la cinq': 'France 5',
    'la 5': 'France 5',
    'france cinq': 'France 5',
    'la six': 'M6',
    'la 6': 'M6',
    'm six': 'M6',
    'la sept': 'Arte',
    'la 7': 'Arte',
    'canal plus': 'Canal+',
  };

  /// Les consoles telles qu'on les dit, vers le nom sans espaces de leur
  /// étiquette dans VJOD.
  static const _consoles = <String, String>{
    'nes': 'nes',
    'super nintendo': 'supernintendo',
    'super nes': 'supernintendo',
    'snes': 'supernintendo',
    'nintendo 64': 'nintendo64',
    'n64': 'nintendo64',
    'gamecube': 'gamecube',
    'game cube': 'gamecube',
    'game boy': 'gameboy',
    'gameboy': 'gameboy',
    'game boy color': 'gameboycolor',
    'gameboy color': 'gameboycolor',
    'game boy advance': 'gameboyadvance',
    'gameboy advance': 'gameboyadvance',
    'gba': 'gameboyadvance',
    'nintendo ds': 'nintendods',
    'ds': 'nintendods',
    'mega drive': 'megadrive',
    'megadrive': 'megadrive',
    'master system': 'mastersystem',
    'game gear': 'gamegear',
    'dreamcast': 'dreamcast',
    'playstation': 'playstation',
    'playstation 1': 'playstation',
    'ps1': 'playstation',
    'playstation 2': 'playstation2',
    'ps2': 'playstation2',
    'psp': 'psp',
    'arcade': 'arcade',
  };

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

    final search = _matchPrefix(lower(), _searchVerbs);
    if (search != null) {
      play = false;
      words = _dropWords(words, search.split(' ').length);
    }

    var kind = VoiceKind.any;
    // « cherche Joue-la comme Beckham » : après « cherche », tout est le titre.
    final verb = search != null
        ? null
        : _matchPrefix(lower(), const [..._verbs, ..._gameVerbs, ..._channelVerbs]);
    if (verb != null) {
      play = true;
      words = _dropWords(words, verb.split(' ').length);
      if (_gameVerbs.contains(verb)) {
        kind = VoiceKind.game;
        // « joue au jeu Sonic »
        if (lower().startsWith('jeu ')) words = _dropWords(words, 1);
      }
      if (_channelVerbs.contains(verb)) kind = VoiceKind.channel;
    }

    final said = _matchPrefix(lower(), const [..._kinds, ..._gameKinds, ..._channelKinds]);
    if (said != null) {
      final count = said.split(' ').length;
      if (_kinds.contains(said)) {
        kind = VoiceKind.video;
        words = _dropWords(words, count);
      } else if (!_titleGoesOn.hasMatch(lower().substring(said.length + 1))) {
        kind = _gameKinds.contains(said) ? VoiceKind.game : VoiceKind.channel;
        words = _dropWords(words, count);
      }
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

    String? console;
    if (kind == VoiceKind.any || kind == VoiceKind.game) {
      final match = RegExp(r'^.+ (?:sur|en) (?:la |le |l )?(.+)$').firstMatch(lower());
      console = _consoles[match?.group(1)];
      if (console != null) {
        kind = VoiceKind.game;
        final rest = RegExp(r' (?:sur|en) (?:la |le |l )?' + RegExp.escape(match!.group(1)!) + r'$');
        final kept = lower().replaceFirst(rest, '').split(' ').length;
        words = _dropLastWords(words, lower().split(' ').length - kept);
      }
    }

    if (play && (kind == VoiceKind.any || kind == VoiceKind.channel)) {
      final l = lower();
      final spoken = _spokenChannels[l];
      final number = RegExp(r'^la (\d{1,3})$').firstMatch(l);
      if (spoken != null) {
        words = spoken;
        kind = VoiceKind.channel;
      } else if (number != null) {
        words = number.group(1)!;
        kind = VoiceKind.channel;
      } else {
        words = words.replaceFirst(RegExp(r'^canal plus(?= )', caseSensitive: false), 'Canal+');
      }
    }
    return VoiceCommand(words, play: play, kind: kind, console: console,
        searchOnly: search != null,
        longerQuery: switch (verb?.split(' ').last) {
          final said? when said == 'moi' || said == 'nous' => '$said $words',
          _ => null,
        });
  }

  /// Décide quoi lancer. Une liste null n'a pas encore répondu ; avec
  /// [lastCall] on n'attend plus et on décide avec ce qu'on a.
  ///
  /// Sans précision dans la phrase, un film ou une série du nom exact passe
  /// d'abord, puis une chaîne, puis un jeu, puis un film au nom approchant.
  /// Dès qu'un nom exact est porté par plusieurs titres, on laisse choisir.
  VoiceDecision choose({
    List<String>? videos,
    List<VoiceChannel>? channels,
    List<VoiceGame>? games,
    bool lastCall = false,
  }) {
    final wantsVideo = kind == VoiceKind.any || kind == VoiceKind.video;
    final wantsChannel = kind == VoiceKind.any || kind == VoiceKind.channel;
    final wantsGame = kind == VoiceKind.any || kind == VoiceKind.game;

    if (wantsVideo) {
      if (videos == null && !lastCall) return const VoiceDecision.waiting();
      var exact = _exactTitles(query, videos ?? const []);
      if (exact.isEmpty && longerQuery != null) exact = _exactTitles(longerQuery!, videos ?? const []);
      if (exact.length > 1) return const VoiceDecision.letChoose();
      if (exact.length == 1) return VoiceDecision.launch(VoiceKind.video, exact.first);
    }
    if (wantsChannel) {
      if (channels == null && !lastCall) return const VoiceDecision.waiting();
      final index = _askedChannel(channels ?? const []);
      if (index != null) return VoiceDecision.launch(VoiceKind.channel, index);
    }
    if (wantsGame) {
      if (games == null && !lastCall) return const VoiceDecision.waiting();
      final index = pickGame(
        query,
        games ?? const [],
        console: console,
        exactOnly: kind != VoiceKind.game,
      );
      if (index != null) return VoiceDecision.launch(VoiceKind.game, index);
    }
    if (wantsVideo) {
      final index = pickBest(query, videos ?? const []);
      if (index != null) return VoiceDecision.launch(VoiceKind.video, index);
    }
    return const VoiceDecision.letChoose();
  }

  /// La chaîne demandée, aussi quand on dit « mets sur TF1 » ou « mets-moi sur
  /// la 2 ». Le « sur » ne s'enlève qu'ici, face aux vraies chaînes : « Sur
  /// écoute » et « Sur la route de Madison » sont des titres.
  int? _askedChannel(List<VoiceChannel> channels) {
    final named = pickChannel(
      query.replaceFirst(RegExp(r'^num[ée]ro ', caseSensitive: false), ''),
      channels,
      byNumber: kind == VoiceKind.channel,
    );
    if (named != null || !play) return named;
    final said = normalize(query);
    if (!said.startsWith('sur ')) return null;
    final rest = said.substring(4);
    final spoken = _spokenChannels[rest];
    if (spoken != null) return pickChannel(spoken, channels);
    final number = RegExp(r'^(?:la |la chaine |la chaine numero )?(\d{1,4})$').firstMatch(rest);
    if (number != null) return pickChannel(number.group(1)!, channels, byNumber: true);
    return pickChannel(rest, channels) ??
        (rest.startsWith('la chaine ') ? pickChannel(rest.substring(10), channels) : null);
  }

  /// La chaîne demandée : son nom exact (la française d'abord, puis le plus
  /// petit numéro), son numéro si [byNumber], ou la seule grande chaîne
  /// française dont le nom commence ainsi (« BFM » pour BFM TV). « La Chaîne
  /// Météo » se retrouve aussi quand la phrase a perdu « la chaîne ».
  static int? pickChannel(String query, List<VoiceChannel> channels, {bool byNumber = false}) {
    if (byNumber) {
      final number = int.tryParse(query.trim());
      if (number != null) {
        final i = channels.indexWhere((c) => c.number == number);
        return i < 0 ? null : i;
      }
    }
    final wanted = _channelKey(query);
    if (wanted.length < 2) return null;
    int? best, prefixed;
    final known = <String, int>{};
    for (var i = 0; i < channels.length; i++) {
      final key = _channelKey(channels[i].name);
      if (key == wanted) {
        if (best == null || _channelRank(channels[i]) < _channelRank(channels[best])) best = i;
      } else if (byNumber && key == 'chaine$wanted') {
        if (prefixed == null || _channelRank(channels[i]) < _channelRank(channels[prefixed])) prefixed = i;
      } else if (key.startsWith(wanted) && frenchChannelRank(channels[i].name) != null) {
        known.putIfAbsent(key, () => i);
      }
    }
    return best ?? prefixed ?? (known.length == 1 ? known.values.first : null);
  }

  static int _channelRank(VoiceChannel c) {
    final french = c.country.isEmpty || c.country.toLowerCase() == 'fr';
    return (french ? 0 : 1000000) + (c.number > 0 ? c.number : 999999);
  }

  /// « L'Équipe » et « equipe », « beIN Sport 1 » et « beIN SPORTS 1 »,
  /// « Canal plus » et « Canal+ » donnent la même clé.
  static String _channelKey(String name) =>
      _withoutArticle(normalize(bareChannelName(name).replaceAll('+', ' plus ')))
          .split(' ')
          .map((w) => w.length > 3 && w.endsWith('s') ? w.substring(0, w.length - 1) : w)
          .join();

  /// Le jeu demandé. Le même jeu en plusieurs versions sur une console
  /// (Europe, USA…) n'est pas une hésitation ; sur deux consoles, si.
  static int? pickGame(
    String query,
    List<VoiceGame> games, {
    String? console,
    bool exactOnly = false,
  }) {
    final kept = <int>[
      for (var i = 0; i < games.length; i++)
        if (console == null ||
            games[i].consoles.any((c) => normalize(c).replaceAll(' ', '') == console))
          i,
    ];
    final titles = [
      for (final i in kept) games[i].title.replaceAll(RegExp(r'\([^)]*\)|\[[^\]]*\]'), ' ').trim(),
    ];
    final exact = _exactTitles(query, titles);
    if (exact.isNotEmpty) {
      String consoleOf(int i) {
        final names = games[kept[i]].consoles;
        return names.isEmpty ? '' : normalize(names.first);
      }

      final first = exact.first;
      return exact.every((i) => consoleOf(i) == consoleOf(first)) ? kept[first] : null;
    }
    if (exactOnly) return null;
    final index = pickBest(query, titles);
    return index == null ? null : kept[index];
  }

  static List<int> _exactTitles(String query, List<String> titles) {
    final q = _withoutArticle(normalize(query));
    if (q.isEmpty) return const [];
    return [
      for (var i = 0; i < titles.length; i++)
        if (_withoutArticle(normalize(titles[i])) == q) i,
    ];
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
