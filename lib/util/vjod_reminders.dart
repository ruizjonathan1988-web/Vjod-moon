/// VJOD 5.54 : les petits rappels de VJOD, sans réseau ni appareil, pour
/// pouvoir les tester.
library;

/// Le jour du mois où arrive le rappel de participation au serveur.
const int contributionDay = 10;

/// L'heure du rappel (heure du téléphone) : en fin de journée, pas au réveil.
const int contributionHour = 18;

/// Un message différent chaque mois (titre, texte), pour que le rappel reste
/// sympa et ne devienne pas un bruit qu'on ignore.
const List<(String, String)> contributionMessages = [
  ('🍿 Le serveur a faim !', 'Il passe à la caisse le 13. Une petite participation et il te sert films et séries tout le mois. Merci !'),
  ('📺 Toc toc, c’est le serveur', 'Mon loyer tombe le 13. Si tu peux glisser ta petite pièce d’ici là, je continue à tourner jour et nuit pour toi 😉'),
  ('🎬 Pause pub (la seule de VJOD)', 'Le serveur se paie le 13. Ta petite participation garde VJOD sans pub et sans abonnement. Merci !'),
  ('⚽ Le serveur demande une prolongation', 'Coup de sifflet le 13 : c’est le jour du paiement. Une petite participation et le match continue !'),
  ('🎮 Insert coin pour continuer', 'Le serveur repasse en caisse le 13. Une petite pièce et c’est reparti pour un mois de films, séries, sport et jeux !'),
  ('💜 Merci de faire vivre VJOD', 'Le 13, le serveur se paie. Ta petite participation, c’est ce qui fait tourner la maison. Merci à toi !'),
];

/// Le message du mois de [d].
(String, String) contributionMessage(DateTime d) =>
    contributionMessages[(d.year * 12 + d.month) % contributionMessages.length];

/// Le prochain rappel, le 10 à 18 h, strictement après [now] (heure locale).
DateTime nextContributionReminder(DateTime now) {
  final thisMonth = DateTime(now.year, now.month, contributionDay, contributionHour);
  if (thisMonth.isAfter(now)) return thisMonth;
  return DateTime(now.year, now.month + 1, contributionDay, contributionHour);
}

/// Le mois sous forme « 2026-12 », pour ne montrer le rappel qu'une fois.
String monthKey(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}';

/// Sur la TV ou le web (pas de rappel programmé) : un bandeau une seule fois
/// par mois, à la première ouverture entre le 10 à 18 h et le 15 inclus.
bool contributionBannerDue(DateTime now, String? lastShownMonth) {
  if (lastShownMonth == monthKey(now)) return false;
  if (now.day < contributionDay || now.day > 15) return false;
  return now.day > contributionDay || now.hour >= contributionHour;
}

/// Une alerte « nouvel épisode » : une par série, même s'il en sort plusieurs.
class NewEpisodeAlert {
  const NewEpisodeAlert({
    required this.seriesId,
    required this.seriesName,
    required this.episodeId,
    required this.count,
    required this.label,
  });

  final String seriesId;
  final String seriesName;

  /// Le plus ancien des nouveaux épisodes : celui à regarder d'abord.
  final String episodeId;
  final int count;

  /// « S02E05 · Titre » pour un seul épisode, vide sinon.
  final String label;

  String get title => count == 1 ? 'Nouvel épisode : $seriesName' : '$count nouveaux épisodes : $seriesName';
  String get body => count == 1 ? (label.isEmpty ? 'Disponible sur le serveur' : label) : 'Disponibles sur le serveur';
}

String _two(int n) => n.toString().padLeft(2, '0');

/// Les épisodes arrivés sur le serveur après [since], pas encore vus, des
/// séries que la personne suit ([followed] : ses favoris et les séries
/// qu'elle regarde). [episodes] : éléments Jellyfin (Id, SeriesId, SeriesName,
/// ParentIndexNumber, IndexNumber, Name, DateCreated, UserData).
List<NewEpisodeAlert> newEpisodeAlerts(Iterable<dynamic> episodes, Set<String> followed, DateTime since) {
  final bySeries = <String, List<Map>>{};
  for (final e in episodes) {
    if (e is! Map) continue;
    final sid = e['SeriesId']?.toString() ?? '';
    if (sid.isEmpty || !followed.contains(sid)) continue;
    final created = DateTime.tryParse(e['DateCreated']?.toString() ?? '');
    if (created == null || !created.isAfter(since)) continue;
    final user = e['UserData'];
    if (user is Map && user['Played'] == true) continue;
    bySeries.putIfAbsent(sid, () => []).add(e);
  }
  int order(Map e) => ((e['ParentIndexNumber'] as num?)?.toInt() ?? 0) * 10000 + ((e['IndexNumber'] as num?)?.toInt() ?? 0);
  return [
    for (final entry in bySeries.entries)
      () {
        final list = entry.value..sort((a, b) => order(a).compareTo(order(b)));
        final first = list.first;
        final s = (first['ParentIndexNumber'] as num?)?.toInt();
        final ep = (first['IndexNumber'] as num?)?.toInt();
        final code = s != null && ep != null ? 'S${_two(s)}E${_two(ep)}' : '';
        final name = first['Name']?.toString() ?? '';
        return NewEpisodeAlert(
          seriesId: entry.key,
          seriesName: first['SeriesName']?.toString() ?? 'Série',
          episodeId: first['Id']?.toString() ?? '',
          count: list.length,
          label: [if (code.isNotEmpty) code, if (name.isNotEmpty) name].join(' · '),
        );
      }(),
  ];
}
