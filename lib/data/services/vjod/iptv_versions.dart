/// Les versions d'un film ou d'une série de Ma TV, pour en changer dans le
/// lecteur : chaque langue (une « copie » chez le fournisseur), chaque
/// qualité, et chaque fichier que Ma TV garde. Et, quand celle qui joue ne
/// répond pas, la suivante à essayer toute seule.
/// Ici, ce qui se calcule sans écran, pour les tests.
library;

import 'xtream_catalog.dart';

/// Combien d'autres versions le lecteur essaie tout seul avant d'afficher
/// l'erreur : chaque essai peut prendre la minute d'attente de Ma TV.
const int iptvMaxAutoVersions = 2;

/// Une version à choisir dans le lecteur.
class IptvVersion {
  final XtreamTitle copy;

  /// La qualité demandée à Ma TV (`1080p`…), vide quand on ne sait pas.
  final String quality;

  /// Le numéro du fichier chez Ma TV, null pour « le meilleur ».
  final int? source;

  /// « Français · 1080p (vérifiée) · VF + VO ».
  final String label;

  /// Le fournisseur, la catégorie, le format ; vide quand on ne sait pas.
  final String details;

  const IptvVersion({
    required this.copy,
    this.quality = '',
    this.source,
    required this.label,
    this.details = '',
  });

  /// Si c'est la version qui joue : même copie, et même fichier quand on le
  /// connaît, sinon même qualité.
  bool isPlaying({required String copyId, String? quality, int? source}) {
    if (copy.id != copyId) return false;
    if (this.source != null && source != null) return this.source == source;
    if (this.source != null || source != null) return false;
    return (quality ?? '') == this.quality;
  }
}

String _languageOf(XtreamTitle copy) {
  if (copy.tag.isEmpty) return '';
  final name = languageName(copy.tag);
  return name.isEmpty ? copy.tag : name;
}

/// Toutes les versions de [copies], les langues du profil d'abord. Pour une
/// copie dont Ma TV donne les fichiers ([files], par numéro de copie), un
/// choix par fichier ; sinon un par qualité connue (ou un seul).
List<IptvVersion> iptvVersions(
  List<XtreamTitle> copies,
  Map<String, List<MaTvVodSource>> files, {
  List<String> preferred = const [],
}) {
  final out = <IptvVersion>[];
  for (final copy in orderByLanguages(copies, preferred)) {
    final language = _languageOf(copy);
    final list = files[copy.id] ?? const <MaTvVodSource>[];
    if (list.isNotEmpty) {
      for (final f in list) {
        final shown = f.shownQuality;
        out.add(IptvVersion(
          copy: copy,
          quality: f.quality,
          source: f.source,
          label: [
            if (language.isNotEmpty) language,
            shown.isEmpty
                ? 'qualité non indiquée'
                : f.height != null
                ? '$shown (vérifiée)'
                : shown,
            if (f.audioLabel.isNotEmpty) f.audioLabel,
          ].join(' · '),
          details: f.details,
        ));
      }
      continue;
    }
    final qualities = copy.qualities.isEmpty ? const [''] : copy.qualities;
    for (final q in qualities) {
      out.add(IptvVersion(
        copy: copy,
        quality: q,
        label: [
          if (language.isNotEmpty) language,
          q.isEmpty ? 'qualité non indiquée' : q,
        ].join(' · '),
      ));
    }
  }
  return out;
}

/// La copie à essayer quand celle qui joue ([currentId]) ne répond pas :
/// d'abord la même langue, puis les langues du profil dans son ordre. Jamais
/// une langue que le profil ne parle pas, ni une copie déjà essayée. Null
/// quand il n'y en a plus.
XtreamTitle? nextVersionToTry(
  List<XtreamTitle> copies, {
  required String currentId,
  Set<String> tried = const {},
  List<String> preferred = const [],
}) {
  final current = copies.where((c) => c.id == currentId).firstOrNull;
  final tag = current?.tag ?? '';
  bool fresh(XtreamTitle c) => c.id != currentId && !tried.contains(c.id);
  final same = [
    for (final c in copies)
      if (fresh(c) && languageRank(c.tag, [tag]) == 0) c,
  ];
  if (same.isNotEmpty) return same.first;
  for (final c in orderByLanguages(copies, preferred)) {
    if (fresh(c) && isPreferredLanguage(c.tag, preferred)) return c;
  }
  return null;
}

/// Le même épisode (saison et numéro) dans une autre copie de la série ;
/// null quand elle ne l'a pas ou qu'on ne connaît pas ses numéros.
XtreamEpisode? sameEpisode(XtreamSeriesInfo info, {required int season, required int number}) {
  if (season <= 0 || number <= 0) return null;
  return info.seasons[season]?.where((e) => e.number == number).firstOrNull;
}
