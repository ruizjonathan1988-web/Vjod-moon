import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../util/games/romm.dart';
import '../../../util/games/romm_service.dart';
import '../../../util/platform_detection.dart';
import '../../navigation/destinations.dart';
import '../../widgets/vjod/vjod_widgets.dart';

/// Brancher RomM : son adresse, l'identifiant et le mot de passe. VJOD les
/// échange une fois contre un jeton RomM rangé dans le coffre de l'appareil ;
/// le mot de passe n'est pas gardé.
class RommSettingsScreen extends StatefulWidget {
  const RommSettingsScreen({super.key});

  @override
  State<RommSettingsScreen> createState() => _RommSettingsScreenState();
}

class _RommSettingsScreenState extends State<RommSettingsScreen> {
  final _address = TextEditingController();
  final _user = TextEditingController();
  final _password = TextEditingController();
  bool _loading = true;
  bool _busy = false;
  bool _connected = false;

  /// RomM est réglé par VJOD pour tout le monde (pas de compte personnel).
  bool _builtIn = false;
  String? _message;
  bool _messageIsError = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final config = await RommStore.load();
    if (!mounted) return;
    setState(() {
      // VJOD : l'adresse de RomM est proposée d'office.
      _address.text = config.address.isNotEmpty
          ? config.address
          : RommStore.suggestedAddress;
      _user.text = config.userName;
      _builtIn = RommStore.builtIn;
      _connected = RommStore.configured && !_builtIn;
      _loading = false;
    });
    if (RommStore.configured) unawaited(_check());
  }

  Future<void> _check() async {
    final api = RommStore.api;
    if (api == null) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final count = await api.check();
      _show(
        count == 0
            ? 'RomM répond, mais aucune console jouable dans VJOD pour l\'instant.'
            : 'RomM répond : $count console${count > 1 ? 's' : ''} jouable${count > 1 ? 's' : ''}.',
      );
    } catch (e) {
      _show('$e', error: true);
    }
  }

  void _show(String text, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = text;
      _messageIsError = error;
    });
  }

  Future<void> _connect() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await RommStore.connect(
        address: _address.text,
        user: _user.text,
        password: _password.text,
      );
      _password.clear();
      if (!mounted) return;
      setState(() {
        _connected = true;
        _builtIn = false;
      });
      await _check();
    } catch (e) {
      _show('$e', error: true);
    }
  }

  Future<void> _disconnect() async {
    await RommStore.disconnect();
    if (!mounted) return;
    setState(() {
      _connected = false;
      _builtIn = RommStore.builtIn;
      _message = _builtIn
          ? 'Ton compte est débranché : VJOD reprend le RomM réglé pour tout le monde.'
          : 'RomM est débranché. Tu peux aussi supprimer le jeton « VJOD » dans ton profil RomM.';
      _messageIsError = false;
    });
  }

  void _openLibrary() {
    context.push(
      '${Destinations.gamesLibrary(rommLibraryId)}?title=${Uri.encodeQueryComponent('RomM')}',
    );
  }

  @override
  void dispose() {
    _address.dispose();
    _user.dispose();
    _password.dispose();
    super.dispose();
  }

  Widget _field(
    TextEditingController c,
    String label, {
    TextInputType? keyboard,
    bool obscure = false,
    String? helper,
    bool enabled = true,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: c,
        enabled: enabled,
        keyboardType: keyboard,
        obscureText: obscure,
        autocorrect: false,
        enableSuggestions: !obscure,
        style: TextStyle(color: vjodInk),
        decoration: InputDecoration(
          labelText: label,
          helperText: helper,
          helperMaxLines: 3,
          helperStyle: TextStyle(color: vjodInk.withValues(alpha: 0.5)),
          labelStyle: TextStyle(color: vjodInk.withValues(alpha: 0.6)),
          enabledBorder: OutlineInputBorder(
            borderSide: BorderSide(color: vjodInk.withValues(alpha: 0.2)),
          ),
          focusedBorder: OutlineInputBorder(
            borderSide: BorderSide(color: vjodRed),
          ),
        ),
      ),
    );
  }

  Widget _button(
    IconData icon,
    String label, {
    VoidCallback? onTap,
    bool autofocus = false,
  }) {
    return VjodFocusable(
      autofocus: autofocus,
      onTap: onTap,
      builder: (context, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        decoration: BoxDecoration(
          color: vjodButton,
          borderRadius: BorderRadius.circular(999),
          boxShadow: vjodFocusRing(0.6, on: focused),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: vjodInk, size: 20),
            const SizedBox(width: 8),
            Text(
              label,
              style: TextStyle(
                color: vjodInk.withValues(alpha: onTap == null ? 0.4 : 1),
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hint = TextStyle(color: vjodInk.withValues(alpha: 0.6), fontSize: 15);
    final side = PlatformDetection.useMobileUi ? 16.0 : 48.0;
    return Scaffold(
      backgroundColor: AppColorScheme.background,
      appBar: AppBar(
        leading: BackButton(onPressed: () => context.popOrHome()),
        title: const Text('RomM'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: EdgeInsets.fromLTRB(side, 16, side, 48),
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Joue aux jeux de ta bibliothèque RomM : VJOD les met '
                        'en cache le temps de jouer, et ta partie est '
                        'enregistrée dans RomM.',
                        style: hint,
                      ),
                      if (_builtIn) ...[
                        const SizedBox(height: 14),
                        Text(
                          'RomM est déjà réglé par VJOD : il n\'y a rien à '
                          'saisir, tes parties sont à ton nom. Les champs '
                          'ci-dessous ne servent qu\'à utiliser un autre '
                          'compte RomM.',
                          style: hint.copyWith(color: vjodInk),
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 12,
                          runSpacing: 12,
                          children: [
                            _button(
                              Icons.sports_esports_rounded,
                              'Ouvrir RomM',
                              autofocus: true,
                              onTap: _busy ? null : _openLibrary,
                            ),
                            _button(
                              Icons.refresh_rounded,
                              'Vérifier',
                              onTap: _busy ? null : _check,
                            ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 18),
                      _field(
                        _address,
                        'Adresse de RomM',
                        keyboard: TextInputType.url,
                        enabled: !_connected,
                        helper:
                            'Par exemple https://moi.serveur.usbx.me/romm',
                      ),
                      _field(
                        _user,
                        'Identifiant RomM',
                        enabled: !_connected,
                      ),
                      if (!_connected)
                        _field(
                          _password,
                          'Mot de passe RomM',
                          obscure: true,
                          helper:
                              'Utilisé une seule fois pour créer une clé « VJOD » '
                              'dans RomM ; il n\'est pas gardé.',
                        ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: _connected
                            ? [
                                _button(
                                  Icons.sports_esports_rounded,
                                  'Ouvrir RomM',
                                  autofocus: true,
                                  onTap: _busy ? null : _openLibrary,
                                ),
                                _button(
                                  Icons.refresh_rounded,
                                  'Vérifier',
                                  onTap: _busy ? null : _check,
                                ),
                                _button(
                                  Icons.link_off_rounded,
                                  'Débrancher',
                                  onTap: _busy ? null : _disconnect,
                                ),
                              ]
                            : [
                                _button(
                                  Icons.link_rounded,
                                  _builtIn
                                      ? 'Utiliser ce compte'
                                      : 'Brancher RomM',
                                  autofocus: !_builtIn,
                                  onTap: _busy ? null : _connect,
                                ),
                              ],
                      ),
                      const SizedBox(height: 16),
                      if (_busy)
                        const LinearProgressIndicator()
                      else if (_message != null)
                        Text(
                          _message!,
                          style: hint.copyWith(
                            color: _messageIsError ? vjodRed : vjodInk,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}
