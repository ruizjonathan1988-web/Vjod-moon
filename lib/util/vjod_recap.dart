/// VJOD 5.54 : « Précédemment » : en reprenant une série laissée depuis
/// plusieurs semaines, le résumé de l'épisode d'avant s'affiche quelques
/// secondes au début de la lecture.
library;

/// Au-delà, on a sans doute oublié où on en était.
const Duration recapAfter = Duration(days: 21);

class VjodRecap {
  const VjodRecap({required this.label, required this.overview});

  /// « S02E04 · Titre ».
  final String label;
  final String overview;
}

String _two(int n) => n.toString().padLeft(2, '0');

/// Le résumé de l'épisode juste avant [currentId] dans [episodes] (éléments
/// Jellyfin avec Overview et UserData), s'il a été vu il y a plus de
/// [recapAfter] et qu'aucun épisode de la série n'a été vu depuis.
VjodRecap? previouslyRecap(Iterable<dynamic> episodes, String currentId, DateTime now) {
  final list = [
    for (final e in episodes)
      if (e is Map && (e['ParentIndexNumber'] as num? ?? 0) > 0) e,
  ];
  int order(Map e) => ((e['ParentIndexNumber'] as num?)?.toInt() ?? 0) * 10000 + ((e['IndexNumber'] as num?)?.toInt() ?? 0);
  list.sort((a, b) => order(a).compareTo(order(b)));
  final i = list.indexWhere((e) => e['Id']?.toString() == currentId);
  if (i <= 0) return null;
  DateTime? lastPlayed(Map e) {
    final u = e['UserData'];
    return u is Map ? DateTime.tryParse(u['LastPlayedDate']?.toString() ?? '') : null;
  }

  DateTime? latest;
  for (final e in list) {
    // L'épisode qui démarre vient d'être marqué « regardé maintenant ».
    if (e['Id']?.toString() == currentId) continue;
    final d = lastPlayed(e);
    if (d != null && (latest == null || d.isAfter(latest))) latest = d;
  }
  if (latest == null || now.difference(latest) < recapAfter) return null;
  final prev = list[i - 1];
  final overview = prev['Overview']?.toString().trim() ?? '';
  if (overview.isEmpty) return null;
  final s = (prev['ParentIndexNumber'] as num?)?.toInt();
  final ep = (prev['IndexNumber'] as num?)?.toInt();
  final name = prev['Name']?.toString() ?? '';
  return VjodRecap(
    label: [if (s != null && ep != null) 'S${_two(s)}E${_two(ep)}', if (name.isNotEmpty) name].join(' · '),
    overview: overview.length > 420 ? '${overview.substring(0, 417).trimRight()}…' : overview,
  );
}
