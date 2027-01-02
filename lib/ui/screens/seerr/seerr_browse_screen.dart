import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../data/repositories/seerr_repository.dart';
import '../../../data/services/seerr/for_you_service.dart';
import '../../../data/services/seerr/seerr_api_models.dart';
import '../../../data/viewmodels/seerr_browse_view_model.dart';
import '../../../preference/preference_constants.dart';
import '../../../preference/user_preferences.dart';
import '../../../ui/mixins/focus_state_mixin.dart';
import '../../../util/focus/dpad_keys.dart';
import '../../../util/platform_detection.dart';
import '../../../util/vjod_text.dart';
import '../../../data/services/vjod/catalogue_availability.dart';
import '../../../data/services/vjod/xtream_catalog.dart' show XtreamCatalog;
import '../../navigation/destinations.dart';
import '../../widgets/bottom_nav/bottom_navbar.dart';
import '../../widgets/vjod/provider_play.dart';
import '../../widgets/vjod/vjod_action_sheet.dart';
import '../../widgets/vjod/vjod_card_lines.dart';
import '../../widgets/vjod/vjod_empty.dart';
import '../../widgets/vjod/vjod_page.dart';
import '../../widgets/vjod/vjod_rayon_tile.dart';
import '../../widgets/vjod/vjod_retry.dart';
import '../../widgets/vjod/vjod_widgets.dart';
import '../../widgets/media_card.dart';
import '../../widgets/overlay_sheet.dart';
import '../../../l10n/app_localizations.dart';
import '../../util/error_message.dart';
import '../../widgets/focus/request_initial_focus.dart';
import '../../widgets/quick_return_wrapper.dart';
import '../../widgets/skeleton/skeleton_library_grid.dart';

/// Les mots de Moonfin pour les tris et les filtres, dits en clair.
String _say(BuildContext context, String words) => switch (words) {
  'Popularity' => vjodText(context, fr: 'Popularité', en: words, ru: 'Популярность', zh: '热门'),
  'Rating' => vjodText(context, fr: 'Les mieux notés', en: 'Best rated', ru: 'С лучшей оценкой', zh: '评分最高'),
  'Release Date' => vjodText(context, fr: 'Les plus récents', en: 'Newest', ru: 'Самые новые', zh: '最新上映'),
  'Title' => vjodText(context, fr: 'De A à Z', en: 'A to Z', ru: 'От А до Я', zh: '按名称'),
  'Revenue' => vjodText(context, fr: 'Au box-office', en: 'Box office', ru: 'По сборам', zh: '票房'),
  'Any' => vjodText(context, fr: 'Peu importe', en: words, ru: 'Любое', zh: '不限'),
  'Returning' => vjodText(context, fr: 'En cours', en: words, ru: 'Продолжается', zh: '连载中'),
  'Planned' => vjodText(context, fr: 'Prévue', en: words, ru: 'Запланирован', zh: '计划中'),
  'In Production' => vjodText(context, fr: 'En production', en: words, ru: 'В производстве', zh: '制作中'),
  'Ended' => vjodText(context, fr: 'Terminée', en: words, ru: 'Завершён', zh: '已完结'),
  'Canceled' => vjodText(context, fr: 'Annulée', en: words, ru: 'Отменён', zh: '已取消'),
  'Pilot' => vjodText(context, fr: 'Pilote', en: words, ru: 'Пилот', zh: '试播集'),
  'Under 30m' => vjodText(context, fr: 'Moins de 30 min', en: words, ru: 'До 30 мин', zh: '30分钟以内'),
  '30m to 1h' => vjodText(context, fr: 'De 30 min à 1 h', en: words, ru: 'От 30 мин до 1 ч', zh: '30分钟至1小时'),
  '1h to 2h' => vjodText(context, fr: 'De 1 h à 2 h', en: words, ru: 'От 1 до 2 ч', zh: '1至2小时'),
  'Over 2h' => vjodText(context, fr: 'Plus de 2 h', en: words, ru: 'Больше 2 ч', zh: '2小时以上'),
  'Before 1980' => vjodText(context, fr: 'Avant 1980', en: words, ru: 'До 1980', zh: '1980年以前'),
  _ when RegExp(r'^\d{4}s$').hasMatch(words) => vjodText(
    context,
    fr: 'Années ${words.substring(0, 4)}',
    en: words,
    ru: '${words.substring(0, 4)}-е',
    zh: '${words.substring(0, 4)}年代',
  ),
  _ => words,
};

const _tmdbPosterBase = 'https://image.tmdb.org/t/p/w342';
Color get _navyBackground => AppColorScheme.background;
Color get _seerrAccent => AppColorScheme.statusDownloading;
const _horizontalPadding = 60.0;
const _kCompactBreakpoint = 600.0;

bool _isCompact(BuildContext context) =>
    !PlatformDetection.isTV &&
    (PlatformDetection.useMobileUi ||
        MediaQuery.sizeOf(context).width < _kCompactBreakpoint);

class SeerrBrowseScreen extends StatefulWidget {
  final String? filterId;
  final String? filterName;
  final String? mediaType;
  final String? filterType;

  const SeerrBrowseScreen({
    super.key,
    this.filterId,
    this.filterName,
    this.mediaType,
    this.filterType,
  });

  @override
  State<SeerrBrowseScreen> createState() => _SeerrBrowseScreenState();
}

class _SeerrBrowseScreenState extends State<SeerrBrowseScreen> {
  SeerrBrowseViewModel? _vm;
  bool _initializing = true;
  final _scrollController = ScrollController();
  final _prefs = GetIt.instance<UserPreferences>();
  SeerrDiscoverItem? _focusedItem;

  /// How many times the rest was read without being asked for, to fill a grid
  /// too short to scroll. Past [_maxAutoMore], or once a read fails, a button
  /// under the grid takes over until the next list.
  int _autoMore = 0;
  static const _maxAutoMore = 5;
  bool _moreByHand = false;

  double get _cardWidth {
    final size = _prefs.resolveScreenPosterSize(UserPreferences.seerrPosterSize);
    return size.portraitHeight * (2 / 3);
  }

  final _allLetterFocusNode = FocusNode(debugLabel: 'seerr_alpha_all_letter');

  // La page au style de l'appli.
  final _backNode = FocusNode(debugLabel: 'vjod_browse_back');
  final _moreNode = FocusNode(debugLabel: 'vjod_browse_more');
  final _posters = VjodPosterNodes();

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _prefs.addListener(_onChanged);
    ForYouService.instance.requestedChanges.addListener(_onChanged);
    XtreamCatalog.loaded.addListener(_onChanged);
    _init();
  }

  Future<void> _init() async {
    final repo = await GetIt.instance.getAsync<SeerrRepository>();
    final vm = SeerrBrowseViewModel(
      repo,
      filterId: widget.filterId,
      mediaType: widget.mediaType ?? 'movie',
      filterType: widget.filterType,
    );
    vm.addListener(_onChanged);

    if (!mounted) {
      vm.dispose();
      return;
    }

    setState(() {
      _vm = vm;
      _initializing = false;
    });

    vm.load();
  }

  void _onScroll() {
    final vm = _vm;
    // After a failure, « Réessayer » reads on.
    if (vm == null || vm.state.moreError != null) return;
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 600) {
      vm.loadMore();
    }
  }

  @override
  void dispose() {
    _allLetterFocusNode.dispose();
    _backNode.dispose();
    _moreNode.dispose();
    _posters.dispose();
    _vm?.removeListener(_onChanged);
    _vm?.dispose();
    _prefs.removeListener(_onChanged);
    ForYouService.instance.requestedChanges.removeListener(_onChanged);
    XtreamCatalog.loaded.removeListener(_onChanged);
    _scrollController.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) {
      final state = _vm?.state;
      if (state != null && state.isLoading) {
        _autoMore = 0;
        _moreByHand = false;
      } else if (state?.moreError != null) {
        _moreByHand = true;
      }
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final vm = _vm;
        if (vm == null ||
            _moreByHand ||
            vm.state.isLoading ||
            vm.state.isLoadingMore ||
            !vm.state.canLoadMore) {
          return;
        }
        if (!_scrollController.hasClients) return;
        final pos = _scrollController.position;
        if (pos.maxScrollExtent > 0) return;
        if (_autoMore >= _maxAutoMore) {
          setState(() => _moreByHand = true);
          return;
        }
        _autoMore++;
        vm.loadMore();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!vjodPagesDrawn) return _buildMoonfin(context);
    return RequestInitialFocus(targetNode: _backNode, child: _buildVjod());
  }

  bool get _series => widget.mediaType == 'tv';

  Widget _buildVjod() => VjodPageFrame(
    activeRoute: vjodExplorerShelfRoute,
    glow: const VjodExplorerGlow(),
    builder: (context) {
      final items = _vm?.state.items ?? const <SeerrDiscoverItem>[];
      // Au doigt, le haut défile avec la liste : fixe, il prenait la moitié du
      // Fold fermé.
      final scrolls = PlatformDetection.useMobileUi && items.isNotEmpty;
      final header = _vjodHeader(context, side: scrolls ? 0 : null);
      return QuickReturnWrapper(
        scrollController: _scrollController,
        topFocusNode: items.isEmpty ? null : _posters.of(items.first.id),
        child: scrolls
            ? _vjodGrid(context, header: header)
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [header, Expanded(child: _vjodBody(context))],
              ),
      );
    },
  );

  Widget _vjodHeader(BuildContext context, {double? side}) {
    final l10n = AppLocalizations.of(context);
    final (scale: s, side: _, :narrow) = vjodPageMetrics(context);
    final vm = _vm;
    final state = vm?.state ?? const SeerrBrowseState();
    final sort = vjodText(context, fr: 'Trier', en: 'Sort', ru: 'Сортировка', zh: '排序');
    // Ce qui réduit la liste depuis « Plus » se lit sur le bouton.
    final narrowing = [
      if (state.letterFilter.isNotEmpty) state.letterFilter,
      if (state.hasDiscoverFilters) vjodText(context, fr: 'filtré', en: 'filtered', ru: 'фильтр', zh: '已筛选'),
    ].join(', ');
    return VjodPageHeader(
      title: widget.filterName ?? l10n.browse,
      side: side,
      backNode: _backNode,
      onBack: () => context.popOrHome(),
      filters: VjodSegmented(
        scale: s,
        options: [
          l10n.all,
          vjodText(context, fr: 'Sur le serveur', en: 'On the server', ru: 'На сервере', zh: '服务器上'),
          l10n.seerrRequestedStatus,
        ],
        selected: state.filter.index,
        onSelect: (i) => vm?.setFilter(SeerrBrowseFilter.values[i]),
      ),
      buttons: [
        VjodPageHeader.button(
          label: narrow || vm == null || !vm.sortApplies ? sort : '$sort : ${_sortName(context, vm)}',
          icon: Icons.sort_rounded,
          scale: s,
          onTap: () => unawaited(_pickSort()),
        ),
        VjodPageHeader.button(
          label: narrowing.isEmpty ? l10n.more : '${l10n.more} : $narrowing',
          icon: Icons.more_horiz_rounded,
          scale: s,
          onTap: () => unawaited(_openMore()),
        ),
      ],
    );
  }

  String _sortName(BuildContext context, SeerrBrowseViewModel vm) => _say(context, vm.state.sortBy.label);

  Future<void> _pickSort() async {
    final vm = _vm;
    if (vm == null) return;
    final current = vm.sortApplies ? vm.state.sortBy.value : null;
    final picked = await showVjodActionSheet(
      context,
      title: vjodText(context, fr: 'Trier', en: 'Sort', ru: 'Сортировка', zh: '排序'),
      current: current,
      actions: [
        for (final option in vm.sortOptions)
          VjodSheetAction(
            option.value,
            option.value == current ? Icons.check_rounded : Icons.sort_rounded,
            _say(context, option.label),
          ),
      ],
    );
    if (!mounted || picked == null) return;
    vm.setSortBy(vm.sortOptions.firstWhere((o) => o.value == picked));
  }

  /// « Plus » : les filtres fins et la première lettre.
  Future<void> _openMore() async {
    final vm = _vm;
    if (vm == null) return;
    final l10n = AppLocalizations.of(context);
    final byLetter = vjodText(
      context,
      fr: 'Première lettre du titre',
      en: 'First letter of the title',
      ru: 'Первая буква названия',
      zh: '标题首字母',
    );
    final picked = await showVjodActionSheet(
      context,
      title: l10n.more,
      actions: [
        VjodSheetAction('filter', Icons.filter_list_rounded, l10n.sortAndFilter),
        VjodSheetAction('letter', Icons.sort_by_alpha_rounded, byLetter),
        if (vm.narrowed) VjodSheetAction('clear', Icons.filter_list_off_rounded, l10n.clearFilters),
      ],
    );
    if (!mounted) return;
    switch (picked) {
      case 'filter':
        _showSortDialog(context);
      case 'letter':
        final letter = vm.state.letterFilter;
        final chosen = await showVjodActionSheet(
          context,
          title: byLetter,
          current: letter.isEmpty ? 'all' : letter,
          actions: [
            for (final l in ['all', '#', for (var c = 65; c <= 90; c++) String.fromCharCode(c)])
              VjodSheetAction(
                l,
                l == (letter.isEmpty ? 'all' : letter) ? Icons.check_rounded : Icons.sort_by_alpha_rounded,
                l == 'all' ? l10n.all : l,
              ),
          ],
        );
        if (mounted && chosen != null) vm.setLetterFilter(chosen == 'all' ? '' : chosen);
      case 'clear':
        vm.clearAll();
    }
  }

  Widget _vjodBody(BuildContext context) {
    final vm = _vm;
    final (scale: s, side: _, narrow: _) = vjodPageMetrics(context);
    if (vm == null || ((vm.state.isLoading || vm.state.isLoadingMore) && vm.state.items.isEmpty)) {
      return VjodTitlesSkeleton(series: _series);
    }
    final l10n = AppLocalizations.of(context);
    // Le bouton s'en va pendant la lecture : la sélection reste sur la page.
    void from(VoidCallback read) {
      if (PlatformDetection.isTV) _backNode.requestFocus();
      read();
    }

    if (vm.state.error case final error?) {
      return Center(
        child: VjodRetry(
          art: VjodEmptyArt.server,
          title: vjodText(
            context,
            fr: 'Ce rayon ne s’ouvre pas',
            en: 'This shelf won’t open',
            ru: 'Раздел не открывается',
            zh: '无法打开此分类',
          ),
          message: describeError(error, l10n),
          onRetry: () => from(vm.load),
          scale: s,
        ),
      );
    }
    if (vm.state.items.isEmpty) {
      // On ne lit que quelques pages d'un coup : la suite est à un appui.
      final more = vm.state.canLoadMore;
      return VjodEmpty(
        art: _series ? VjodEmptyArt.serie : VjodEmptyArt.film,
        title: l10n.noResults,
        message: vm.narrowed
            ? vjodText(
                context,
                fr: 'Aucun titre de ce rayon ne correspond à tes choix.',
                en: 'Nothing on this shelf matches your choices.',
                ru: 'Ничего не подходит под твой выбор.',
                zh: '此分类中没有符合条件的内容。',
              )
            : vjodText(
                context,
                fr: 'Ce rayon est vide pour le moment.',
                en: 'This shelf is empty for now.',
                ru: 'Здесь пока пусто.',
                zh: '此分类暂无内容。',
              ),
        action: more
            ? vjodText(context, fr: 'Chercher plus loin', en: 'Look further', ru: 'Искать дальше', zh: '继续查找')
            : vm.narrowed
            ? vjodText(context, fr: 'Tout voir', en: 'See everything', ru: 'Показать всё', zh: '查看全部')
            : null,
        onAction: more
            ? () => from(vm.loadMore)
            : vm.narrowed
            ? () => from(vm.clearAll)
            : null,
        scale: s,
      );
    }
    return _vjodGrid(context);
  }

  Widget _vjodGrid(BuildContext context, {Widget? header}) {
    final l10n = AppLocalizations.of(context);
    final (scale: s, :side, narrow: _) = vjodPageMetrics(context);
    final state = _vm!.state;
    final items = state.items;
    return LayoutBuilder(
      builder: (context, box) => VjodCardPage(
        controller: _scrollController,
        margin: side,
        // La rangée du dessous existe avant que la télécommande y descende.
        cacheExtent: 700 * s,
        parts: [
          ?header,
          vjodTitleShelves(
            context,
            room: box.maxWidth - 2 * side,
            series: _series,
            nodes: _posters,
            count: items.length,
            at: (i) => _vjodTitle(context, items[i], near: i >= items.length - 10),
          ),
          // Un seul et même bouton, avant, pendant et après la lecture : la
          // télécommande garde sa place dessus.
          if (_moreByHand && state.currentPage < state.totalPages)
            Padding(
              padding: EdgeInsets.only(top: 24 * s),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (state.moreError case final error?)
                    Padding(
                      padding: EdgeInsets.only(bottom: 14 * s),
                      child: Text(
                        describeError(error, l10n),
                        style: TextStyle(color: vjodInk.withValues(alpha: 0.7), fontSize: 16 * s),
                      ),
                    ),
                  VjodPageHeader.button(
                    label: state.moreError != null ? l10n.retry : l10n.showMore,
                    icon: state.moreError != null ? Icons.refresh_rounded : Icons.expand_more_rounded,
                    scale: s,
                    node: _moreNode,
                    onTap: () => unawaited(_vm?.loadMore()),
                  ),
                ],
              ),
            ),
          if (state.isLoadingMore)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: CircularProgressIndicator()),
            ),
          SizedBox(height: bottomContentInset(context)),
        ],
      ),
    );
  }

  VjodTitle _vjodTitle(BuildContext context, SeerrDiscoverItem item, {required bool near}) {
    final type = item.mediaType ?? widget.mediaType ?? 'movie';
    final date = item.releaseDate ?? item.firstAirDate ?? '';
    final availability = catalogueAvailability(
      seerrStatus: item.shownStatus,
      hasIptv: providerCopyNow(series: type == 'tv', tmdbId: '${item.id}') != null,
      askedHere: ForYouService.instance.isRequested(type, item.id),
    );
    // Comme dans Films et Séries : les titres pas encore là sont plus sombres,
    // et seul ce qui est demandé le dit.
    final (label, color) = vjodAvailabilityLabel(context, availability);
    final asked = availability == CatalogueAvailability.requested;
    return VjodTitle(
      id: item.id,
      imageUrl: item.posterPath == null ? null : '$_tmdbPosterBase${item.posterPath}',
      title: item.displayTitle,
      detail: vjodNoteAndYear(
        item.voteAverage,
        date.length >= 4 ? date.substring(0, 4) : null,
        AppLocalizations.of(context).localeName,
      ),
      dimmed: catalogueFilterKeeps(3, availability),
      label: asked ? label : null,
      labelColor: color,
      onFocus: () {
        if (near && _vm?.state.moreError == null) unawaited(_vm?.loadMore());
      },
      onTap: () => unawaited(
        context.push(Destinations.seerrMedia('${item.id}', mediaType: type, title: item.displayTitle)),
      ),
    );
  }

  Widget _buildMoonfin(BuildContext context) =>
      RequestInitialFocus(
        child: QuickReturnWrapper(
          scrollController: _scrollController,
          topFocusNode: _allLetterFocusNode,
          child: _buildContent(context),
        ),
      );

  Widget _buildContent(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      backgroundColor: _navyBackground,
      body: Column(
        children: [
          _SeerrBrowseHeader(
            title: widget.filterName ?? l10n.browse,
            focusedItem: _focusedItem,
            filter: _vm?.state.filter ?? SeerrBrowseFilter.all,
            letterFilter: _vm?.state.letterFilter ?? '',
            allLetterFocusNode: _allLetterFocusNode,
            onFilterChanged: (f) => _vm?.setFilter(f),
            onLetterChanged: (l) => _vm?.setLetterFilter(l),
            onHome: () => context.go(Destinations.home),
            onSort: () => _showSortDialog(context),
            onSettings: () => _showSettingsDialog(context),
          ),
          Expanded(child: _buildBody()),
          _SeerrBrowseStatusBar(
            filter: _vm?.state.filter ?? SeerrBrowseFilter.all,
            itemCount: _vm?.state.items.length ?? 0,
          ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    final l10n = AppLocalizations.of(context);
    final vm = _vm;
    if (_initializing || vm == null || ((vm.state.isLoading || vm.state.isLoadingMore) &&
            vm.state.items.isEmpty)) {
      final cardWidth = _cardWidth;
      return SkeletonLibraryGrid(
        cardWidth: cardWidth,
        aspectRatio: 2 / 3,
      );
    }

    final s = vm.state;

    if (s.error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              describeError(s.error!, AppLocalizations.of(context)),
              style: TextStyle(
                color: AppColorScheme.onSurface.withValues(alpha: 0.7),
              ),
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: () => vm.load(),
              child: Text(l10n.retry),
            ),
          ],
        ),
      );
    }

    return _buildGrid(s);
  }

  Widget _buildGrid(SeerrBrowseState s) {
    final l10n = AppLocalizations.of(context);
    if (s.items.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              l10n.noResults,
              style: TextStyle(
                color: AppColorScheme.onSurface.withValues(alpha: 0.7),
              ),
            ),
            // Only so many pages are read in one go: the rest is a press away.
            if (s.canLoadMore) ...[
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: () {
                  // The button goes away while it reads.
                  if (_allLetterFocusNode.context != null) {
                    _allLetterFocusNode.requestFocus();
                  }
                  _vm?.loadMore();
                },
                child: Text(l10n.showMore),
              ),
            ],
          ],
        ),
      );
    }

    final cardWidth = _cardWidth;
    final cardExpansion = GetIt.instance<UserPreferences>()
        .get(UserPreferences.cardFocusExpansion);

    return LayoutBuilder(
      builder: (context, constraints) {
        final isMobile = _isCompact(context);
        final gridPadding = isMobile ? 16.0 : _horizontalPadding;
        final spacing = cardExpansion && !isMobile
            ? MediaCard.focusGap(cardWidth)
            : 12.0;
        final crossAxisCount = ((constraints.maxWidth -
                    gridPadding * 2 +
                    spacing) /
                (cardWidth + spacing))
            .floor()
            .clamp(2, 20);

        final cellWidth =
            (constraints.maxWidth -
                gridPadding * 2 -
                (crossAxisCount - 1) * spacing) /
            crossAxisCount;
        final hasSubtitles = s.items.any(
          (item) => (_cardSubtitle(item)?.isNotEmpty ?? false),
        );
        final textScaler = MediaQuery.textScalerOf(context);
        final textHeight = (hasSubtitles ? 42.0 : 24.0) * textScaler.scale(1.0);
        final imageHeight = cellWidth / (2 / 3);
        final childAspectRatio = cellWidth / (imageHeight + textHeight);
        final upwardGrowth = cardExpansion && !isMobile
            ? (imageHeight * (MediaCard.focusScale - 1))
            : 0.0;
        final rowSpacing = 16.0 + upwardGrowth;
        final topPadding = 20.0 + upwardGrowth;

        return CustomScrollView(
          controller: _scrollController,
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(gridPadding, topPadding, gridPadding, 16),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: crossAxisCount,
                  mainAxisSpacing: rowSpacing,
                  crossAxisSpacing: spacing,
                  childAspectRatio: childAspectRatio,
                ),
                delegate: SliverChildBuilderDelegate((context, index) {
                  final item = s.items[index];
                  final focusColor = GetIt.instance<UserPreferences>()
                    .get(UserPreferences.focusColor).colorValue;
                  final cardExpansion = GetIt.instance<UserPreferences>()
                      .get(UserPreferences.cardFocusExpansion);
                  final resolvedFocusColor = Color(focusColor);
                    final suppressFocusGlow =
                      ThemeRegistry.active.borders.focusGlow.isNotEmpty;
                  return MediaCard(
                    title: item.displayTitle,
                    subtitle: _cardSubtitle(item, l10n),
                    imageUrl:
                        item.posterPath != null
                            ? '$_tmdbPosterBase${item.posterPath}'
                            : null,
                    width: double.infinity,
                    aspectRatio: 2 / 3,
                    seerrMediaType: item.mediaType,
                    seerrStatus: item.shownStatus,
                    focusColor: resolvedFocusColor,
                    cardFocusExpansion: cardExpansion,
                    suppressFocusGlow: suppressFocusGlow,
                    onKeyEvent: (_, event) {
                      // On TV, Back on a grid card sends focus up to the alpha
                      // bar's All chip when it's shown. The next Back, now on
                      // the bar, leaves the screen as usual.
                      if (PlatformDetection.isTV &&
                          event.isActionable &&
                          event.logicalKey.isBackKey &&
                          _allLetterFocusNode.context != null) {
                        _allLetterFocusNode.requestFocus();
                        return KeyEventResult.handled;
                      }
                      return KeyEventResult.ignored;
                    },
                    onFocus: isMobile
                        ? null
                        : () {
                            setState(() => _focusedItem = item);
                            if (index >= s.items.length - 8 &&
                                s.moreError == null) {
                              _vm?.loadMore();
                            }
                          },
                    onHoverStart:
                        isMobile
                            ? null
                            : () => setState(() => _focusedItem = item),
                    onHoverEnd:
                        isMobile
                            ? null
                            : () => setState(() => _focusedItem = null),
                    onTap: () {
                      final mt = item.mediaType ?? widget.mediaType ?? 'movie';
                      context.push(
                        Destinations.seerrMedia(
                          item.id.toString(),
                          mediaType: mt,
                        ),
                      );
                    },
                  );
                }, childCount: s.items.length),
              ),
            ),
            if (s.isLoadingMore)
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(
                    child: CircularProgressIndicator(color: _seerrAccent),
                  ),
                ),
              ),
            // Stays while it reads, so a remote keeps its place on it.
            if (_moreByHand && s.currentPage < s.totalPages)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  child: Column(
                    children: [
                      if (s.moreError case final error?) ...[
                        Text(
                          describeError(error, l10n),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: AppColorScheme.onSurface.withValues(
                              alpha: 0.7,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      ElevatedButton(
                        onPressed: () => _vm?.loadMore(),
                        child: Text(
                          s.moreError != null ? l10n.retry : l10n.showMore,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  static String? _cardSubtitle(SeerrDiscoverItem item, [AppLocalizations? l10n]) {
    final parts = <String>[];
    final date = item.releaseDate ?? item.firstAirDate;
    if (date != null && date.length >= 4) parts.add(date.substring(0, 4));
    if (item.voteAverage != null && item.voteAverage! > 0) {
      parts.add('★ ${item.voteAverage!.toStringAsFixed(1)}');
    }
    final status = item.shownStatus;
    if (status == 4 || status == 5) {
      parts.add(l10n?.seerrAvailableStatus ?? 'Available');
    } else if (status == 2 || status == 3) {
      parts.add(l10n?.seerrRequestedStatus ?? 'Requested');
    }
    return parts.isEmpty ? null : parts.join('  ');
  }

  void _showSortDialog(BuildContext context) {
    showFocusRestoringDialog(context: context, builder: (_) => _SeerrSortDialog(vm: _vm!));
  }

  void _showSettingsDialog(BuildContext context) {
    showFocusRestoringDialog(context: context, builder: (_) => _SeerrSettingsDialog(prefs: _prefs));
  }
}

class _SeerrBrowseHeader extends StatelessWidget {
  final String title;
  final SeerrDiscoverItem? focusedItem;
  final SeerrBrowseFilter filter;
  final String letterFilter;
  final FocusNode? allLetterFocusNode;
  final ValueChanged<SeerrBrowseFilter> onFilterChanged;
  final ValueChanged<String> onLetterChanged;
  final VoidCallback onHome;
  final VoidCallback onSort;
  final VoidCallback onSettings;

  const _SeerrBrowseHeader({
    required this.title,
    this.focusedItem,
    required this.filter,
    required this.letterFilter,
    this.allLetterFocusNode,
    required this.onFilterChanged,
    required this.onLetterChanged,
    required this.onHome,
    required this.onSort,
    required this.onSettings,
  });

  @override
  Widget build(BuildContext context) {
    final isMobile = _isCompact(context);
    final size = MediaQuery.sizeOf(context);
    final isLandscape = size.width > size.height;
    final isCompactLandscape = isMobile && isLandscape;
    final isCompactPortrait = isMobile && !isLandscape;
    final showInlineFilters = !isMobile || isCompactLandscape;
    final showBelowFilters = isCompactPortrait;
    final showInlineAlpha = showInlineFilters;
    final showBelowAlpha = showBelowFilters;
    final topPad = isMobile ? MediaQuery.of(context).padding.top + 8 : 12.0;
    final hPad = isMobile ? 16.0 : _horizontalPadding;

    return Padding(
      padding: EdgeInsets.fromLTRB(hPad, topPad, hPad, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w300,
                  color: AppColorScheme.onSurface,
                ),
              ),
            ],
          ),
          if (!isMobile) ...[
            const SizedBox(height: 6),
            _FocusedItemHud(item: focusedItem),
          ],
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment:
                (isMobile && !showInlineFilters)
                    ? MainAxisAlignment.center
                    : MainAxisAlignment.start,
            children: [
              _ToolbarButton(icon: Icons.home, onTap: onHome),
              const SizedBox(width: 4),
              _ToolbarButton(icon: Icons.sort, onTap: onSort),
              const SizedBox(width: 4),
              _ToolbarButton(icon: Icons.settings, onTap: onSettings),
              if (showInlineFilters) ...[
                const SizedBox(width: 16),
                _SeerrFilterChips(filter: filter, onChanged: onFilterChanged),
              ],
            ],
          ),
          if (showInlineAlpha) ...[
            const SizedBox(height: 8),
            _AlphaPickerBar(
              selected: letterFilter,
              onChanged: onLetterChanged,
              allFocusNode: allLetterFocusNode,
            ),
          ],
          if (showBelowFilters) ...[
            const SizedBox(height: 8),
            _SeerrFilterChips(filter: filter, onChanged: onFilterChanged),
          ],
          if (showBelowAlpha) ...[
            const SizedBox(height: 8),
            _AlphaPickerBar(
              selected: letterFilter,
              onChanged: onLetterChanged,
              allFocusNode: allLetterFocusNode,
            ),
          ],
        ],
      ),
    );
  }
}

class _FocusedItemHud extends StatelessWidget {
  final SeerrDiscoverItem? item;

  const _FocusedItemHud({this.item});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 56,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 200),
        child:
            item == null
                ? const SizedBox.shrink(key: ValueKey('empty'))
                : Column(
                  key: ValueKey(item!.id),
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      item!.displayTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                        color: AppColorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    _MetadataRow(item: item!),
                  ],
                ),
      ),
    );
  }
}

class _MetadataRow extends StatelessWidget {
  final SeerrDiscoverItem item;

  const _MetadataRow({required this.item});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final children = <Widget>[];

    final date = item.releaseDate ?? item.firstAirDate;
    if (date != null && date.length >= 4) {
      children.add(_infoText(date.substring(0, 4)));
    }

    if (item.voteAverage != null && item.voteAverage! > 0) {
      children.add(
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.star, size: 14, color: AppColors.orange500),
            const SizedBox(width: 2),
            _infoText(item.voteAverage!.toStringAsFixed(1)),
          ],
        ),
      );
    }

    final status = item.shownStatus;
    if (status == 4 || status == 5) {
      children.add(_statusBadge(l10n.seerrAvailableStatus, AppColorScheme.statusAvailable));
    } else if (status == 2 || status == 3) {
      children.add(_statusBadge(l10n.seerrRequestedStatus, _seerrAccent));
    }

    final mt = item.mediaType;
    if (mt != null) {
      children.add(_infoText(mt == 'tv' ? l10n.series : l10n.movie));
    }

    return Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: children,
    );
  }

  Widget _infoText(String text) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w500,
        color: AppColorScheme.onSurface.withAlpha(179),
      ),
    );
  }

  Widget _statusBadge(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color,
        borderRadius: AppRadius.circular(4),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w900,
          color: AppColorScheme.onSurface,
        ),
      ),
    );
  }
}

class _SeerrFilterChips extends StatelessWidget {
  final SeerrBrowseFilter filter;
  final ValueChanged<SeerrBrowseFilter> onChanged;

  const _SeerrFilterChips({required this.filter, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _SeerrFilterChip(
          label: l10n.all,
          selected: filter == SeerrBrowseFilter.all,
          onTap: () => onChanged(SeerrBrowseFilter.all),
        ),
        const SizedBox(width: 6),
        _SeerrFilterChip(
          label: l10n.seerrAvailableStatus,
          selected: filter == SeerrBrowseFilter.available,
          onTap: () => onChanged(SeerrBrowseFilter.available),
        ),
        const SizedBox(width: 6),
        _SeerrFilterChip(
          label: l10n.seerrRequestedStatus,
          selected: filter == SeerrBrowseFilter.requested,
          onTap: () => onChanged(SeerrBrowseFilter.requested),
        ),
      ],
    );
  }
}

class _SeerrFilterChip extends StatefulWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _SeerrFilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  State<_SeerrFilterChip> createState() => _SeerrFilterChipState();
}

class _SeerrFilterChipState extends State<_SeerrFilterChip>
    with FocusStateMixin {
  @override
  Widget build(BuildContext context) {
    final focusColor = Color(
      GetIt.instance<UserPreferences>()
          .get(UserPreferences.focusColor)
          .colorValue,
    );
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setHovered(true),
      onExit: (_) => setHovered(false),
      child: Focus(
        onFocusChange: (f) => setFocused(f),
        onKeyEvent: (node, event) {
          if (!event.logicalKey.isSelectKey) return KeyEventResult.ignored;
          // Claim the release and repeats as well, otherwise the focus that
          // gets restored when a dialog closes replays the press underneath.
          if (event is KeyDownEvent) widget.onTap();
          return KeyEventResult.handled;
        },
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: widget.selected
                  ? _seerrAccent
                  : (focused
                        ? AppColorScheme.buttonFocused
                        : AppColorScheme.onSurface.withAlpha(20)),
              borderRadius: AppRadius.circular(14),
              border: showFocusBorder
                  ? Border.fromBorderSide(
                      ThemeRegistry.active.borders.focusBorder.copyWith(
                        color: focusColor,
                        width: 1.5,
                      ),
                    )
                  : null,
            ),
            child: Text(
              widget.label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: widget.selected
                    ? FontWeight.w600
                    : FontWeight.normal,
                color: widget.selected
                    ? AppColorScheme.onSurface
                    : (focused
                          ? AppColorScheme.onButtonFocused
                          : AppColorScheme.onSurface.withAlpha(179)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AlphaPickerBar extends StatelessWidget {
  final String selected;
  final ValueChanged<String> onChanged;
  final FocusNode? allFocusNode;

  const _AlphaPickerBar({
    required this.selected,
    required this.onChanged,
    this.allFocusNode,
  });

  static const _letters = [
    '',
    '#',
    'A',
    'B',
    'C',
    'D',
    'E',
    'F',
    'G',
    'H',
    'I',
    'J',
    'K',
    'L',
    'M',
    'N',
    'O',
    'P',
    'Q',
    'R',
    'S',
    'T',
    'U',
    'V',
    'W',
    'X',
    'Y',
    'Z',
  ];

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children:
            _letters.map((letter) {
              final isSelected = selected == letter;
              return _AlphaLetterButton(
                label: letter.isEmpty ? l10n.all : letter,
                isSelected: isSelected,
                onTap: () => onChanged(letter),
                focusNode: letter.isEmpty ? allFocusNode : null,
              );
            }).toList(),
      ),
    );
  }
}

class _AlphaLetterButton extends StatefulWidget {
  final String label;
  final bool isSelected;
  final VoidCallback onTap;
  final FocusNode? focusNode;

  const _AlphaLetterButton({
    required this.label,
    required this.isSelected,
    required this.onTap,
    this.focusNode,
  });

  @override
  State<_AlphaLetterButton> createState() => _AlphaLetterButtonState();
}

class _AlphaLetterButtonState extends State<_AlphaLetterButton>
    with FocusStateMixin {
  @override
  Widget build(BuildContext context) {
    final focusColor =
        Color(
          GetIt.instance<UserPreferences>().get(UserPreferences.focusColor).colorValue,
        );
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setHovered(true),
      onExit: (_) => setHovered(false),
      child: Focus(
        focusNode: widget.focusNode,
        onFocusChange: (f) => setFocused(f),
        onKeyEvent: (node, event) {
          if (!event.logicalKey.isSelectKey) return KeyEventResult.ignored;
          // Claim the release and repeats as well, otherwise the focus that
          // gets restored when a dialog closes replays the press underneath.
          if (event is KeyDownEvent) widget.onTap();
          return KeyEventResult.handled;
        },
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            constraints: const BoxConstraints(minWidth: 30),
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: widget.isSelected
                  ? AppColorScheme.onSurface.withAlpha(26)
                  : null,
              borderRadius: AppRadius.circular(4),
              border:
                  showFocusBorder
                      ? Border.fromBorderSide(
                          ThemeRegistry.active.borders.focusBorder.copyWith(
                            color: focusColor,
                            width: 1.5,
                          ),
                        )
                      : null,
            ),
            child: Text(
              widget.label,
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                fontSize: 15,
                fontWeight:
                    widget.isSelected ? FontWeight.w700 : FontWeight.w500,
                color:
                    widget.isSelected
                        ? _seerrAccent
                        : AppColorScheme.onSurface.withAlpha(140),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ToolbarButton extends StatefulWidget {
  final IconData icon;
  final VoidCallback onTap;

  const _ToolbarButton({required this.icon, required this.onTap});

  @override
  State<_ToolbarButton> createState() => _ToolbarButtonState();
}

class _ToolbarButtonState extends State<_ToolbarButton> with FocusStateMixin {

  @override
  Widget build(BuildContext context) {
    final focusColor =
        Color(GetIt.instance<UserPreferences>().get(UserPreferences.focusColor).colorValue);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setHovered(true),
      onExit: (_) => setHovered(false),
      child: Focus(
        onFocusChange: (f) => setFocused(f),
        onKeyEvent: (node, event) {
          if (!event.logicalKey.isSelectKey) return KeyEventResult.ignored;
          // Claim the release and repeats as well, otherwise the focus that
          // gets restored when a dialog closes replays the press underneath.
          if (event is KeyDownEvent) widget.onTap();
          return KeyEventResult.handled;
        },
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: focused
                  ? AppColorScheme.buttonFocused
                  : Colors.transparent,
              borderRadius: AppRadius.circular(6),
              border: showFocusBorder
                  ? Border.fromBorderSide(
                      ThemeRegistry.active.borders.focusBorder.copyWith(
                        color: focusColor,
                        width: 1.5,
                      ),
                    )
                  : null,
            ),
            child: Icon(
              widget.icon,
              size: 28,
              color: focused
                  ? AppColorScheme.onButtonFocused
                  : AppColorScheme.onSurface.withAlpha(128),
            ),
          ),
        ),
      ),
    );
  }
}

class _SeerrBrowseStatusBar extends StatelessWidget {
  final SeerrBrowseFilter filter;
  final int itemCount;

  const _SeerrBrowseStatusBar({required this.filter, required this.itemCount});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final hPad = _isCompact(context) ? 16.0 : _horizontalPadding;
    final filterLabel = switch (filter) {
      SeerrBrowseFilter.all => l10n.all,
      SeerrBrowseFilter.available => l10n.seerrAvailableStatus,
      SeerrBrowseFilter.requested => l10n.seerrRequestedStatus,
    };
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: hPad, vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            filterLabel,
            style: TextStyle(
              fontSize: 11,
              color: AppColorScheme.onSurface.withAlpha(77),
            ),
          ),
          Text(
            l10n.itemsCount(itemCount),
            style: TextStyle(
              fontSize: 13,
              color: AppColorScheme.onSurface.withAlpha(115),
            ),
          ),
        ],
      ),
    );
  }
}

class _SeerrSortDialog extends StatefulWidget {
  final SeerrBrowseViewModel vm;

  const _SeerrSortDialog({required this.vm});

  @override
  State<_SeerrSortDialog> createState() => _SeerrSortDialogState();
}

class _SeerrSortDialogState extends State<_SeerrSortDialog> {
  bool _popped = false;
  bool _genresExpanded = false;
  bool _languagesExpanded = false;

  @override
  void initState() {
    super.initState();
    widget.vm.addListener(_rebuild);
    unawaited(widget.vm.ensureFilterOptionsLoaded());
  }

  @override
  void dispose() {
    widget.vm.removeListener(_rebuild);
    super.dispose();
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final vm = widget.vm;
    final s = vm.state;
    final dialogWidth = (MediaQuery.sizeOf(context).width - 32).clamp(
      280.0,
      380.0,
    );
    return Dialog(
      backgroundColor: AppColorScheme.surface.withValues(alpha: 0.9),
      shape: RoundedRectangleBorder(
        borderRadius: AppRadius.circular(20),
        side: ThemeRegistry.active.borders.chipBorder,
      ),
      child: SizedBox(
        width: dialogWidth,
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 20),
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
              child: Text(
                l10n.sortAndFilter,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                  color: AppColorScheme.onSurface,
                ),
              ),
            ),
            Divider(color: AppColorScheme.onSurface.withAlpha(20)),
            ...vm.sortOptions.map((option) {
              final base = option.value.split('.').first;
              final isSelected =
                  vm.sortApplies && s.sortBy.value.split('.').first == base;
              final isAsc = s.sortBy.value.endsWith('.asc');
              return _radioTile(
                label: _say(context, option.label),
                selected: isSelected,
                trailing: isSelected
                    ? Icon(
                        isAsc ? Icons.arrow_upward : Icons.arrow_downward,
                        size: 16,
                        color: _seerrAccent,
                      )
                    : null,
                onTap: () {
                  if (_popped) return;
                  _popped = true;
                  // Tapping the active choice flips direction instead of
                  // reselecting the same sort.
                  if (isSelected) {
                    final newDir = isAsc ? 'desc' : 'asc';
                    vm.setSortBy(
                      SeerrSortOption(option.label, '$base.$newDir'),
                    );
                  } else {
                    vm.setSortBy(option);
                  }
                  Navigator.of(context).pop();
                },
              );
            }),
            ..._filterSections(l10n, vm, s),
          ],
        ),
      ),
    );
  }

  List<Widget> _filterSections(
    AppLocalizations l10n,
    SeerrBrowseViewModel vm,
    SeerrBrowseState s,
  ) {
    final divider = Divider(color: AppColorScheme.onSurface.withAlpha(20));
    return [
      if (vm.filterGenres.isNotEmpty) ...[
        divider,
        _expanderTile(
          label: l10n.genres,
          count: s.genreIds.length,
          expanded: _genresExpanded,
          onTap: () => setState(() => _genresExpanded = !_genresExpanded),
        ),
        if (_genresExpanded)
          for (final genre in vm.filterGenres)
            _checkTile(
              label: genre.name,
              checked: s.genreIds.contains(genre.id),
              onTap: () => vm.toggleGenre(genre.id),
            ),
      ],
      if (vm.mediaType == 'tv') ...[
        divider,
        _sectionHeader(l10n.seriesStatus),
        for (final status in SeerrTvStatus.values)
          _checkTile(
            label: _say(context, status.displayName),
            checked: s.tvStatuses.contains(status),
            onTap: () => vm.toggleTvStatus(status),
          ),
      ],
      divider,
      _sectionHeader(l10n.seerrReleased),
      for (final window in SeerrReleaseWindow.values)
        _radioTile(
          label: _say(context, window.displayName),
          selected: s.released == window,
          onTap: () => vm.setReleased(window),
        ),
      divider,
      _sectionHeader(l10n.seerrMinRating),
      for (final rating in SeerrMinRating.values)
        _radioTile(
          label: _say(context, rating.displayName),
          selected: s.minRating == rating,
          onTap: () => vm.setMinRating(rating),
        ),
      divider,
      _sectionHeader(l10n.seerrMinVotes),
      for (final votes in SeerrMinVotes.values)
        _radioTile(
          label: _say(context, votes.displayName),
          selected: s.minVotes == votes,
          onTap: () => vm.setMinVotes(votes),
        ),
      divider,
      _sectionHeader(l10n.seerrRuntime),
      for (final runtime in SeerrRuntimeFilter.values)
        _radioTile(
          label: _say(context, runtime.displayName),
          selected: s.runtime == runtime,
          onTap: () => vm.setRuntime(runtime),
        ),
      if (vm.filterLanguages.isNotEmpty) ...[
        divider,
        _expanderTile(
          label: l10n.seerrOriginalLanguage,
          count: s.languageCode.isEmpty ? 0 : 1,
          expanded: _languagesExpanded,
          onTap: () => setState(() => _languagesExpanded = !_languagesExpanded),
        ),
        if (_languagesExpanded) ...[
          _radioTile(
            label: l10n.all,
            selected: s.languageCode.isEmpty,
            onTap: () => vm.setLanguage(''),
          ),
          for (final language in vm.filterLanguages)
            _radioTile(
              label: language.name,
              selected: s.languageCode == language.code,
              onTap: () => vm.setLanguage(language.code),
            ),
        ],
      ],
      if (s.hasDiscoverFilters) ...[
        divider,
        InkWell(
          onTap: () {
            if (_popped) return;
            _popped = true;
            vm.clearDiscoverFilters();
            Navigator.of(context).pop();
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
            child: Row(
              children: [
                Icon(Icons.filter_alt_off, size: 18, color: _seerrAccent),
                const SizedBox(width: 12),
                Text(
                  l10n.clearFilters,
                  style: TextStyle(fontSize: 15, color: _seerrAccent),
                ),
              ],
            ),
          ),
        ),
      ],
    ];
  }

  Widget _sectionHeader(String title) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 12, 24, 4),
    child: Text(
      title,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w500,
        color: AppColorScheme.onSurface.withValues(alpha: 0.72),
      ),
    ),
  );

  Widget _expanderTile({
    required String label,
    required int count,
    required bool expanded,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 12),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: AppColorScheme.onSurface.withValues(alpha: 0.72),
                ),
              ),
            ),
            if (count > 0)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Text(
                  '$count',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: _seerrAccent,
                  ),
                ),
              ),
            Icon(
              expanded ? Icons.expand_less : Icons.expand_more,
              size: 18,
              color: AppColorScheme.onSurface.withValues(alpha: 0.72),
            ),
          ],
        ),
      ),
    );
  }

  Widget _checkTile({
    required String label,
    required bool checked,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 18,
              height: 18,
              decoration: BoxDecoration(
                borderRadius: AppRadius.circular(4),
                border: Border.fromBorderSide(
                  ThemeRegistry.active.borders.chipBorder.copyWith(
                    color: checked
                        ? _seerrAccent
                        : AppColorScheme.onSurface.withAlpha(128),
                    width: 2,
                  ),
                ),
                color: checked ? _seerrAccent : Colors.transparent,
              ),
              child: checked
                  ? Icon(
                      Icons.check,
                      size: 14,
                      color: AppColorScheme.onSurface,
                    )
                  : null,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 15,
                  color: AppColorScheme.onSurface.withValues(
                    alpha: checked ? 1 : 0.72,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _radioTile({
    required String label,
    required bool selected,
    Widget? trailing,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 18,
              height: 18,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.fromBorderSide(
                  ThemeRegistry.active.borders.chipBorder.copyWith(
                    color: selected
                        ? _seerrAccent
                        : AppColorScheme.onSurface.withAlpha(128),
                    width: 2,
                  ),
                ),
                color: selected ? _seerrAccent : Colors.transparent,
              ),
              child:
                  selected
                      ? Center(
                        child: Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: AppColorScheme.onSurface,
                          ),
                        ),
                      )
                      : null,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 15,
                  color: selected
                      ? AppColorScheme.onSurface
                      : AppColorScheme.onSurface.withAlpha(179),
                ),
              ),
            ),
            if (trailing != null) ...[const SizedBox(width: 12), trailing],
          ],
        ),
      ),
    );
  }
}

class _SeerrSettingsDialog extends StatefulWidget {
  final UserPreferences prefs;

  const _SeerrSettingsDialog({required this.prefs});

  @override
  State<_SeerrSettingsDialog> createState() => _SeerrSettingsDialogState();
}

class _SeerrSettingsDialogState extends State<_SeerrSettingsDialog> {
  bool _popped = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final current =
        widget.prefs.resolveScreenPosterSize(UserPreferences.seerrPosterSize);
    final dialogWidth = (MediaQuery.sizeOf(context).width - 32).clamp(
      280.0,
      380.0,
    );

    return Dialog(
      backgroundColor: AppColorScheme.surface.withValues(alpha: 0.9),
      shape: RoundedRectangleBorder(
        borderRadius: AppRadius.circular(20),
        side: ThemeRegistry.active.borders.chipBorder,
      ),
      child: SizedBox(
        width: dialogWidth,
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 20),
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
              child: Text(
                l10n.seerrSettings,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                  color: AppColorScheme.onSurface,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
              child: Text(
                l10n.posterSize,
                style: TextStyle(
                  fontSize: 14,
                  color: AppColorScheme.onSurface.withValues(alpha: 0.7),
                ),
              ),
            ),
            Divider(color: AppColorScheme.onSurface.withAlpha(20)),
            for (final option in PosterSize.gridValues)
              _settingsRadioTile(
                label: _posterSizeLabel(option, l10n),
                selected: current == option,
                onTap: () async {
                  if (_popped) return;
                  _popped = true;
                  await widget.prefs.set(
                    UserPreferences.seerrPosterSize,
                    option,
                  );
                  if (context.mounted) {
                    Navigator.of(context).pop();
                  }
                },
              ),
          ],
        ),
      ),
    );
  }

  static String _posterSizeLabel(PosterSize size, AppLocalizations l10n) => switch (size) {
    PosterSize.small => l10n.small,
    PosterSize.medium => l10n.medium,
    PosterSize.large => l10n.large,
    PosterSize.extraLarge || PosterSize.grandparents => l10n.extraLarge,
  };

  Widget _settingsRadioTile({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 18,
              height: 18,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.fromBorderSide(
                  ThemeRegistry.active.borders.chipBorder.copyWith(
                    color: selected
                        ? _seerrAccent
                        : AppColorScheme.onSurface.withAlpha(128),
                    width: 2,
                  ),
                ),
                color: selected ? _seerrAccent : Colors.transparent,
              ),
              child:
                  selected
                      ? Center(
                        child: Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: AppColorScheme.onSurface,
                          ),
                        ),
                      )
                      : null,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 15,
                  color: selected
                      ? AppColorScheme.onSurface
                      : AppColorScheme.onSurface.withAlpha(179),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
