import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import '../../../data/services/sport/sportarr_client.dart';
import '../../../preference/game_requests_preferences.dart'
    show normalizeServerUrl;
import '../../../preference/sport_preferences.dart';
import '../../widgets/settings/clean_settings_typography.dart';
import 'settings_app_bar.dart';

/// VJOD 5.32 — Réglages › Intégrations › Sport : l'adresse et la clé d'API
/// de Sportarr, avec un bouton pour vérifier la liaison.
class SportConfigScreen extends StatefulWidget {
  const SportConfigScreen({super.key});

  @override
  State<SportConfigScreen> createState() => _SportConfigScreenState();
}

class _SportConfigScreenState extends State<SportConfigScreen> {
  late final SportPreferences _prefs = GetIt.instance<SportPreferences>();
  // L'adresse est proposée d'office (Sportarr à côté de Jellyfin).
  late final TextEditingController _url = TextEditingController(
    text: _prefs.baseUrl.isNotEmpty ? _prefs.baseUrl : _prefs.suggestedUrl,
  );
  // La clé n'est jamais réaffichée : on montre seulement qu'il y en a une.
  final TextEditingController _key = TextEditingController();

  bool _busy = false;
  String? _message;
  bool _ok = false;

  @override
  void dispose() {
    _url.dispose();
    _key.dispose();
    super.dispose();
  }

  Future<void> _saveAndCheck() async {
    final url = normalizeServerUrl(_url.text);
    final key = _key.text.trim().isEmpty ? _prefs.apiKey : _key.text.trim();
    if (url.isEmpty || key.isEmpty) {
      setState(() {
        _ok = false;
        _message = 'Renseigne l’adresse et la clé d’API.';
      });
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    final client = SportarrClient(
      () => SportConfig(baseUrl: url, apiKey: key),
    );
    String message;
    var ok = false;
    try {
      final version = await client.checkConnection();
      final leagues = await client.library();
      await _prefs.save(baseUrl: url, apiKey: key);
      ok = true;
      message =
          'Sportarr${version.isEmpty ? '' : ' $version'} est lié : '
          '${leagues.length} compétition(s) suivie(s).';
    } on SportException catch (error) {
      message = error.message;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _ok = ok;
      _message = message;
      if (ok) {
        _url.text = url;
        _key.clear();
      }
    });
  }

  Future<void> _unlink() async {
    await _prefs.clear();
    if (!mounted) return;
    setState(() {
      _url.clear();
      _key.clear();
      // Sans réglage à la main, Ma TV reprend la main quand elle est là.
      final byMaTv = _prefs.usesMaTv;
      _ok = byMaTv;
      _message = byMaTv
          ? 'Réglage à la main effacé : VJOD passe maintenant par Ma TV.'
          : 'Sportarr n’est plus lié sur cet appareil.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasKey = _prefs.apiKey.isNotEmpty;
    return withCleanSettingsTypography(
      context,
      Scaffold(
        appBar: buildSettingsAppBar(context, const Text('Sport')),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            // VJOD 5.56 : branché tout seul par Ma TV, rien à remplir.
            if (_prefs.usesMaTv) ...[
              Text(
                'Déjà branché par Ma TV : rien à remplir. Ces champs ne servent que pour un autre serveur.',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Colors.green),
              ),
              const SizedBox(height: 16),
            ],
            Text(
              'Sportarr est l’équivalent de Seerr pour le sport : tu y '
              'demandes une compétition, le serveur récupère chaque nouvel '
              'événement et il apparaît dans tes bibliothèques.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 20),
            TextField(
              controller: _url,
              autofocus: true,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'Adresse de Sportarr',
                hintText: 'Ex. : https://…/sportarr',
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _key,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: 'Clé d’API',
                hintText: hasKey
                    ? 'Clé enregistrée (laisser vide pour la garder)'
                    : 'Clé d’API de Sportarr',
                helperText:
                    'À copier dans Sportarr › Settings › General › API Key.',
                helperMaxLines: 3,
              ),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _busy ? null : _saveAndCheck,
              icon: _busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.link),
              label: const Text('Enregistrer et vérifier'),
            ),
            if (_prefs.isManual) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _busy ? null : _unlink,
                icon: const Icon(Icons.link_off),
                label: const Text('Délier'),
              ),
            ],
            if (_message != null) ...[
              const SizedBox(height: 20),
              Text(
                _message!,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: _ok ? Colors.green : theme.colorScheme.error,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
