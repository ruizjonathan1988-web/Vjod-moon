import 'package:dio/dio.dart' show DioException, DioExceptionType;
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../data/repositories/seerr_repository.dart';
import '../../../data/services/seerr/seerr_api_models.dart';
import '../../../data/services/seerr/seerr_http_client.dart' show seerrPause;
import '../../../data/services/vjod/ma_tv_reports.dart';
import '../../../l10n/app_localizations.dart';
import '../../../util/vjod_log.dart';
import '../focus/focusable_wrapper.dart';
import 'seerr_tv_controls.dart';

/// A server set up in Seerr that couldn't be read, and why.
typedef SeerrUnreachableServer = ({SeerrServiceServer server, String reason});

/// Holds the Radarr/Sonarr server, profile, and root folder selection for a
/// request, including the saved-preference and anime defaults. Shared by the
/// single request dialog and the collection request sheet.
class SeerrAdvancedRequestController extends ChangeNotifier {
  final bool isTv;
  final bool isAnime;
  bool is4k;

  /// Every server Seerr lists, whether it answered or not; null until read.
  List<SeerrServiceServer>? known;

  /// Why the list itself couldn't be read; null when Seerr gave it.
  String? loadFailure;
  bool loading = false;

  final Map<int, SeerrServiceServerDetails> _answered = {};
  final Map<int, String> _failed = {};
  bool _disposed = false;

  int? selectedServerId;
  int? selectedProfileId;
  int? selectedRootFolderId;

  String? _savedServerId;
  String? _savedProfileId;
  String? _savedRootFolderId;

  SeerrAdvancedRequestController({
    required this.isTv,
    this.isAnime = false,
    this.is4k = false,
  });

  /// Reads the servers, or reads them again after a failure. What the last
  /// read found stays until the new one is done.
  ///
  /// Each server shows as soon as it answers: a slow one never holds back the
  /// others.
  Future<void> load() async {
    if (loading) return;
    loading = true;
    notifyListeners();
    try {
      final repo = await GetIt.instance.getAsync<SeerrRepository>();
      final list = isTv
          ? await repo.getSonarrServers()
          : await repo.getRadarrServers();
      known = list;
      loadFailure = null;
      _notify();
      await Future.wait(list.map((s) => _read(repo, s)));
    } catch (e) {
      loadFailure = _failureText(e);
      _report('Liste des serveurs $_service illisible', e);
    } finally {
      loading = false;
      _notify();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// The servers that didn't answer. One of them down never hides the others.
  List<SeerrUnreachableServer> get unreachable => [
    for (final s in known ?? const <SeerrServiceServer>[])
      if (_failed[s.id] case final reason?) (server: s, reason: reason),
  ];

  bool isUnreachable(int serverId) => _failed.containsKey(serverId);

  String get _service => isTv ? 'Sonarr' : 'Radarr';

  Future<void> _read(SeerrRepository repo, SeerrServiceServer server) async {
    try {
      _answered[server.id] = isTv
          ? await repo.getSonarrServerDetails(server.id)
          : await repo.getRadarrServerDetails(server.id);
      _failed.remove(server.id);
      _applySavedPreferences();
    } catch (e) {
      _answered.remove(server.id);
      _failed[server.id] = _failureText(e);
      _report('$_service « ${server.name} » ne répond pas', e);
    }
    _notify();
  }

  void _report(String what, Object error) {
    vjodLogError('Demande Seerr : $what', error);
    MaTvReports.instance.report(
      MaTvReport(
        kind: 'error',
        message: '$what : ${_failureText(error)}',
        where: 'seerr',
      ),
    );
  }

  /// The reason Seerr gave, or what the connection did.
  static String _failureText(Object error) {
    if (error is TypeError) return 'réponse illisible';
    if (error is! DioException) return vjodErrorText(error);
    final response = error.response;
    if (response == null) {
      if (error.type == DioExceptionType.connectionError &&
          seerrPause.paused(DateTime.now())) {
        return 'Seerr ne répond pas, réessaie dans deux minutes';
      }
      return vjodErrorText(
        error.error is FormatException ? error.error! : error,
      );
    }
    final data = response.data;
    // The plugin in front of Seerr says `error` where Seerr says `message`.
    final detail = data is Map
        ? _withoutAddresses('${data['message'] ?? data['error'] ?? ''}'.trim())
        : '';
    final status = 'erreur ${response.statusCode}';
    if (detail.isEmpty) return status;
    return '$status, ${detail.length > 160 ? '${detail.substring(0, 160)}…' : detail}';
  }

  static final _address = RegExp(
    r'\w+://\S+|[\w.:\[\]-]+:\d{2,5}\b|\b(?:\d{1,3}\.){3}\d{1,3}\b',
  );
  static final _hostLookup = RegExp(r'\b(ENOTFOUND|EAI_AGAIN) \S+');

  /// Seerr names the server's address in its errors: neither the screen nor
  /// the reports need it.
  static String _withoutAddresses(String text) => text
      .replaceAllMapped(_hostLookup, (m) => m.group(1)!)
      .replaceAll(_address, '[adresse]');

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// Called on init and whenever the 4K toggle flips, with the saved defaults
  /// for the now-active flavor.
  void applySavedPreferences({
    String? serverId,
    String? profileId,
    String? rootFolderId,
    bool resetSelection = false,
    bool? is4k,
  }) {
    if (is4k != null) {
      this.is4k = is4k;
    }
    _savedServerId = serverId;
    _savedProfileId = profileId;
    _savedRootFolderId = rootFolderId;
    if (resetSelection) {
      selectedServerId = null;
      selectedProfileId = null;
      selectedRootFolderId = null;
    }
    _applySavedPreferences();
    notifyListeners();
  }

  void _applySavedPreferences() {
    if (_savedServerId != null && _savedServerId!.isNotEmpty) {
      selectedServerId ??= int.tryParse(_savedServerId!);
    }
    if (_savedProfileId != null && _savedProfileId!.isNotEmpty) {
      selectedProfileId ??= int.tryParse(_savedProfileId!);
    }
    if (_savedRootFolderId != null && _savedRootFolderId!.isNotEmpty) {
      selectedRootFolderId ??= int.tryParse(_savedRootFolderId!);
    }
    _applyServerDefaults();
  }

  void _applyServerDefaults() {
    final server = activeServer;
    if (server == null) return;
    selectedServerId ??= server.server.id;

    final int? animeProfileId = server.server.activeAnimeProfileId;
    final String? animeDir = server.server.activeAnimeDirectory;

    if (isAnime && animeProfileId != null) {
      selectedProfileId ??= animeProfileId;
    } else {
      selectedProfileId ??= server.server.activeProfileId;
    }

    final String dir;
    if (isAnime && animeDir != null && animeDir.isNotEmpty) {
      dir = animeDir;
    } else {
      dir = server.server.activeDirectory;
    }

    if (selectedRootFolderId == null && dir.isNotEmpty) {
      final match = server.rootFolders.where((f) => f.path == dir).firstOrNull;
      if (match != null) selectedRootFolderId = match.id;
    }
  }

  SeerrServiceServer? _findDefaultServer() {
    final known = this.known ?? const <SeerrServiceServer>[];

    // 1. Try to find a server that matches both is4k and isDefault
    final primaryMatch = known
        .where((s) => s.is4k == is4k && s.isDefault)
        .firstOrNull;
    if (primaryMatch != null) return primaryMatch;

    // 2. Try to find any server that matches is4k
    final secondaryMatch = known.where((s) => s.is4k == is4k).firstOrNull;
    if (secondaryMatch != null) return secondaryMatch;

    // 3. Fall back to the first server in the list
    return known.firstOrNull;
  }

  /// The server the request is meant for, whether it answered or not.
  SeerrServiceServer? get intendedServer =>
      known?.where((s) => s.id == selectedServerId).firstOrNull ??
      _findDefaultServer();

  /// [intendedServer] once read, null when it didn't answer: another server's
  /// profile and folder must not go out in its place, or a request for one
  /// track would land on the other's server.
  SeerrServiceServerDetails? get activeServer => _answered[intendedServer?.id];

  int? get effectiveServerId =>
      selectedServerId ?? intendedServer?.id;

  int? get effectiveProfileId {
    if (selectedProfileId != null) return selectedProfileId;
    final server = activeServer;
    if (server == null) return null;
    final int? animeProfileId = server.server.activeAnimeProfileId;
    if (isAnime && animeProfileId != null) return animeProfileId;
    return server.server.activeProfileId;
  }

  String? get effectiveRootFolderPath {
    final server = activeServer;
    if (server == null) return null;

    if (selectedRootFolderId != null) {
      return server.rootFolders
          .where((f) => f.id == selectedRootFolderId)
          .firstOrNull
          ?.path;
    }

    final String? animeDir = server.server.activeAnimeDirectory;
    final String dir;
    if (isAnime && animeDir != null && animeDir.isNotEmpty) {
      dir = animeDir;
    } else {
      dir = server.server.activeDirectory;
    }

    if (dir.isNotEmpty) {
      final match = server.rootFolders.where((f) => f.path == dir).firstOrNull;
      if (match != null) return match.path;
    }

    return server.rootFolders.firstOrNull?.path;
  }

  void onServerChanged(int? value) {
    selectedServerId = value;
    // The saved choices belong to the saved server: a later read must not fill
    // this one's blanks with them.
    _savedServerId = null;
    _savedProfileId = null;
    _savedRootFolderId = null;
    selectedProfileId = null;
    selectedRootFolderId = null;
    _applyServerDefaults();
    notifyListeners();
  }

  void onProfileChanged(int? value) {
    selectedProfileId = value;
    notifyListeners();
  }

  void onRootFolderChanged(int? value) {
    selectedRootFolderId = value;
    notifyListeners();
  }
}

/// The advanced options section with server, quality profile, and root folder
/// pickers, driven by a [SeerrAdvancedRequestController]. Uses d-pad friendly
/// rows and list pickers instead of Material dropdowns so it works on TV.
class SeerrAdvancedRequestOptions extends StatefulWidget {
  final SeerrAdvancedRequestController controller;

  const SeerrAdvancedRequestOptions({super.key, required this.controller});

  @override
  State<SeerrAdvancedRequestOptions> createState() =>
      _SeerrAdvancedRequestOptionsState();
}

class _SeerrAdvancedRequestOptionsState
    extends State<SeerrAdvancedRequestOptions> {
  bool _expanded = false;

  SeerrAdvancedRequestController get controller => widget.controller;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final headerColor = AppColorScheme.onSurface.withValues(alpha: 0.7);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FocusableWrapper(
            onSelect: () => setState(() => _expanded = !_expanded),
            borderRadius: 8,
            useBackgroundFocus: true,
            disableScale: true,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.advancedOptions,
                      style: TextStyle(color: headerColor),
                    ),
                  ),
                  Icon(
                    _expanded ? Icons.expand_less : Icons.expand_more,
                    color: headerColor,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded) ...[
            const SizedBox(height: 8),
            if (controller.known == null && controller.loadFailure == null)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
              )
            else
              ..._buildLoaded(l10n),
          ],
        ],
      ),
    );
  }

  List<Widget> _buildLoaded(AppLocalizations l10n) {
    final known = controller.known ?? const <SeerrServiceServer>[];
    final active = controller.activeServer;
    final failures = [
      if (controller.loadFailure case final reason?)
        'Impossible de lire les serveurs : $reason',
      for (final u in controller.unreachable)
        '${u.server.name} ne répond pas : ${u.reason}',
    ];
    return [
      if (known.isNotEmpty) ...[
        // The ones down stay in the list: opened on the server meant, it never
        // slips to another one.
        _buildPickerRow<SeerrServiceServer>(
          label: l10n.server,
          items: known,
          idOf: (s) => s.id,
          labelOf: _serverLabel,
          selectedId: controller.intendedServer?.id,
          onChanged: controller.onServerChanged,
        ),
        if (active != null) ...[
          const SizedBox(height: 12),
          _buildPickerRow<SeerrQualityProfile>(
            label: l10n.qualityProfile,
            items: active.profiles,
            idOf: (p) => p.id,
            labelOf: (p) => p.name,
            selectedId: controller.selectedProfileId,
            onChanged: controller.onProfileChanged,
          ),
          const SizedBox(height: 12),
          _buildPickerRow<SeerrRootFolder>(
            label: l10n.rootFolder,
            items: active.rootFolders,
            idOf: (f) => f.id,
            labelOf: (f) => f.path,
            selectedId: controller.selectedRootFolderId,
            onChanged: controller.onRootFolderChanged,
          ),
        ],
      ] else if (failures.isEmpty)
        _buildNote(l10n.noServiceServersConfigured),
      if (failures.isNotEmpty) ...[
        for (final failure in failures) _buildNote(failure),
        // Stays in place while it reads again, so the remote keeps its focus.
        SeerrDialogButton(
          label: l10n.retry,
          busy: controller.loading,
          onPressed: controller.load,
        ),
      ],
    ];
  }

  Widget _buildNote(String text) => Padding(
    padding: const EdgeInsets.all(8),
    child: Text(
      text,
      style: TextStyle(color: AppColorScheme.onSurface.withValues(alpha: 0.54)),
    ),
  );

  String _serverLabel(SeerrServiceServer s) =>
      '${s.name}${s.is4k ? " (4K)" : ""}'
      '${controller.isUnreachable(s.id) ? ' (ne répond pas)' : ''}';

  Widget _buildPickerRow<T>({
    required String label,
    required List<T> items,
    required int Function(T) idOf,
    required String Function(T) labelOf,
    required int? selectedId,
    required ValueChanged<int?> onChanged,
  }) {
    final resolvedId = selectedId ?? (items.isEmpty ? null : idOf(items.first));
    final selected = items.where((e) => idOf(e) == resolvedId).firstOrNull ??
        items.firstOrNull;
    return SeerrSelectorRow(
      label: label,
      value: selected == null ? '' : labelOf(selected),
      onTap: () async {
        final ids = [for (final e in items) idOf(e)];
        final current = ids.indexOf(resolvedId ?? -1);
        final picked = await showSeerrOptionPicker(
          context,
          title: label,
          labels: [for (final e in items) labelOf(e)],
          selectedIndex: current < 0 ? 0 : current,
        );
        if (picked != null) onChanged(ids[picked]);
      },
    );
  }
}
