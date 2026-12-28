import '../../../data/models/aggregated_item.dart';
import '../../../data/models/home_row.dart';
import '../../../data/models/media_bar_slide_item.dart';

/// L'Accueil de VJOD mis en ordre pour la personne qui le regarde :
/// - les rangées qu'elle a masquées disparaissent, et l'ordre qu'elle a
///   choisi dans « Ranger l'Accueil » prime ;
/// - sinon, selon l'heure, la télé du moment (le soir), le replay (le matin et le
///   midi) ou la famille et le sport (le week-end en journée) remontent ;
/// - au-delà de [homeIdeasShown] rangées, le reste attend derrière une
///   carte « Plus d'idées » (rien n'est perdu, un appui déplie tout).

/// Combien de rangées l'Accueil montre avant « Plus d'idées ».
const homeIdeasShown = 8;

/// L'id de la rangée « Plus d'idées » et la clé de sa carte.
const homeMoreRowId = 'vjod_more_ideas';
const homeMoreKey = 'VjodMoreIdeas';

/// L'id de « Aussi pour ce soir » : les autres idées de la bannière.
const homeAlsoTonightId = 'vjod_also_tonight';

bool _isResume(HomeRow r) => r.id == 'resume' || r.rowType == HomeRowType.resume;

/// Combien d'idées tient « Aussi pour ce soir ».
const _alsoTonightCount = 4;

/// Sur ses cartes : le titre reste à demander.
const homeAlsoRequestKey = 'VjodAlsoRequest';

/// Les idées de la soirée que « Ce soir » n'affiche pas d'entrée. Rien quand
/// la bannière montre autre chose que la soirée.
HomeRow? alsoTonightRow(List<MediaBarSlideItem> ideas) {
  final picks = [
    for (final i in ideas)
      if (i.role == MediaBarSlideItem.rolePick ||
          i.role == MediaBarSlideItem.roleRequest)
        i,
  ];
  if (picks.length < 2) return null;
  final lead = picks.first;
  final others = picks.skip(1).take(_alsoTonightCount).toList();
  var seriesSaid = lead.itemType == 'Series';
  AggregatedItem card(MediaBarSlideItem i) {
    final request = i.role == MediaBarSlideItem.roleRequest;
    final theSeries = !request && i.itemType == 'Series' && !seriesSaid;
    if (theSeries) seriesSaid = true;
    return AggregatedItem(
      id: i.itemId,
      serverId: i.serverId,
      rawData: {
        'Name': i.title,
        'Type': i.itemType,
        'Overview': i.overview ?? '',
        'BackdropPath': i.backdropUrl ?? '',
        'PosterPath': i.posterUrl ?? '',
        'SeerrMediaType': i.itemType == 'Series' ? 'tv' : 'movie',
        if (i.tmdbId != null) 'ProviderIds': {'Tmdb': i.tmdbId},
        'VjodWhy': theSeries
            ? 'La bonne série'
            : [
                ?i.displayGenres.firstOrNull,
                ?i.lengthLabel,
              ].join(' · '),
        if (request) homeAlsoRequestKey: true,
      },
    );
  }

  return HomeRow(
    id: homeAlsoTonightId,
    title: 'Aussi pour ce soir',
    rowType: HomeRowType.pluginDynamic,
    items: [for (final i in others) card(i)],
    totalCount: others.length,
  );
}

/// [rows] avec [also] (« Aussi pour ce soir ») juste sous « Reprendre », ou en
/// tête sans lui.
List<HomeRow> withAlsoTonight(List<HomeRow> rows, HomeRow? also) => also == null
    ? rows
    : ([...rows]..insert(rows.indexWhere(_isResume) + 1, also));

/// La rangée que la bannière porte sous « Ce soir » : ce qu'il y a à
/// reprendre, sinon les autres idées de la soirée. Null quand les deux sont
/// vides ou dans [hidden].
HomeRow? homeBannerRow(List<HomeRow> rows, {Set<String> hidden = const {}}) {
  for (final wanted in [_isResume, (HomeRow r) => r.id == homeAlsoTonightId]) {
    for (final r in rows) {
      if (!wanted(r) || hidden.contains(r.id)) continue;
      if (r.items.isNotEmpty || r.isLoading) return r;
    }
  }
  return null;
}

/// Les rangées qui remontent à [now], dans l'ordre.
List<String> homeRowsForHour(DateTime now) {
  final weekend = now.weekday == DateTime.saturday || now.weekday == DateTime.sunday;
  final h = now.hour;
  if (h >= 18 || h < 2) return const ['vjod_tv_now', 'vjod_sport_live'];
  if (weekend && h >= 9) return const ['vjod_sport_live', 'family_night', 'vjod_tv_now'];
  if (h >= 6 && h < 15) return const ['vjod_replay', 'iptv_resume'];
  return const [];
}

/// Toutes les rangées dans l'ordre de l'Accueil, masquées comprises (pour
/// « Ranger l'Accueil »).
///
/// [order] : l'ordre choisi par la personne (ids). Dès qu'il existe, il
/// prime et l'heure ne déplace plus rien. Une rangée qu'il ne connaît pas
/// encore (nouvelle section) garde sa place derrière sa voisine d'origine.
/// Sans [order], ce qui remonte selon l'heure passe juste sous « Reprendre »
/// et « Aussi pour ce soir ».
List<HomeRow> orderHomeRows(
  List<HomeRow> rows, {
  required DateTime now,
  List<String> order = const [],
}) {
  final rowIds = {for (final r in rows) r.id};
  final known = [for (final id in order) if (rowIds.contains(id)) id];
  if (known.isNotEmpty) {
    final byId = {for (final r in rows) r.id: r};
    final knownSet = known.toSet();
    final result = <HomeRow>[for (final id in known) byId[id]!];
    var cursor = -1;
    for (final r in rows) {
      if (knownSet.contains(r.id)) {
        cursor = result.indexOf(r);
      } else {
        result.insert(++cursor, r);
      }
    }
    return result;
  }
  final up = homeRowsForHour(now);
  final moving = <HomeRow>[
    for (final id in up) ...rows.where((r) => r.id == id),
  ];
  final rest = [for (final r in rows) if (!moving.contains(r)) r];
  final top = rest.lastIndexWhere((r) => _isResume(r) || r.id == homeAlsoTonightId);
  return [...rest]..insertAll(top + 1, moving);
}

/// [ids], le nouvel ordre des rangées présentes, complété des rangées de
/// l'ancien [order] absentes en ce moment (pas de match, Ma TV muette) :
/// chacune reste derrière sa voisine d'avant, et la première en tête.
List<String> withAbsentRows(List<String> ids, List<String> order) {
  final result = [...ids];
  String? previous;
  for (final id in order) {
    if (!result.contains(id)) {
      result.insert(previous == null ? 0 : result.indexOf(previous) + 1, id);
    }
    previous = id;
  }
  return result;
}

/// [rows] rangés (voir plus haut). [hidden] : rangées masquées ; [order] :
/// l'ordre choisi ; [showAll] : « Plus d'idées » déjà déplié ; [bannerHolds] :
/// la bannière porte une rangée absente de [rows], donc l'Accueil n'est pas
/// vide et « Ranger l'Accueil » reste à portée.
List<HomeRow> arrangeHomeRows(
  List<HomeRow> rows, {
  required DateTime now,
  Set<String> hidden = const {},
  List<String> order = const [],
  bool showAll = false,
  int shown = homeIdeasShown,
  bool bannerHolds = false,
}) {
  final ordered = [
    for (final r in orderHomeRows(rows, now: now, order: order))
      if (!hidden.contains(r.id)) r,
  ];
  if (ordered.isEmpty && !bannerHolds) return ordered;
  final cut = !showAll && ordered.length > shown + 1;
  final more = ordered.length - shown;
  AggregatedItem card(String id, String name, String why) => AggregatedItem(
    id: id,
    serverId: 'seerr',
    rawData: {'Name': name, 'Type': 'Folder', 'Overview': '', 'BackdropPath': '', homeMoreKey: id, 'VjodWhy': why},
  );
  return [
    ...(cut ? ordered.take(shown) : ordered),
    HomeRow(
      id: homeMoreRowId,
      title: cut ? 'Plus d’idées' : 'Ton Accueil',
      rowType: HomeRowType.pluginDynamic,
      totalCount: cut ? 2 : 1,
      items: [
        if (cut) card(homeMoreIdeas, 'Plus d’idées', '$more rangée${more > 1 ? 's' : ''} de plus'),
        card(homeArrangeId, 'Ranger l’Accueil', 'Masquer ou monter une rangée'),
      ],
    ),
  ];
}

/// Les deux cartes de la dernière rangée.
const homeMoreIdeas = 'vjod_more_ideas_open';
const homeArrangeId = 'vjod_home_arrange';
