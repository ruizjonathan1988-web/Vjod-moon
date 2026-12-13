import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../data/services/sport/sportarr_client.dart';
import '../../../util/platform_detection.dart';
import '../../widgets/horizontal_scroll_section.dart';
import '../../widgets/media_card.dart';
import '../../widgets/seerr/seerr_text_field.dart';
import '../../widgets/vjod/vjod_request_button.dart';
import '../settings/sport_config_screen.dart';

/// VJOD 5.32 — l'onglet « Sport » : chercher une compétition et la
/// demander à Sportarr, voir celles déjà suivies et les prochains
/// événements. Comme pour les films, VJOD ne fait que demander : le serveur
/// récupère, Jellyfin range.
class SportScreen extends StatefulWidget {
  const SportScreen({super.key});

  @override
  State<SportScreen> createState() => _SportScreenState();
}

class _SportScreenState extends State<SportScreen> {
  late final SportarrClient _client = GetIt.instance<SportarrClient>();
  final TextEditingController _query = TextEditingController();

  List<SportLeague> _library = const [];
  List<SportEvent> _upcoming = const [];
  List<SportLeague>? _results;
  bool _loading = false;
  bool _searching = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (_client.isConfigured) unawaited(_loadAll());
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        _client.library(),
        _client.upcoming(),
      ]);
      if (!mounted) return;
      setState(() {
        _library = results[0] as List<SportLeague>;
        _upcoming = results[1] as List<SportEvent>;
      });
    } on SportException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _search() async {
    final text = _query.text.trim();
    if (text.length < 2) {
      setState(() => _results = null);
      return;
    }
    setState(() {
      _searching = true;
      _error = null;
    });
    try {
      final found = await _client.search(text, library: _library);
      if (mounted) setState(() => _results = found);
    } on SportException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const SportConfigScreen()),
    );
    if (!mounted) return;
    setState(() {});
    if (_client.isConfigured) unawaited(_loadAll());
  }

  Future<void> _open(SportLeague league) async {
    final requested = await showDialog<bool>(
      context: context,
      builder: (context) => _LeagueDialog(league: league, client: _client),
    );
    if (requested == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${league.name} est demandée : ses prochains événements '
            'arriveront tout seuls.',
          ),
        ),
      );
      await _loadAll();
      if (_results != null) await _search();
    }
  }

  // ── Affichage ────────────────────────────────────────────────────────

  bool get _compact =>
      !PlatformDetection.isTV &&
      (PlatformDetection.useMobileUi || MediaQuery.sizeOf(context).width < 600);

  double get _side => _compact ? 16.0 : 48.0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColorScheme.background,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        scrolledUnderElevation: 0,
        title: const Text('Sport'),
        actions: [
          IconButton(
            tooltip: 'Réglages Sportarr',
            icon: const Icon(Icons.settings_outlined),
            onPressed: _openSettings,
          ),
        ],
      ),
      body: _client.isConfigured ? _buildContent() : _buildNotConfigured(),
    );
  }

  Widget _buildNotConfigured() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.sports_soccer_outlined,
              size: 56,
              color: AppColorScheme.onSurface.withValues(alpha: 0.7),
            ),
            const SizedBox(height: 16),
            const Text(
              'Pour demander du sport, relie d’abord ton serveur Sportarr.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            VjodRequestButton(
              label: 'Relier Sportarr',
              icon: Icons.link,
              primary: true,
              autofocus: true,
              onPressed: _openSettings,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildContent() {
    return RefreshIndicator(
      onRefresh: _loadAll,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(_side, 8, _side, 12),
            child: SeerrTextField(
              controller: _query,
              hint: 'Chercher une compétition (Ligue 1, UFC, F1…)',
              onSubmitted: (_) => _search(),
            ),
          ),
          if (_error != null)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: _side, vertical: 8),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (_searching)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_results != null)
            _results!.isEmpty
                ? Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: _side,
                      vertical: 16,
                    ),
                    child: const Text('Aucune compétition trouvée.'),
                  )
                : _row('Résultats', [
                    for (final league in _results!) _leagueCard(league),
                  ]),
          if (_loading && _library.isEmpty && _upcoming.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (_upcoming.isNotEmpty)
            _row('À venir', [
              for (final event in _upcoming.take(40)) _eventCard(event),
            ], wide: true),
          if (_library.isNotEmpty)
            _row('Mes compétitions', [
              for (final league in _library) _leagueCard(league),
            ]),
          if (!_loading && _library.isEmpty && _results == null)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: _side, vertical: 16),
              child: const Text(
                'Aucune compétition suivie pour l’instant. Cherche-en une '
                'ci-dessus et demande-la.',
              ),
            ),
        ],
      ),
    );
  }

  Widget _leagueCard(SportLeague league) {
    final status = league.inLibrary
        ? (league.monitored ? 'Suivie' : 'En pause')
        : null;
    return MediaCard(
      title: league.name,
      subtitle: [?status, league.subtitle]
          .where((s) => s.isNotEmpty)
          .join(' · '),
      imageUrl: league.imageUrl,
      width: _compact ? 110 : 130,
      aspectRatio: 2 / 3,
      onTap: () => _open(league),
    );
  }

  Widget _eventCard(SportEvent event) {
    final local = event.date.toLocal();
    final when =
        '${_weekday(local)} ${local.day}/${local.month} · '
        '${local.hour.toString().padLeft(2, '0')}h'
        '${local.minute.toString().padLeft(2, '0')}';
    return MediaCard(
      title: event.title,
      subtitle: [
        when,
        event.statusText(DateTime.now()),
      ].join(' · '),
      imageUrl: event.imageUrl,
      width: _compact ? 200 : 240,
      aspectRatio: 16 / 9,
      onTap: () {},
    );
  }

  Widget _row(String title, List<Widget> cards, {bool wide = false}) {
    final height = wide
        ? (_compact ? 190.0 : 215.0)
        : (_compact ? 248.0 : 280.0);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: HorizontalScrollSection(
        title: title,
        headerPadding: EdgeInsets.symmetric(horizontal: _side),
        builder: (context, controller) => SizedBox(
          height: height,
          child: ListView.separated(
            controller: controller,
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: _side, vertical: 8),
            itemCount: cards.length,
            separatorBuilder: (_, _) => const SizedBox(width: 14),
            itemBuilder: (context, index) => cards[index],
          ),
        ),
      ),
    );
  }
}

String _weekday(DateTime date) =>
    const ['lun.', 'mar.', 'mer.', 'jeu.', 'ven.', 'sam.', 'dim.'][date
        .weekday -
        1];

/// La fiche d'une compétition : description et bouton « Demander ».
class _LeagueDialog extends StatefulWidget {
  const _LeagueDialog({required this.league, required this.client});

  final SportLeague league;
  final SportarrClient client;

  @override
  State<_LeagueDialog> createState() => _LeagueDialogState();
}

class _LeagueDialogState extends State<_LeagueDialog> {
  bool _busy = false;
  String? _error;

  Future<void> _request() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.client.request(widget.league);
      if (mounted) Navigator.of(context).pop(true);
    } on SportException catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = error.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final league = widget.league;
    final theme = Theme.of(context);
    final description = league.description ?? '';
    return AlertDialog(
      title: Text(league.name),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (league.subtitle.isNotEmpty)
                Text(league.subtitle, style: theme.textTheme.bodySmall),
              if (league.inLibrary) ...[
                const SizedBox(height: 8),
                Text(
                  league.monitored
                      ? 'Déjà suivie : ${league.fileCount} événement(s) '
                            'récupéré(s) sur ${league.eventCount}.'
                      : 'En pause dans Sportarr : réactive-la là-bas pour '
                            'reprendre.',
                ),
              ],
              if (description.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  description,
                  maxLines: 8,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        VjodRequestButton(
          label: 'Fermer',
          compact: true,
          autofocus: league.inLibrary,
          onPressed: () => Navigator.of(context).pop(false),
        ),
        if (!league.inLibrary)
          VjodRequestButton(
            label: _busy ? 'Demande…' : 'Demander',
            icon: Icons.add,
            primary: true,
            compact: true,
            autofocus: true,
            onPressed: _busy ? () {} : _request,
          ),
      ],
    );
  }
}
