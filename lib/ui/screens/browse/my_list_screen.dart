import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:server_core/server_core.dart';

import '../../../data/models/aggregated_item.dart';
import '../../../data/repositories/item_mutation_repository.dart';
import '../../../data/repositories/seerr_repository.dart';
import '../../../data/services/seerr/for_you_service.dart';
import '../../../data/services/plugin_sync_service.dart';
import '../../../data/services/seerr/seerr_age_gate.dart';
import '../../../data/services/vjod/catalogue_availability.dart';
import '../../../data/services/vjod/xtream_catalog.dart' show XtreamCatalog;
import '../../../data/utils/blocked_ratings.dart';
import '../../../data/viewmodels/my_list_view_model.dart';
import '../../../l10n/app_localizations.dart';
import '../../../preference/preference_constants.dart';
import '../../../preference/seerr_preferences.dart';
import '../../../preference/user_preferences.dart';
import '../../../util/platform_detection.dart';
import '../../../util/vjod_text.dart';
import '../../navigation/destinations.dart';
import '../../navigation/route_lifecycle_observer.dart';
import '../../widgets/bottom_nav/bottom_navbar.dart';
import '../../widgets/focus/request_initial_focus.dart';
import '../../widgets/quick_return_wrapper.dart';
import '../../widgets/vjod/provider_play.dart';
import '../../widgets/vjod/vjod_action_sheet.dart';
import '../../widgets/vjod/vjod_card_lines.dart';
import '../../widgets/vjod/vjod_empty.dart';
import '../../widgets/vjod/vjod_page.dart';
import '../../widgets/vjod/vjod_retry.dart';
import '../../widgets/vjod/vjod_section.dart';
import '../../widgets/vjod/vjod_widgets.dart';

const _tmdbPoster = 'https://image.tmdb.org/t/p/w342';

/// « Ma liste » : tout ce qu'on a mis de côté, sur le serveur ou pas encore.
/// Chaque affiche dit d'où vient le titre.
class MyListScreen extends StatefulWidget {
  const MyListScreen({super.key});

  @override
  State<MyListScreen> createState() => _MyListScreenState();
}

class _MyListScreenState extends State<MyListScreen> with RouteAware {
  late final MyListViewModel _vm;
  final _scroll = ScrollController();
  final _backNode = FocusNode(debugLabel: 'my_list_back');
  final _posters = VjodPosterNodes();
  PageRoute<dynamic>? _route;

  /// Seerr a échoué : lui redemander si ce profil y est connecté.
  bool _askAgain = false;

  /// La sorte choisie, ou null pour tout voir.
  MyListKind? _only;

  @override
  void initState() {
    super.initState();
    final getIt = GetIt.instance;
    final prefs = getIt<UserPreferences>();
    _vm = MyListViewModel(
      client: getIt<MediaServerClient>(),
      prefs: prefs,
      mutations: getIt<ItemMutationRepository>(),
      seerr: _connectSeerr,
      hideAdult: () => !getIt.isRegistered<SeerrPreferences>() || getIt<SeerrPreferences>().blockNsfw,
      ageAllows: (type, id) => _ageGate?.allows(type, id) ?? !activeParentalFilter.isActive,
    )..addListener(_onChanged);
    _ageGate?.addListener(_vm.refilter);
    XtreamCatalog.loaded.addListener(_onChanged);
    ForYouService.instance.requestedChanges.addListener(_onChanged);
    unawaited(_vm.load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is! PageRoute<dynamic> || route == _route) return;
    if (_route != null) pageRouteLifecycleObserver.unsubscribe(this);
    _route = route;
    pageRouteLifecycleObserver.subscribe(this, route);
  }

  /// De retour d'une fiche, où « Ma liste » a pu changer.
  @override
  void didPopNext() => unawaited(_vm.load());

  @override
  void dispose() {
    pageRouteLifecycleObserver.unsubscribe(this);
    XtreamCatalog.loaded.removeListener(_onChanged);
    ForYouService.instance.requestedChanges.removeListener(_onChanged);
    _ageGate?.removeListener(_vm.refilter);
    _vm
      ..removeListener(_onChanged)
      ..dispose();
    _scroll.dispose();
    _backNode.dispose();
    _posters.dispose();
    super.dispose();
  }

  final SeerrAgeGate? _ageGate = GetIt.instance.isRegistered<SeerrAgeGate>() ? GetIt.instance<SeerrAgeGate>() : null;

  bool get _kids => GetIt.instance<UserPreferences>().get(UserPreferences.kidsModeEnabled);

  Future<SeerrRepository?> _connectSeerr() async {
    final getIt = GetIt.instance;
    // Seerr ne dit pas l'âge des titres : rien de lui en mode enfant.
    if (_kids || !getIt.isRegistered<SeerrRepository>()) return null;
    final seerr = await getIt.getAsync<SeerrRepository>();
    // Après une panne, sa dernière réponse ne vaut plus : la session a pu expirer.
    final again = _askAgain;
    _askAgain = false;
    await seerr.ensureInitialized(force: again);
    if (seerr.isAvailable) return seerr;
    if (seerr.signInLost) throw const SeerrSilent(signedOut: true);
    // Un serveur sans Seerr, ou un profil qui n'y est pas connecté : ce n'est
    // pas une panne.
    if (seerr.serverReportsEnabled || !getIt<PluginSyncService>().seerrAvailable) return null;
    throw const SeerrSilent();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  /// Le bouton pressé s'en va : la sélection reste sur la page.
  void _retry() {
    _askAgain = _vm.wishedFailed;
    if (PlatformDetection.isTV) _backNode.requestFocus();
    unawaited(_vm.load());
  }

  @override
  Widget build(BuildContext context) => RequestInitialFocus(
    targetNode: _backNode,
    child: VjodPageFrame(
      activeRoute: Destinations.allFavorites,
      glow: const Positioned.fill(child: VjodSectionGlow(VjodSection.accueil)),
      builder: (context) {
        final present = [for (final kind in MyListKind.values) if (_vm.of(kind).isNotEmpty) kind];
        // Le dernier titre d'une sorte retiré, on revoit tout.
        final only = present.contains(_only) ? _only : null;
        final shown = only == null ? present : [only];
        final filled = shown.isNotEmpty;
        // Au doigt, le haut défile avec la liste.
        final scrolls = PlatformDetection.useMobileUi && filled;
        final header = _header(context, present, only, side: scrolls ? 0 : null);
        return QuickReturnWrapper(
          scrollController: _scroll,
          topFocusNode: filled ? _posters.of(_vm.of(shown.first).first.id) : null,
          child: scrolls
              ? _list(context, shown, header: header)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [header, Expanded(child: filled ? _list(context, shown) : _without(context))],
                ),
        );
      },
    ),
  );

  Widget _header(
    BuildContext context,
    List<MyListKind> present,
    MyListKind? only, {
    double? side,
  }) {
    final l10n = AppLocalizations.of(context);
    final (scale: s, side: _, :narrow) = vjodPageMetrics(context);
    final sort = vjodText(context, fr: 'Trier', en: 'Sort', ru: 'Сортировка', zh: '排序');
    final total = _vm.entries.length;
    return VjodPageHeader(
      title: vjodMyListName(context),
      count: total < 2 ? null : vjodText(context, fr: '$total titres', en: '$total titles', ru: 'Всего: $total', zh: '$total 部'),
      side: side,
      backNode: _backNode,
      onBack: () => context.popOrHome(),
      filters: present.length < 2
          ? null
          : VjodSegmented(
              scale: s,
              options: [l10n.all, for (final type in present) _name(type, l10n)],
              selected: only == null ? 0 : 1 + present.indexOf(only),
              onSelect: (i) {
                setState(() => _only = i == 0 ? null : present[i - 1]);
                if (_scroll.hasClients) _scroll.jumpTo(0);
              },
            ),
      buttons: [
        if (total > 1)
          VjodPageHeader.button(
            label: narrow ? sort : '$sort : ${_sortName(context, _vm.sort)}',
            icon: Icons.sort_rounded,
            scale: s,
            onTap: () => unawaited(_pickSort()),
          ),
      ],
    );
  }

  String _name(MyListKind kind, AppLocalizations l10n) => switch (kind) {
    MyListKind.films => l10n.vjodTabMovies,
    MyListKind.series => l10n.vjodTabSeries,
    MyListKind.episodes => l10n.episodes,
    MyListKind.collections => l10n.collections,
    MyListKind.people => l10n.people,
    MyListKind.music => l10n.music,
    MyListKind.others => vjodText(context, fr: 'Autres', en: 'Others', ru: 'Другое', zh: '其他'),
  };

  String _sortName(BuildContext context, LibrarySortBy sort) => switch (sort) {
    LibrarySortBy.communityRating => vjodText(context, fr: 'Les mieux notés', en: 'Best rated', ru: 'С лучшей оценкой', zh: '评分最高'),
    LibrarySortBy.premiereDate => vjodText(context, fr: 'Les plus récents', en: 'Newest', ru: 'Самые новые', zh: '最新上映'),
    _ => vjodText(context, fr: 'De A à Z', en: 'A to Z', ru: 'От А до Я', zh: '按名称'),
  };

  Future<void> _pickSort() async {
    final picked = await showVjodActionSheet(
      context,
      title: vjodText(context, fr: 'Trier', en: 'Sort', ru: 'Сортировка', zh: '排序'),
      current: _vm.sort.name,
      actions: [
        for (final sort in myListSorts)
          VjodSheetAction(
            sort.name,
            sort == _vm.sort ? Icons.check_rounded : Icons.sort_rounded,
            _sortName(context, sort),
          ),
      ],
    );
    if (!mounted || picked == null) return;
    await _vm.setSort(LibrarySortBy.values.byName(picked));
    if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
  }

  /// Rien à montrer : la lecture, une panne, ou une liste vide.
  Widget _without(BuildContext context) {
    final (scale: s, side: _, narrow: _) = vjodPageMetrics(context);
    if (_vm.loading) return const VjodTitlesSkeleton();
    if (_vm.serverFailed || _vm.wishedFailed) {
      return Center(
        child: VjodRetry(
          art: VjodEmptyArt.server,
          title: vjodText(
            context,
            fr: 'Ta liste ne s’ouvre pas',
            en: 'Your list won’t open',
            ru: 'Список не открывается',
            zh: '无法打开清单',
          ),
          message: _missing(context),
          onRetry: _retry,
          scale: s,
        ),
      );
    }
    return VjodEmpty(
      art: VjodEmptyArt.film,
      title: vjodText(context, fr: 'Ta liste est vide', en: 'Your list is empty', ru: 'Список пуст', zh: '清单为空'),
      message: _kids
          ? vjodText(
              context,
              fr: 'Sur la fiche d’un film ou d’une série, appuie sur « Ma liste » : tu le retrouveras ici.',
              en: 'On the page of a film or series, press “My list”: you will find it here.',
              ru: 'На странице фильма или сериала нажми «Мой список»: он появится здесь.',
              zh: '在影片或剧集页面点按“我的清单”，就会出现在这里。',
            )
          : vjodText(
        context,
        fr: 'Sur la fiche d’un film ou d’une série, appuie sur « Ma liste » : tu le retrouveras ici, même s’il n’est pas encore sur le serveur.',
        en: 'On the page of a film or series, press “My list”: you will find it here, even if the server doesn’t have it yet.',
        ru: 'На странице фильма или сериала нажми «Мой список»: он появится здесь, даже если его ещё нет на сервере.',
        zh: '在影片或剧集页面点按“我的清单”，即使服务器上还没有，也会出现在这里。',
      ),
      // Le catalogue est fermé en mode enfant.
      action: _kids ? null : vjodText(context, fr: 'Voir les films', en: 'See films', ru: 'Смотреть фильмы', zh: '查看电影'),
      onAction: () => context.navigateTopLevel(Destinations.catalogueFor(tv: false)),
      scale: s,
    );
  }

  /// Ce qui manque, selon qui n'a pas répondu.
  String _missing(BuildContext context) => _vm.serverFailed && _vm.wishedFailed
      ? vjodText(
          context,
          fr: 'Le serveur ne répond pas pour le moment.',
          en: 'The server can’t be reached right now.',
          ru: 'Сервер сейчас недоступен.',
          zh: '暂时无法连接服务器。',
        )
      : _vm.serverFailed
      ? vjodText(
          context,
          fr: 'Il manque des titres : le serveur ne les a pas tous donnés.',
          en: 'Some titles are missing: the server did not send them all.',
          ru: 'Не хватает части списка: сервер прислал не всё.',
          zh: '部分内容缺失：服务器未全部返回。',
        )
      : _vm.signedOut
      ? vjodText(
          context,
          fr: 'Il manque les titres qui ne sont pas sur le serveur : ta connexion à Seerr a expiré. Reconnecte-la dans les paramètres.',
          en: 'Titles the server doesn’t have are missing: your Seerr sign-in has expired. Sign in again in the settings.',
          ru: 'Нет названий, которых нет на сервере: вход в Seerr устарел. Войди снова в настройках.',
          zh: '缺少服务器上没有的内容：Seerr 登录已过期，请在设置中重新登录。',
        )
      : vjodText(
          context,
          fr: 'Il manque les titres qui ne sont pas sur le serveur : Seerr ne répond pas.',
          en: 'Titles the server doesn’t have are missing: Seerr isn’t answering.',
          ru: 'Нет названий, которых нет на сервере: Seerr не отвечает.',
          zh: '缺少服务器上没有的内容：Seerr 没有响应。',
        );

  Widget _list(BuildContext context, List<MyListKind> shown, {Widget? header}) {
    final l10n = AppLocalizations.of(context);
    final (scale: s, :side, narrow: _) = vjodPageMetrics(context);
    return LayoutBuilder(
      builder: (context, box) => VjodCardPage(
        controller: _scroll,
        margin: side,
        // La rangée du dessous existe avant que la télécommande y descende.
        cacheExtent: 700 * s,
        parts: [
          ?header,
          if (_vm.serverFailed || _vm.wishedFailed)
            Padding(
              padding: EdgeInsets.only(top: 12 * s, bottom: 8 * s),
              child: VjodRetry(
                message: _missing(context),
                alignment: CrossAxisAlignment.start,
                scale: s,
                onRetry: _retry,
              ),
            ),
          for (final type in shown) ...[
            if (shown.length > 1)
              Padding(
                padding: EdgeInsets.only(top: 12 * s),
                child: Text(
                  _name(type, l10n),
                  style: TextStyle(color: vjodInk, fontSize: 22 * s, fontWeight: FontWeight.w700),
                ),
              ),
            _shelves(context, _vm.of(type), type, box.maxWidth - 2 * side),
          ],
          SizedBox(height: bottomContentInset(context)),
        ],
      ),
    );
  }

  Widget _shelves(BuildContext context, List<MyListEntry> list, MyListKind type, double room) =>
      vjodTitleShelves(
        context,
        room: room,
        series: type == MyListKind.series,
        nodes: _posters,
        count: list.length,
        at: (i) => _title(context, list[i]),
      );

  VjodTitle _title(BuildContext context, MyListEntry entry) {
    final server = entry.server;
    final wished = entry.wished;
    final movieOrSeries = entry.kind == MyListKind.films || entry.kind == MyListKind.series;
    final availability = server != null
        ? CatalogueAvailability.server
        : catalogueAvailability(
            seerrStatus: wished!.shownStatus,
            hasIptv: providerCopyNow(series: entry.seerrType == 'tv', tmdbId: '${wished.id}') != null,
            askedHere: ForYouService.instance.isRequested(entry.seerrType, wished.id),
          );
    final (label, color) = vjodAvailabilityLabel(context, availability);
    final episode = server?.type == 'Episode' || server?.type == 'Season' ? server : null;
    return VjodTitle(
      id: entry.id,
      imageUrl: server != null
          ? _serverImage(server)
          : wished!.posterPath == null
          ? null
          : '$_tmdbPoster${wished.posterPath}',
      title: episode?.seriesName ?? entry.title,
      // Un épisode dit lequel ; un acteur ou un album, rien de plus.
      detail: episode != null ? _episodeDetail(context, episode) : '',
      label: !movieOrSeries
          ? null
          : server?.isPlayed ?? false
          ? '$label · ${vjodText(context, fr: 'vu', en: 'watched', ru: 'просмотрено', zh: '已看')}'
          : label,
      labelColor: color,
      dimmed: catalogueFilterKeeps(3, availability),
      onTap: () => _open(entry),
      onLongPress: () => unawaited(_options(entry)),
    );
  }

  String _episodeDetail(BuildContext context, AggregatedItem episode) => [
    if (episode.type == 'Episode') ...[
      if (episode.parentIndexNumber case final season?) 'S$season',
      if (episode.indexNumber case final number?) 'É$number',
    ],
    episode.name,
  ].join(' · ');

  String? _serverImage(AggregatedItem item) {
    final api = GetIt.instance<MediaServerClient>().imageApi;
    if (item.type == 'Episode' || (item.type == 'Season' && item.primaryImageTag == null)) {
      final series = item.seriesId;
      final tag = item.seriesPrimaryImageTag;
      if (series != null && tag != null) return api.getPrimaryImageUrl(series, maxWidth: 400, tag: tag);
    }
    final tag = item.primaryImageTag;
    return tag == null ? null : api.getPrimaryImageUrl(item.id, maxWidth: 400, tag: tag);
  }

  void _open(MyListEntry entry) {
    final server = entry.server;
    unawaited(
      context.push(
        server != null
            ? Destinations.itemOrPhoto(
                server.id,
                serverId: server.serverId,
                type: server.type,
                channelId: server.channelId,
              )
            : Destinations.seerrMedia('${entry.wished!.id}', mediaType: entry.seerrType, title: entry.title),
      ),
    );
  }

  Future<void> _options(MyListEntry entry) async {
    final picked = await showVjodActionSheet(
      context,
      title: entry.title,
      actions: [
        VjodSheetAction(
          'open',
          Icons.info_outline_rounded,
          vjodText(context, fr: 'Ouvrir la fiche', en: 'Open its page', ru: 'Открыть страницу', zh: '打开详情'),
        ),
        VjodSheetAction(
          'remove',
          Icons.playlist_remove_rounded,
          vjodText(context, fr: 'Retirer de ma liste', en: 'Remove from my list', ru: 'Убрать из моего списка', zh: '从我的清单移除'),
        ),
      ],
    );
    if (!mounted) return;
    switch (picked) {
      case 'open':
        _open(entry);
      case 'remove':
        await _remove(entry);
    }
  }

  Future<void> _remove(MyListEntry entry) async {
    final list = _vm.of(entry.kind);
    final at = list.indexWhere((e) => e.id == entry.id);
    // La télécommande passe à l'affiche voisine ; la dernière d'une sorte
    // rend la main à la première de la page, remontée en haut.
    final last = list.length < 2;
    final next = last
        ? [
            for (final kind in MyListKind.values)
              if (kind != entry.kind) ..._vm.of(kind),
          ].firstOrNull
        : list[at + 1 < list.length ? at + 1 : at - 1];
    final messenger = ScaffoldMessenger.maybeOf(context);
    final failed = vjodText(
      context,
      fr: '« ${entry.title} » est toujours dans ta liste : le serveur n’a pas répondu.',
      en: '“${entry.title}” is still on your list: the server didn’t answer.',
      ru: '«${entry.title}» остаётся в списке: сервер не ответил.',
      zh: '“${entry.title}”仍在清单中：服务器没有响应。',
    );
    final unknown = vjodText(
      context,
      fr: '« ${entry.title} » est retiré du serveur. S’il est aussi chez Seerr, il reviendra quand Seerr répondra.',
      en: '“${entry.title}” is off the server’s list. If Seerr has it too, it will come back when Seerr answers.',
      ru: '«${entry.title}» убран на сервере. Если он есть и в Seerr, он вернётся, когда Seerr ответит.',
      zh: '“${entry.title}”已从服务器清单移除。如果 Seerr 中也有，Seerr 恢复后它会再次出现。',
    );
    final removal = _vm.remove(entry);
    if (last && _scroll.hasClients) _scroll.jumpTo(0);
    if (PlatformDetection.isTV) (next == null ? _backNode : _posters.of(next.id)).requestFocus();
    final said = switch (await removal) {
      MyListRemoval.done => null,
      MyListRemoval.seerrUnknown => unknown,
      MyListRemoval.failed => failed,
    };
    if (said != null) messenger?.showSnackBar(SnackBar(content: Text(said)));
  }
}
