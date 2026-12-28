import 'package:flutter/material.dart';

import '../../../data/models/aggregated_item.dart';
import '../../../l10n/app_localizations.dart';
import '../../../util/focus/key_event_utils.dart';
import '../../../util/platform_detection.dart';
import '../../../util/vjod_text.dart';
import '../../widgets/local_search_field.dart';
import '../../widgets/vjod/vjod_action_sheet.dart';
import '../../widgets/vjod/vjod_shelf.dart';
import '../../widgets/vjod/vjod_widgets.dart';
import 'library_header_styles.dart';

/// Les pages « Toute ma bibliothèque » de Films et de Séries, pour la barre du
/// haut et celle du bas : l'onglet garde sa couleur, et le toucher ramène à la
/// rubrique.
const vjodFilmsLibraryRoute = '/library/films';
const vjodSeriesLibraryRoute = '/library/series';

/// Les tailles de Films et Séries : tout suit la largeur de l'écran.
({double scale, double side, bool narrow}) vjodLibraryMetrics(BuildContext context) {
  final width = MediaQuery.sizeOf(context).width;
  final mobile = PlatformDetection.useMobileUi;
  final s = mobile ? 0.8 : (width / 1280).clamp(0.6, 1.2);
  return (scale: s, side: mobile ? 16.0 : 64 * s, narrow: width < 600);
}

/// La grille d'une bibliothèque : les mêmes affiches, à la même taille, que
/// l'onglet. [line] est la hauteur d'une rangée, titres compris.
({int columns, double cell, double? last, double poster, double line}) vjodLibraryGrid(
  double room,
  double s, {
  required bool series,
  required bool narrow,
  required TextScaler text,
}) {
  final film = vjodFilmGrid(room, s, narrow: narrow);
  final serie = vjodSeriesGrid(room, s, narrow: narrow);
  final poster = series ? serie.poster : film.frame;
  final words = text.scale(18 * s) * 1.2 * 2 + text.scale(16 * s) * 1.3 + 3 * s;
  final gap = series ? VjodShelfPoster.titleGap(s) : 10 * s;
  return (
    columns: narrow ? 3 : 5,
    cell: series ? serie.cell : film.cell,
    last: series ? serie.poster : null,
    poster: poster,
    // Deux points de plus que le compte : les polices arrondissent.
    line: 28 * s + poster * 1.5 + gap + words + 2,
  );
}

/// Le haut de la page : Retour, le titre, combien de titres, un tri, le reste
/// dans « Plus », et la recherche.
class VjodLibraryHeader extends StatelessWidget {
  final LibraryHeaderModel model;
  final bool series;
  final VoidCallback onBack;

  /// Ouvre les tris courants.
  final VoidCallback onSort;

  const VjodLibraryHeader({
    super.key,
    required this.model,
    required this.series,
    required this.onBack,
    required this.onSort,
  });

  Future<void> _more(BuildContext context) async {
    final l10n = AppLocalizations.of(context);
    final picked = await showVjodActionSheet(
      context,
      title: l10n.more,
      actions: [
        if (model.onShow != null)
          VjodSheetAction('filter', Icons.filter_list_rounded, l10n.sortAndFilter),
        if (model.onGroupBy != null)
          VjodSheetAction(
            'group',
            Icons.category_outlined,
            '${vjodText(context, fr: 'Regrouper', en: 'Group', ru: 'Группировать', zh: '分组')} : ${model.groupLabel}',
          ),
        if (model.onDisplay != null) VjodSheetAction('display', Icons.grid_view_rounded, l10n.display),
      ],
    );
    switch (picked) {
      case 'filter':
        model.onShow?.call();
      case 'group':
        model.onGroupBy?.call();
      case 'display':
        model.onDisplay?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final (scale: s, :side, :narrow) = vjodLibraryMetrics(context);
    final width = MediaQuery.sizeOf(context).width;
    final sortWord = vjodText(context, fr: 'Trier', en: 'Sort', ru: 'Сортировка', zh: '排序');

    final back = Semantics(
      button: true,
      label: l10n.back,
      child: VjodFocusable(
        focusNode: model.homeFocusNode,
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
    final title = Text(model.title.toUpperCase(), maxLines: 1, style: vjodDisplay(48 * s));
    final count = model.itemCount < 2
        ? null
        : Text(
            '${model.itemCount} ${(series ? l10n.vjodTabSeries : l10n.vjodTabMovies).toLowerCase()}',
            style: TextStyle(color: vjodInk.withValues(alpha: 0.65), fontSize: 18 * s),
          );
    Widget button(String label, IconData icon, VoidCallback onTap, {FocusNode? node}) => VjodFocusable(
      focusNode: node,
      onTap: onTap,
      builder: (context, focused) =>
          VjodButton(label: label, icon: icon, compact: true, ringed: focused, scale: s, onTap: onTap),
    );
    final buttons = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        button(
          narrow ? sortWord : '$sortWord : ${model.sortLabel}',
          Icons.sort_rounded,
          onSort,
          node: model.sortFocusNode,
        ),
        SizedBox(width: 8 * s),
        button(l10n.more, Icons.more_horiz_rounded, () => _more(context)),
      ],
    );
    final search = LocalSearchField(
      controller: model.searchController,
      focusNode: model.searchFocusNode,
      onChanged: model.onSearchChanged,
      // Les flèches quittent le champ d'elles-mêmes, dans les quatre sens.
      onTvKeyEvent: (_, _) => KeyEventResult.ignored,
    );
    // En gros texte, une rangée rétrécit d'un bloc : rien n'est coupé.
    Widget shrink(Widget child, Alignment alignment) =>
        FittedBox(fit: BoxFit.scaleDown, alignment: alignment, child: child);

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
                child: shrink(
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      title,
                      if (count != null && !narrow) ...[SizedBox(width: 16 * s), count],
                    ],
                  ),
                  Alignment.centerLeft,
                ),
              ),
              SizedBox(width: 12 * s),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: (width - 2 * side) * 0.55),
                child: shrink(buttons, Alignment.centerRight),
              ),
              if (width >= 1000) ...[
                SizedBox(width: 16 * s),
                SizedBox(width: 300 * s, child: search),
              ],
            ],
          ),
          if (width < 1000) ...[const SizedBox(height: 10), search],
          if (model.showAlpha && !PlatformDetection.useMobileUi && !narrow) ...[
            SizedBox(height: 8 * s),
            AlphaPickerBar(onChanged: model.onLetter, allFocusNode: model.allLetterFocusNode),
          ],
        ],
      ),
    );
  }
}

/// Une affiche de la bibliothèque, dessinée comme dans l'onglet. L'appui long
/// (ou Menu) garde ses options.
class VjodLibraryPoster extends StatefulWidget {
  final AggregatedItem item;
  final bool series;
  final String? imageUrl;
  final double width;
  final double scale;
  final FocusNode focusNode;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback? onFocus;
  final FocusOnKeyEventCallback onKeyEvent;

  const VjodLibraryPoster({
    super.key,
    required this.item,
    required this.series,
    required this.imageUrl,
    required this.width,
    required this.scale,
    required this.focusNode,
    required this.onTap,
    required this.onLongPress,
    required this.onKeyEvent,
    this.onFocus,
  });

  @override
  State<VjodLibraryPoster> createState() => _VjodLibraryPosterState();
}

class _VjodLibraryPosterState extends State<VjodLibraryPoster> {
  final _select = LongPressSelectKeyHandler();

  @override
  void dispose() {
    _select.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final select = _select.handleKeyEvent(
      event,
      onTap: () => widget.onTap(),
      onLongPress: () => widget.onLongPress(),
    );
    return select == KeyEventResult.ignored ? widget.onKeyEvent(node, event) : select;
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final french = AppLocalizations.of(context).localeName.startsWith('fr');
    final note = item.communityRating;
    // « Vu · 2024 », ou « ★ 8,1 · 2024 ».
    final detail = [
      if (item.isPlayed)
        vjodText(context, fr: widget.series ? 'Vue' : 'Vu', en: 'Watched', ru: 'Просмотрено', zh: '已看')
      else if (note != null && note > 0)
        '★ ${note.toStringAsFixed(1).replaceAll('.', french ? ',' : '.')}',
      ?item.productionYear?.toString(),
    ].join(' · ');
    void onFocusChange(bool focused) {
      if (focused) widget.onFocus?.call();
    }

    return widget.series
        ? VjodShelfPoster(
            imageUrl: widget.imageUrl,
            title: item.name,
            detail: detail,
            width: widget.width,
            scale: widget.scale,
            focusNode: widget.focusNode,
            onTap: widget.onTap,
            onLongPress: widget.onLongPress,
            onKeyEvent: _onKey,
            onFocusChange: onFocusChange,
          )
        : VjodFilmFrame(
            imageUrl: widget.imageUrl,
            title: item.name,
            detail: detail,
            frameWidth: widget.width,
            scale: widget.scale,
            focusNode: widget.focusNode,
            onTap: widget.onTap,
            onLongPress: widget.onLongPress,
            onKeyEvent: _onKey,
            onFocusChange: onFocusChange,
          );
  }
}
