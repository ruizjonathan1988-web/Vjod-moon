import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import '../../../data/services/requestz/requestz_client.dart';
import '../../../preference/requestz_preferences.dart';
import '../../widgets/settings/clean_settings_typography.dart';
import 'settings_app_bar.dart';

/// Réglages › Intégrations › Demandes de jeux : l'adresse et la clé d'API
/// du serveur G.G. Requestz, avec un bouton pour vérifier la liaison.
class RequestzConfigScreen extends StatefulWidget {
  const RequestzConfigScreen({super.key});

  @override
  State<RequestzConfigScreen> createState() => _RequestzConfigScreenState();
}

class _RequestzConfigScreenState extends State<RequestzConfigScreen> {
  late final RequestzPreferences _prefs = GetIt.instance<RequestzPreferences>();
  late final TextEditingController _url = TextEditingController(
    text: _prefs.baseUrl,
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
    final url = normalizeRequestzUrl(_url.text);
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
    final client = RequestzClient(
      () => RequestzConfig(baseUrl: url, apiKey: key),
    );
    String message;
    var ok = false;
    try {
      await client.checkConnection();
      await _prefs.save(baseUrl: url, apiKey: key);
      ok = true;
      message = 'G.G. Requestz est lié. Tu peux demander des jeux.';
    } on RequestzException catch (error) {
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
      _ok = false;
      _message = 'G.G. Requestz n’est plus lié sur cet appareil.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasKey = _prefs.apiKey.isNotEmpty;
    return withCleanSettingsTypography(
      context,
      Scaffold(
        appBar: buildSettingsAppBar(context, const Text('Demandes de jeux')),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              'G.G. Requestz est l’équivalent de Seerr pour les jeux : tu y '
              'demandes un jeu, le serveur le récupère et il apparaît tout '
              'seul dans la bibliothèque Jeux.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 20),
            TextField(
              controller: _url,
              autofocus: true,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'Adresse du serveur',
                hintText: 'https://jeux.exemple.fr',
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
                hintText: hasKey ? 'Clé enregistrée (laisser vide pour la garder)' : 'ggr_…',
                helperText:
                    'À créer dans G.G. Requestz › Profil › Clés d’API, avec '
                    'games:read, requests:read et requests:write.',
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
            if (_prefs.isConfigured) ...[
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
