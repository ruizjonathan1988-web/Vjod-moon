// Une page de titres au style des onglets Films et Séries : le haut (Retour,
// le titre, les filtres, les boutons) et les affiches, à la même taille que
// dans les onglets. « Toute ma bibliothèque » et les rayons d'Explorer
// partagent ces morceaux.
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../data/services/vjod/catalogue_availability.dart';
import '../../../l10n/app_localizations.dart';
import '../../../preference/preference_constants.dart';
import '../../../preference/user_preferences.dart';
import '../../../util/focus/key_event_utils.dart';
import '../../../util/platform_detection.dart';
import '../../../util/vjod_text.dart';
import '../navigation_layout.dart';
import '../skeleton/skeleton_shimmer.dart';
import 'vjod_shelf.dart';
import 'vjod_source_color.dart';
import 'vjod_widgets.dart';

/// Un rayon d'Explorer : son onglet est allumé, et y appuyer ramène à Explorer.
const vjodExplorerShelfRoute = '/explorer/rayon';

/// Les deux thèmes de la maison dessinent ces pages ; les autres gardent
/// celles de Moonfin.
bool get vjodPagesDrawn =>
    ThemeRegistry.active.id == ThemeRegistry.vjodId || ThemeRegistry.active.id == ThemeRegistry.ecrinId;

/// Les tailles de Films et Séries : tout suit la largeur de l'écran.
({double scale, double side, bool narrow}) vjodPageMetrics(BuildContext context) {
  final width = MediaQuery.sizeOf(context).width;
  final mobile = PlatformDetection.useMobileUi;
  final s = mobile ? 0.8 : (width / 1280).clamp(0.6, 1.2);
  return (scale: s, side: mobile ? 16.0 : 64 * s, narrow: width < 600);
}

/// Le fond de la page et le menu. Le haut ne défile pas avec la liste : le
/// menu reste au-dessus de lui, et sa place est comptée dans les marges.
class VjodPageFrame extends StatelessWidget {
  final String activeRoute;
  final Widget glow;
  final WidgetBuilder builder;

  /// Par-dessus tout le reste.
  final Widget? overlay;

  const VjodPageFrame({
    super.key,
    required this.activeRoute,
    required this.glow,
    required this.builder,
    this.overlay,
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: AppColorScheme.background,
    body: NavigationLayout(
      activeRoute: activeRoute,
      pinTopToolbar: true,
      child: Stack(
        fit: StackFit.expand,
        children: [
          glow,
          Builder(
            builder: (context) {
              final media = MediaQuery.of(context);
              final onTop =
                  GetIt.instance<UserPreferences>().get(UserPreferences.navbarPosition) == NavbarPosition.top;
              final bar = !onTop
                  ? 0.0
                  : PlatformDetection.isTV
                  ? 95.0
                  : PlatformDetection.useMobileUi
                  ? 60.0
                  : 80.0;
              return MediaQuery(
                data: media.copyWith(padding: media.padding.copyWith(top: media.padding.top + bar)),
                child: Builder(builder: builder),
              );
            },
          ),
          ?overlay,
        ],
      ),
    ),
  );
}

/// Le haut de la page : Retour, le titre, combien de titres, les filtres, les
/// boutons et la recherche. Sur un écran étroit, filtres et recherche passent
/// dessous.
class VjodPageHeader extends StatelessWidget {
  final String title;
  final String? count;
  final VoidCallback onBack;
  final FocusNode? backNode;
  final List<Widget> buttons;
  final Widget? filters;
  final Widget? search;
  final Widget? below;

  /// La marge des côtés ; celle de la page sinon.
  final double? side;

  const VjodPageHeader({
    super.key,
    required this.title,
    required this.onBack,
    this.count,
    this.backNode,
    this.buttons = const [],
    this.filters,
    this.search,
    this.below,
    this.side,
  });

  /// Un bouton de ce haut de page.
  static Widget button({
    required String label,
    required IconData icon,
    required double scale,
    required VoidCallback onTap,
    FocusNode? node,
  }) => VjodFocusable(
    focusNode: node,
    onTap: onTap,
    builder: (context, focused) =>
        VjodButton(label: label, icon: icon, compact: true, ringed: focused, scale: scale, onTap: onTap),
  );

  @override
  Widget build(BuildContext context) {
    final (scale: s, side: pageSide, :narrow) = vjodPageMetrics(context);
    final side = this.side ?? pageSide;
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 1000;
    // En gros texte, les filtres ne laissaient plus rien au titre.
    final filtersBeside = width >= 1000 * MediaQuery.textScalerOf(context).scale(1);

    final back = Semantics(
      button: true,
      label: AppLocalizations.of(context).back,
      child: VjodFocusable(
        focusNode: backNode,
        onTap: onBack,
        builder: (context, focused) => AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: vjodButton,
            borderRadius: BorderRadius.circular(6 * s),
            boxShadow: vjodFocusRing(s, on: focused),
          ),
          child: Icon(Icons.arrow_back_rounded, color: vjodInk, size: 24),
        ),
      ),
    );
    // En gros texte, une rangée rétrécit d'un bloc : rien n'est coupé.
    Widget shrink(Widget child, Alignment alignment) =>
        FittedBox(fit: BoxFit.scaleDown, alignment: alignment, child: child);

    // Sans place à côté du titre, filtres et boutons passent dessous ensemble,
    // et un long titre se lit sur deux lignes.
    final under = filters != null && !filtersBeside;
    final name = Text(
      title.toUpperCase(),
      maxLines: under ? 2 : 1,
      overflow: under ? TextOverflow.ellipsis : null,
      style: vjodDisplay((under && narrow ? 40 : 48) * s, height: under ? 1.15 : 1),
    );
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (i, button) in buttons.indexed) ...[if (i > 0) SizedBox(width: 8 * s), button],
      ],
    );

    return Padding(
      padding: EdgeInsets.fromLTRB(side, MediaQuery.paddingOf(context).top + 12, side, 8 * s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              back,
              const SizedBox(width: 16),
              Expanded(
                child: under
                    ? name
                    : shrink(
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            name,
                            if (count case final count? when !narrow) ...[
                              SizedBox(width: 16 * s),
                              Text(count, style: TextStyle(color: vjodInk.withValues(alpha: 0.65), fontSize: 18 * s)),
                            ],
                          ],
                        ),
                        Alignment.centerLeft,
                      ),
              ),
              if (!under) ...[
                if (filters case final filters?) ...[SizedBox(width: 16 * s), filters],
                SizedBox(width: 12 * s),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: (width - 2 * side) * 0.55),
                  child: shrink(actions, Alignment.centerRight),
                ),
              ],
              if (search case final search? when wide) ...[
                SizedBox(width: 16 * s),
                SizedBox(width: 300 * s, child: search),
              ],
            ],
          ),
          if (under) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12 * s,
                runSpacing: 8 * s,
                children: [filters!, shrink(actions, Alignment.centerLeft)],
              ),
            ),
          ],
          if (search case final search? when !wide) ...[const SizedBox(height: 10), search],
          if (below case final below?) ...[SizedBox(height: 8 * s), below],
        ],
      ),
    );
  }
}

/// « ★ 8,1 · 2024 ».
String vjodNoteAndYear(double? note, String? year, String locale) => [
  if (note != null && note > 0) '★ ${note.toStringAsFixed(1).replaceAll('.', locale.startsWith('fr') ? ',' : '.')}',
  ?year,
].join(' · ');

/// La liste de la personne, sous le même nom partout.
String vjodMyListName(BuildContext context) =>
    vjodText(context, fr: 'Ma liste', en: 'My list', ru: 'Мой список', zh: '我的清单');

/// Ce nom dans les menus ; les autres thèmes gardent « Favoris ».
String vjodFavoritesName(BuildContext context) =>
    vjodPagesDrawn ? vjodMyListName(context) : AppLocalizations.of(context).favorites;

/// D'où vient un titre, quand une page les mélange.
(String, Color) vjodAvailabilityLabel(BuildContext context, CatalogueAvailability a) {
  final l10n = AppLocalizations.of(context);
  return switch (a) {
    CatalogueAvailability.server => (
      vjodText(context, fr: 'Sur le serveur', en: 'On the server', ru: 'На сервере', zh: '服务器上'),
      AppColorScheme.statusAvailable,
    ),
    CatalogueAvailability.iptv => ('IPTV', vjodIptvColor),
    CatalogueAvailability.requested => (l10n.seerrTagRequested, AppColorScheme.statusRequested),
    CatalogueAvailability.toRequest => (l10n.vjodToRequest, AppColorScheme.accent),
  };
}

/// Un titre à poser dans la grille.
class VjodTitle {
  final Object id;
  final String? imageUrl;
  final String title;
  final String detail;
  final bool dimmed;
  final String? label;
  final Color? labelColor;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onFocus;

  const VjodTitle({
    required this.id,
    required this.imageUrl,
    required this.title,
    required this.onTap,
    this.detail = '',
    this.dimmed = false,
    this.label,
    this.labelColor,
    this.onLongPress,
    this.onFocus,
  });
}

/// Les points d'arrêt des affiches, un par titre : la sélection suit son titre
/// quand la liste change.
class VjodPosterNodes {
  final _nodes = <Object, FocusNode>{};

  FocusNode of(Object id) => _nodes[id] ??= FocusNode(debugLabel: 'vjod_poster $id');

  bool get hasFocus => _nodes.values.any((n) => n.hasFocus);

  void dispose() {
    for (final node in _nodes.values) {
      node.dispose();
    }
  }
}

/// Les affiches d'une page, rangées comme dans l'onglet de leur sorte. À poser
/// tel quel dans une [VjodCardPage].
VjodShelves vjodTitleShelves(
  BuildContext context, {
  required double room,
  required bool series,
  required int count,
  required VjodTitle Function(int index) at,
  required VjodPosterNodes nodes,
}) {
  final (scale: s, side: _, :narrow) = vjodPageMetrics(context);
  final film = vjodFilmGrid(room, s, narrow: narrow);
  final serie = vjodSeriesGrid(room, s, narrow: narrow);
  final poster = series ? serie.poster : film.frame;
  return VjodShelves(
    kind: series ? VjodShelfKind.series : VjodShelfKind.films,
    width: room,
    cell: series ? serie.cell : film.cell,
    lastCell: series ? serie.poster : null,
    posterHeight: poster * 1.5,
    scale: s,
    count: count,
    card: (i) {
      final t = at(i);
      final node = nodes.of(t.id);
      return _VjodTitlePoster(
        // L'affiche emporte sa sélection quand elle change de rangée.
        key: GlobalObjectKey(node),
        title: t,
        series: series,
        width: poster,
        scale: s,
        node: node,
      );
    },
  );
}

class _VjodTitlePoster extends StatefulWidget {
  final VjodTitle title;
  final bool series;
  final double width;
  final double scale;
  final FocusNode node;

  const _VjodTitlePoster({
    super.key,
    required this.title,
    required this.series,
    required this.width,
    required this.scale,
    required this.node,
  });

  @override
  State<_VjodTitlePoster> createState() => _VjodTitlePosterState();
}

class _VjodTitlePosterState extends State<_VjodTitlePoster> {
  final _select = LongPressSelectKeyHandler();

  @override
  void dispose() {
    _select.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) => _select.handleKeyEvent(
    event,
    onTap: () => widget.title.onTap(),
    onLongPress: () => widget.title.onLongPress?.call(),
  );

  void _onFocusChange(bool focused) {
    if (focused) widget.title.onFocus?.call();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.title;
    // Sans options, l'appui court agit tout de suite.
    final onKey = t.onLongPress == null ? null : _onKey;
    return widget.series
        ? VjodShelfPoster(
            imageUrl: t.imageUrl,
            title: t.title,
            detail: t.detail,
            dimmed: t.dimmed,
            label: t.label,
            labelColor: t.labelColor,
            width: widget.width,
            scale: widget.scale,
            focusNode: widget.node,
            onTap: t.onTap,
            onLongPress: t.onLongPress,
            onKeyEvent: onKey,
            onFocusChange: _onFocusChange,
          )
        : VjodFilmFrame(
            imageUrl: t.imageUrl,
            title: t.title,
            detail: t.detail,
            dimmed: t.dimmed,
            label: t.label,
            labelColor: t.labelColor,
            frameWidth: widget.width,
            scale: widget.scale,
            focusNode: widget.node,
            onTap: t.onTap,
            onLongPress: t.onLongPress,
            onKeyEvent: onKey,
            onFocusChange: _onFocusChange,
          );
  }
}

/// Pendant la première lecture : la grille, vide, à sa vraie taille.
class VjodTitlesSkeleton extends StatelessWidget {
  final bool series;
  const VjodTitlesSkeleton({super.key, this.series = false});

  @override
  Widget build(BuildContext context) {
    final (scale: s, :side, :narrow) = vjodPageMetrics(context);
    final columns = narrow ? 3 : 5;
    return SkeletonShimmer(
      child: LayoutBuilder(
        builder: (context, box) {
          final room = box.maxWidth - 2 * side;
          final film = vjodFilmGrid(room, s, narrow: narrow);
          final serie = vjodSeriesGrid(room, s, narrow: narrow);
          final poster = series ? serie.poster : film.frame;
          final cell = series ? serie.cell : film.cell;
          return ListView(
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.symmetric(horizontal: side),
            children: [
              for (var line = 0; line < 3; line++)
                Padding(
                  padding: EdgeInsets.only(top: 14 * s, bottom: 84 * s),
                  child: Row(
                    children: [
                      for (var i = 0; i < columns; i++)
                        SizedBox(
                          width: series && i == columns - 1 ? poster : cell,
                          child: Align(
                            alignment: series ? Alignment.centerLeft : Alignment.center,
                            child: SkeletonBox(
                              width: poster,
                              height: poster * 1.5,
                              borderRadius: BorderRadius.circular(6 * s),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
