/// VJOD 5.54 : les petits rappels de VJOD, sans réseau ni appareil, pour
/// pouvoir les tester.
library;

/// Le jour du mois où arrive le rappel de participation au serveur.
const int contributionDay = 10;

/// L'heure du rappel (heure du téléphone) : en fin de journée, pas au réveil.
const int contributionHour = 18;

const String contributionTitle = '🍿 Toc toc, c’est le serveur !';
const String contributionBody =
    'Mon loyer tombe le 13. Une petite pièce d’ici là et je continue à te servir films, séries, sport et jeux, sans pub ni abonnement. Merci de faire vivre VJOD 💜';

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

/// VJOD 5.55 : la carte revient à chaque ouverture de VJOD, du 10 à 18 h à
/// la fin du mois, tant que la personne n'a pas appuyé sur « C'est fait »
/// ([doneMonth] = mois où elle l'a fait).
bool contributionCardDue(DateTime now, String? doneMonth) {
  if (doneMonth == monthKey(now)) return false;
  if (now.day < contributionDay) return false;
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

/// La date « d'ajout » de Jellyfin est celle du fichier, donc souvent le début
/// du téléchargement : l'épisode peut apparaître bien après cette date.
const _late = Duration(days: 3);

/// De quoi reconnaître un épisode : son numéro (une meilleure version du même
/// a un autre identifiant), et son identifiant tant qu'il n'a pas de numéro.
List<String> episodeKeys(Map e) {
  final s = e['ParentIndexNumber'], n = e['IndexNumber'];
  final id = e['Id']?.toString() ?? '';
  return [
    if (id.isNotEmpty) id,
    if (s is num && n is num) '${e['SeriesId']}:${s.toInt()}x${n.toInt()}',
  ];
}

/// Les épisodes déjà vus passer : [known], puis ceux de [episodes], les plus
/// récents à la fin, sans que la liste grossisse sans fin.
List<String> rememberEpisodes(List<String> known, Iterable<dynamic> episodes) {
  final now = {for (final e in episodes) if (e is Map) ...episodeKeys(e)};
  final all = [...known.where((k) => !now.contains(k)), ...now];
  return all.length > 400 ? all.sublist(all.length - 400) : all;
}

/// Les alertes à montrer : au plus [max], et une dernière qui nomme les autres
/// séries au lieu de les taire.
({List<NewEpisodeAlert> shown, String? others}) splitEpisodeAlerts(List<NewEpisodeAlert> alerts, {int max = 5}) =>
    alerts.length <= max
    ? (shown: alerts, others: null)
    : (shown: alerts.take(max).toList(), others: alertList([for (final a in alerts.skip(max)) a.seriesName]));

const String otherEpisodesTitle = 'D’autres nouveaux épisodes';

/// Les épisodes arrivés sur le serveur depuis [since], pas encore vus, des
/// séries que la personne suit ([followed] : ses favoris et les séries
/// qu'elle regarde), sauf ceux déjà passés ([known]). [episodes] : éléments Jellyfin (Id, SeriesId, SeriesName,
/// ParentIndexNumber, IndexNumber, Name, DateCreated, UserData).
List<NewEpisodeAlert> newEpisodeAlerts(Iterable<dynamic> episodes, Set<String> followed, DateTime since, {Set<String> known = const {}}) {
  final from = since.subtract(_late);
  final bySeries = <String, List<Map>>{};
  for (final e in episodes) {
    if (e is! Map) continue;
    final sid = e['SeriesId']?.toString() ?? '';
    if (sid.isEmpty || !followed.contains(sid)) continue;
    final created = DateTime.tryParse(e['DateCreated']?.toString() ?? '');
    if (created == null || !created.isAfter(from)) continue;
    if (episodeKeys(e).any(known.contains)) continue;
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

/// « A, B, C et 2 autres » : plusieurs choses dans une seule alerte.
String alertList(List<String> names) {
  if (names.length <= 3) return names.join(', ');
  final more = names.length - 3;
  return '${names.take(3).join(', ')} et $more autre${more > 1 ? 's' : ''}';
}
