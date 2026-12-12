import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import '../../../data/services/requestz/requestz_client.dart';
import '../../../data/services/requestz/requestz_models.dart';
import '../../widgets/vjod/vjod_request_button.dart';
import '../settings/requestz_config_screen.dart';

/// Demander un jeu à G.G. Requestz et suivre ses demandes.
///
/// Champ vide : « Mes demandes » avec leur état. Champ rempli : les jeux
/// trouvés, chacun avec « Demander » ou l'état de sa demande. Une fois le
/// jeu récupéré par le serveur, il apparaît dans la bibliothèque Jeux.
class GameRequestsScreen extends StatefulWidget {
  const GameRequestsScreen({super.key, this.client});

  /// Pour les tests ; sinon celui de l'appli.
  final RequestzClient? client;

  @override
  State<GameRequestsScreen> createState() => _GameRequestsScreenState();
}

class _GameRequestsScreenState extends State<GameRequestsScreen> {
  late final RequestzClient _client =
      widget.client ?? GetIt.instance<RequestzClient>();
  final TextEditingController _query = TextEditingController();

  Timer? _debounce;
  int _searchSeq = 0;

  bool _loadingRequests = false;
  List<RequestzRequest> _requests = const [];
  String? _requestsError;

  bool _searching = false;
  List<RequestzGame> _results = const [];
  String? _searchError;

  final Set<String> _sending = {};

  @override
  void initState() {
    super.initState();
    if (_client.isConfigured) unawaited(_loadRequests());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  Future<void> _loadRequests() async {
    setState(() {
      _loadingRequests = true;
      _requestsError = null;
    });
    try {
      final list = await _client.myRequests();
      if (!mounted) return;
      setState(() => _requests = list);
    } on RequestzException catch (error) {
      if (!mounted) return;
      setState(() => _requestsError = error.message);
    } finally {
      if (mounted) setState(() => _loadingRequests = false);
    }
  }

  void _onQueryChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 600), _search);
    setState(() {});
  }

  Future<void> _search() async {
    _debounce?.cancel();
    final text = _query.text.trim();
    final seq = ++_searchSeq;
    if (text.length < 2) {
      setState(() {
        _results = const [];
        _searchError = null;
        _searching = false;
      });
      return;
    }
    setState(() {
      _searching = true;
      _searchError = null;
    });
    try {
      final found = await _client.search(text);
      if (!mounted || seq != _searchSeq) return;
      setState(() => _results = found);
    } on RequestzException catch (error) {
      if (!mounted || seq != _searchSeq) return;
      setState(() => _searchError = error.message);
    } finally {
      if (mounted && seq == _searchSeq) setState(() => _searching = false);
    }
  }

  Future<void> _request(RequestzGame game) async {
    if (_sending.contains(game.igdbId)) return;
    setState(() => _sending.add(game.igdbId));
    String message;
    try {
      final created = await _client.request(game);
      message = created.status == RequestzStatus.approved
          ? '« ${game.title} » est accepté et part au téléchargement.'
          : '« ${game.title} » est demandé.';
    } on RequestzException catch (error) {
      message = error.message;
    }
    if (!mounted) return;
    setState(() => _sending.remove(game.igdbId));
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    unawaited(_loadRequests());
  }

  Future<void> _cancel(RequestzRequest request) async {
    String message;
    try {
      await _client.cancel(request.id);
      message = 'Demande de « ${request.title} » retirée.';
    } on RequestzException catch (error) {
      message = error.message;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    unawaited(_loadRequests());
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const RequestzConfigScreen()),
    );
    if (!mounted) return;
    setState(() {});
    if (_client.isConfigured) unawaited(_loadRequests());
  }

  /// La demande ouverte la plus récente pour ce jeu, trouvée par son titre
  /// (la liste des demandes ne donne pas l'identifiant IGDB).
  RequestzRequest? _requestFor(RequestzGame game) {
    final title = game.title.trim().toLowerCase();
    for (final request in _requests) {
      if (request.status == RequestzStatus.cancelled) continue;
      if (request.title.trim().toLowerCase() == title) return request;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Demander un jeu'),
        actions: [
          IconButton(
            tooltip: 'Réglages G.G. Requestz',
            icon: const Icon(Icons.settings_outlined),
            onPressed: _openSettings,
          ),
        ],
      ),
      body: _client.isConfigured ? _buildBody() : _buildNotConfigured(),
    );
  }

  Widget _buildNotConfigured() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.sports_esports_outlined, size: 48),
            const SizedBox(height: 16),
            const Text(
              'Pour demander des jeux, relie d’abord ton serveur G.G. Requestz.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            FilledButton(
              autofocus: true,
              onPressed: _openSettings,
              child: const Text('Relier G.G. Requestz'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    final searchMode = _query.text.trim().length >= 2;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: TextField(
            controller: _query,
            autofocus: true,
            textInputAction: TextInputAction.search,
            onChanged: _onQueryChanged,
            onSubmitted: (_) => _search(),
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: 'Nom du jeu',
              suffixIcon: _query.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Effacer',
                      icon: const Icon(Icons.clear),
                      onPressed: () {
                        _query.clear();
                        _onQueryChanged('');
                      },
                    ),
            ),
          ),
        ),
        Expanded(child: searchMode ? _buildResults() : _buildRequests()),
      ],
    );
  }

  Widget _buildResults() {
    if (_searching && _results.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_searchError != null) return _MessageView(text: _searchError!);
    if (_results.isEmpty) {
      return const _MessageView(text: 'Aucun jeu trouvé.');
    }
    return ListView.builder(
      itemCount: _results.length,
      itemBuilder: (context, index) {
        final game = _results[index];
        final existing = _requestFor(game);
        final sending = _sending.contains(game.igdbId);
        final subtitle = [
          if (game.year != null) '${game.year}',
          if (game.platforms.isNotEmpty) game.platforms.take(3).join(', '),
        ].join(' · ');
        return ListTile(
          leading: _Cover(url: game.coverUrl),
          title: Text(game.title),
          subtitle: subtitle.isEmpty ? null : Text(subtitle),
          trailing: existing != null
              ? _StatusChip(status: existing.status)
              : sending
              ? const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : VjodRequestButton(
                  label: 'Demander',
                  compact: true,
                  onPressed: () => _request(game),
                ),
        );
      },
    );
  }

  Widget _buildRequests() {
    if (_loadingRequests && _requests.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_requestsError != null) {
      return _MessageView(text: _requestsError!, onRetry: _loadRequests);
    }
    if (_requests.isEmpty) {
      return const _MessageView(
        text: 'Aucune demande pour l’instant. Cherche un jeu ci-dessus.',
      );
    }
    return RefreshIndicator(
      onRefresh: _loadRequests,
      child: ListView(
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text(
              'Mes demandes',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          for (final request in _requests)
            ListTile(
              title: Text(request.title),
              subtitle: request.status == RequestzStatus.fulfilled
                  ? const Text('Dans la bibliothèque Jeux')
                  : null,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _StatusChip(status: request.status),
                  if (request.status.canCancel)
                    IconButton(
                      tooltip: 'Retirer la demande',
                      icon: const Icon(Icons.close),
                      onPressed: () => _cancel(request),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Cover extends StatelessWidget {
  const _Cover({required this.url});

  final String? url;

  @override
  Widget build(BuildContext context) {
    const placeholder = SizedBox(
      width: 40,
      height: 54,
      child: Icon(Icons.sports_esports_outlined),
    );
    final src = url;
    if (src == null) return placeholder;
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: CachedNetworkImage(
        imageUrl: src,
        width: 40,
        height: 54,
        memCacheWidth: 120,
        fit: BoxFit.cover,
        errorWidget: (_, _, _) => placeholder,
        placeholder: (_, _) => placeholder,
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status});

  final RequestzStatus status;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = switch (status) {
      RequestzStatus.fulfilled => Colors.green,
      RequestzStatus.approved => scheme.primary,
      RequestzStatus.rejected => scheme.error,
      _ => scheme.outline,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        border: Border.all(color: color),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(status.label, style: TextStyle(color: color, fontSize: 12)),
    );
  }
}

class _MessageView extends StatelessWidget {
  const _MessageView({required this.text, this.onRetry});

  final String text;
  final Future<void> Function()? onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(text, textAlign: TextAlign.center),
            if (onRetry != null) ...[
              const SizedBox(height: 12),
              OutlinedButton(onPressed: onRetry, child: const Text('Réessayer')),
            ],
          ],
        ),
      ),
    );
  }
}
