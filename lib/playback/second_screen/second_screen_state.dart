import '../../data/services/sport/match_stats.dart';
import '../../data/services/vjod/ma_tv_sports.dart';
import '../../data/services/vjod/soundtrack.dart';

/// « Le téléphone en 2e écran » : ce que la télé raconte au téléphone. La
/// partie sans réseau, testée sans appareil.

/// Quelqu'un de la distribution.
class SecondScreenPerson {
  const SecondScreenPerson({
    required this.name,
    this.role = '',
    this.image = '',
    this.guest = false,
  });

  final String name;
  final String role;
  final String image;

  /// Joue dans cet épisode seulement : montré en premier.
  final bool guest;
}

/// Ce qui se cherche une fois par titre.
class SecondScreenDetails {
  const SecondScreenDetails({this.people = const [], this.text = '', this.image = ''});

  final List<SecondScreenPerson> people;
  final String text;
  final String image;
}

/// Ce qui joue maintenant, lu dans le lecteur toutes les deux secondes.
class SecondScreenNow {
  const SecondScreenNow({
    required this.key,
    required this.title,
    this.subtitle = '',
    this.text = '',
    this.image = '',
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.playing = true,
    this.speed = 1,
    this.start,
    this.end,
    this.match,
  });

  /// Change avec le titre : la distribution se recharge.
  final String key;
  final String title;
  final String subtitle;
  final String text;
  final String image;
  final Duration position;
  final Duration duration;
  final bool playing;
  final double speed;

  /// Une émission en direct : ses heures, à la place de la position.
  final DateTime? start;
  final DateTime? end;

  /// Le match de la chaîne, déjà sans score s'il faut le cacher
  /// ([SportEvent.hidden]).
  final SportEvent? match;
}

/// Ce que le lecteur prête au 2e écran.
class SecondScreenSource {
  const SecondScreenSource({required this.read, this.details, this.music, this.stats});

  final SecondScreenNow? Function() read;

  /// La distribution du titre qui joue.
  final Future<SecondScreenDetails> Function()? details;

  /// La bande originale du titre qui joue, null si on n'en est pas sûr.
  final Future<Soundtrack?> Function()? music;

  /// Les stats d'un match, par son identifiant.
  final Future<MatchStats?> Function(String matchId)? stats;
}

/// Une image que le téléphone peut aller chercher lui-même. Une adresse qui
/// porte une clé ou un mot de passe ne sort jamais de la télé.
String secondScreenImage(String? url) {
  final uri = Uri.tryParse(url ?? '');
  if (uri == null || uri.host.isEmpty || uri.userInfo.isNotEmpty) return '';
  if (uri.scheme != 'https' && uri.scheme != 'http') return '';
  const secret = ['key', 'token', 'pass', 'pwd', 'auth', 'user', 'sig'];
  for (final name in uri.queryParameters.keys) {
    final n = name.toLowerCase();
    if (secret.any(n.contains)) return '';
  }
  return url!;
}

String _hour(DateTime t) => '${t.hour} h ${t.minute.toString().padLeft(2, '0')}';

Map<String, Object?> _matchJson(SportEvent m, MatchStats? stats) {
  final s = m.hidden ? null : stats;
  return {
    'home': m.home,
    'away': m.away,
    'comp': m.competition,
    'hidden': m.hidden,
    'clock': m.hidden ? '' : m.clockText,
    'live': m.live,
    'score': m.hidden ? '' : m.scoreText,
    'stats': [
      for (final x in s?.stats ?? const <MatchStat>[]) [x.label, x.home, x.away],
    ],
    'periods': [
      for (final (h, a) in s?.periods ?? const <(int, int)>[]) [h, a],
    ],
    'goals': [
      for (final g in s?.goals ?? const <MatchGoal>[]) [g.score, g.home ? m.home : m.away, _hour(g.at)],
    ],
  };
}

/// La page à montrer, sans la position (elle part à part, voir
/// [secondScreenTime]) : elle n'est renvoyée que si elle change.
Map<String, Object?> secondScreenPage(
  SecondScreenNow? now, {
  SecondScreenDetails details = const SecondScreenDetails(),
  Soundtrack? music,
  MatchStats? stats,
}) {
  if (now == null) return const {'idle': true};
  final match = now.match;
  final image = secondScreenImage(now.image);
  return {
    'title': now.title,
    'sub': now.subtitle,
    'text': now.text.isNotEmpty ? now.text : details.text,
    'image': image.isNotEmpty ? image : secondScreenImage(details.image),
    'people': [
      for (final p in details.people)
        {
          'n': p.name,
          if (p.role.isNotEmpty) 'r': p.role,
          if (secondScreenImage(p.image).isNotEmpty) 'i': p.image,
          if (p.guest) 'g': 1,
        },
    ],
    if (music != null)
      'music': {
        'album': music.album,
        'artist': music.artist,
        'link': music.link,
        'image': secondScreenImage(music.image),
        'tracks': [
          for (final t in music.tracks) [t.name, t.artist == music.artist ? '' : t.artist, secondScreenImage(t.preview)],
        ],
      },
    if (match != null) 'match': _matchJson(match, stats),
  };
}

/// Où en est la lecture, en millisecondes ; [clock] est l'heure de la télé
/// (celle du téléphone peut être décalée).
Map<String, Object?> secondScreenTime(SecondScreenNow? now, DateTime clock) {
  if (now == null) return const {};
  final start = now.start, end = now.end;
  if (start != null && end != null && end.isAfter(start)) {
    return {
      'p': clock.difference(start).inMilliseconds.clamp(0, end.difference(start).inMilliseconds),
      'd': end.difference(start).inMilliseconds,
      'v': 1,
      'from': _hour(start),
      'to': _hour(end),
    };
  }
  if (now.duration <= Duration.zero) return const {};
  return {
    'p': now.position.inMilliseconds.clamp(0, now.duration.inMilliseconds),
    'd': now.duration.inMilliseconds,
    'v': now.playing ? now.speed : 0,
  };
}

/// La distribution d'un titre du serveur : les invités de l'épisode d'abord,
/// puis les acteurs. Ni réalisateurs ni scénaristes, et personne en double.
List<SecondScreenPerson> secondScreenPeople(
  Iterable<Map<String, dynamic>> people, {
  Iterable<Map<String, dynamic>> episode = const [],
  required String? Function(String id, String tag) image,
  int limit = 30,
}) {
  final seen = <String>{};
  final out = <SecondScreenPerson>[];
  void add(Map<String, dynamic> p, {required bool guest}) {
    final name = p['Name']?.toString().trim() ?? '';
    if (name.isEmpty || !seen.add(name.toLowerCase())) return;
    final id = p['Id']?.toString() ?? '';
    final tag = p['PrimaryImageTag']?.toString() ?? '';
    out.add(SecondScreenPerson(
      name: name,
      role: p['Role']?.toString().trim() ?? '',
      image: id.isEmpty || tag.isEmpty ? '' : image(id, tag) ?? '',
      guest: guest,
    ));
  }

  for (final p in episode) {
    if (p['Type'] == 'GuestStar') add(p, guest: true);
  }
  for (final p in [...people, ...episode]) {
    if (p['Type'] == 'Actor') add(p, guest: false);
  }
  for (final p in people) {
    if (p['Type'] == 'GuestStar') add(p, guest: false);
  }
  return out.length > limit ? out.sublist(0, limit) : out;
}
