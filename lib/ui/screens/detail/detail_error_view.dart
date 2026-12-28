import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import '../../../data/offline/offline_errors.dart';
import '../../../data/services/connectivity_service.dart';
import '../../../l10n/app_localizations.dart';
import '../../../util/vjod_log.dart';
import '../../widgets/adaptive/sf_symbol.dart';
import '../../widgets/focus/can_claim_initial_focus.dart';

/// Pourquoi la fiche ne s'ouvre pas, en mots simples. Le texte renvoyé par le
/// serveur n'est pas montré : il est technique, et il va dans le journal.
///
/// [online] : l'appareil a du réseau ; [reachable] : le serveur répond ;
/// [fromLibrary] : la fiche vient du serveur, pas du catalogue des demandes ;
/// [autoReload] : elle se rechargera seule, donc on peut le promettre.
String detailErrorText(
  Object? error,
  AppLocalizations l10n, {
  bool online = true,
  bool reachable = true,
  bool fromLibrary = true,
  bool autoReload = true,
}) {
  if (!online) {
    return autoReload
        ? 'Pas de réseau. La fiche s’ouvrira toute seule à son retour.'
        : 'Pas de réseau. Réessaie à son retour.';
  }
  if (!reachable) {
    return autoReload
        ? 'Le serveur ne répond pas. La fiche s’ouvrira toute seule dès qu’il revient.'
        : 'Le serveur ne répond pas. Réessaie dans un instant.';
  }
  const generic = 'Cette fiche n’a pas pu s’ouvrir. Réessaie dans un instant.';
  // Une panne du catalogue des demandes ne dit rien du serveur.
  if (!fromLibrary) return generic;
  if (error is TimeoutException) return l10n.unableToConnectToServer;
  if (error is DioException) {
    // Avant le 404 : hors ligne, un titre absent des téléchargements répond
    // aussi « 404 », alors qu'il est peut-être bien sur le serveur.
    if (isOfflineError(error)) return l10n.unableToConnectToServer;
    switch (error.response?.statusCode) {
      case 401:
        return 'Ta session a expiré. Reconnecte-toi à ton profil.';
      case 403:
        return 'Ton profil n’a pas accès à ce titre pour le moment.';
      case 404:
        return 'Ce titre n’est plus sur le serveur.';
    }
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.connectionError:
        return l10n.unableToConnectToServer;
      default:
        break;
    }
  }
  return generic;
}

/// Une erreur qui peut vouloir dire que le serveur est tombé.
bool _serverMayBeDown(Object? error) =>
    error is TimeoutException ||
    error is DioException &&
        (error.response == null || (error.response!.statusCode ?? 0) >= 500);

/// La fiche qui n'a pas pu s'ouvrir, avec « Réessayer » déjà choisi à la
/// télécommande. Elle se recharge seule quand le serveur redevient joignable.
class DetailErrorView extends StatefulWidget {
  final Object? error;
  final VoidCallback onRetry;

  /// Faux pour un titre du catalogue des demandes, absent du serveur.
  final bool fromLibrary;

  /// Faux quand la fiche lance la lecture en s'ouvrant : un film ne doit pas
  /// démarrer tout seul au retour du serveur, des heures plus tard.
  final bool autoReload;

  const DetailErrorView({
    super.key,
    required this.error,
    required this.onRetry,
    this.fromLibrary = true,
    this.autoReload = true,
  });

  @override
  State<DetailErrorView> createState() => _DetailErrorViewState();
}

class _DetailErrorViewState extends State<DetailErrorView> {
  ConnectivityService? _connectivity;
  bool _online = true;
  bool _reachable = true;

  /// Le serveur est revenu pendant qu'un autre écran couvrait la fiche. En se
  /// rechargeant là, elle pourrait remplacer cet écran.
  bool _reloadWhenShown = false;

  @override
  void initState() {
    super.initState();
    final getIt = GetIt.instance;
    if (!getIt.isRegistered<ConnectivityService>()) return;
    final connectivity = getIt<ConnectivityService>();
    _connectivity = connectivity;
    _online = connectivity.isOnline;
    _reachable = connectivity.canReachServer;
    connectivity.addListener(_onConnectivity);
    _checkServer();
  }

  @override
  void didUpdateWidget(DetailErrorView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // « Réessayer » a échoué si vite que la vue est restée en place.
    if (!identical(oldWidget.error, widget.error)) _checkServer();
  }

  void _checkServer() {
    // Le service ne remarque pas seul un serveur qui tombe, réseau intact :
    // on lui demande de vérifier, et il guettera son retour.
    final connectivity = _connectivity;
    if (connectivity == null || !_reachable) return;
    if (!widget.fromLibrary || !_serverMayBeDown(widget.error)) return;
    unawaited(
      connectivity.recheckNow().catchError(
        (Object e) => vjodLogError('Fiche : vérification du serveur', e),
      ),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!canClaimInitialFocus(context) || !_reloadWhenShown) return;
    _reloadWhenShown = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onRetry();
    });
  }

  @override
  void dispose() {
    _connectivity?.removeListener(_onConnectivity);
    super.dispose();
  }

  void _onConnectivity() {
    if (!mounted) return;
    final connectivity = _connectivity!;
    final back = !_reachable && connectivity.canReachServer;
    setState(() {
      _online = connectivity.isOnline;
      _reachable = connectivity.canReachServer;
    });
    if (!back || !widget.autoReload) return;
    if (canClaimInitialFocus(context)) {
      widget.onRetry();
    } else {
      _reloadWhenShown = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const AdaptiveIcon(
              Icons.error_outline,
              color: Colors.white54,
              size: 48,
            ),
            const SizedBox(height: 16),
            Text(
              detailErrorText(
                widget.error,
                l10n,
                online: _online,
                reachable: _reachable,
                fromLibrary: widget.fromLibrary,
                autoReload: widget.autoReload,
              ),
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 16),
            FilledButton(
              autofocus: true,
              onPressed: widget.onRetry,
              child: Text(l10n.retry),
            ),
          ],
        ),
      ),
    );
  }
}
